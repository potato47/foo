import AppKit

/// Turns Markdown into text with the usual look. Images stay out, because
/// loading them would tell a server that somebody reads the file.
enum MarkdownRenderer {
    static func render(_ source: String, fontSize: CGFloat = 14) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible,
        )
        guard let parsed = try? AttributedString(markdown: withoutFrontMatter(source), options: options) else {
            return NSAttributedString(string: source)
        }
        return Builder(fontSize: fontSize).build(parsed)
    }

    /// The settings that some tools write at the top.
    static func withoutFrontMatter(_ source: String) -> String {
        guard source.hasPrefix("---\n"), let end = source.range(of: "\n---\n") else { return source }
        return String(source[end.upperBound...])
    }

    private final class Builder {
        private let fontSize: CGFloat
        private let result = NSMutableAttributedString()
        /// The items of lists that already have their sign.
        private var marked: Set<Int> = []
        private var tables: [Int: NSTextTable] = [:]
        private var followsCode = false

        init(fontSize: CGFloat) {
            self.fontSize = fontSize
        }

        func build(_ parsed: AttributedString) -> NSAttributedString {
            for (intent, range) in parsed.runs[\.presentationIntent] {
                add(parsed[range], components: intent?.components ?? [])
            }
            return result
        }

        /// Without a width, a block is as narrow as a single character.
        private static func wideBlock() -> NSTextBlock {
            let block = NSTextBlock()
            block.setContentWidth(100, type: .percentageValueType)
            return block
        }

        /// One paragraph, heading, cell or block of code. `components` begin with the innermost.
        private func add(_ content: AttributedSubstring, components: [PresentationIntent.IntentType]) {
            var font = NSFont.systemFont(ofSize: fontSize), color = NSColor.labelColor
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 10
            style.paragraphSpacingBefore = 4
            var blocks: [NSTextBlock] = [], prefix = "", isCode = false, language: String?
            var item: (id: Int, ordinal: Int)?, isOrdered: Bool?, depth = 0
            var row: (index: Int, isHeader: Bool) = (0, false), column: Int?

            for component in components {
                switch component.kind {
                case let .header(level):
                    let sizes: [CGFloat] = [1.9, 1.5, 1.25, 1.1, 1, 1]
                    font = .systemFont(ofSize: fontSize * sizes[min(max(level, 1), 6) - 1], weight: .semibold)
                    style.paragraphSpacingBefore = level < 3 ? 12 : 6
                case let .codeBlock(hint):
                    isCode = true
                    style.paragraphSpacingBefore = 0
                    language = hint
                    font = .monospacedSystemFont(ofSize: fontSize - 1.5, weight: .regular)
                    style.paragraphSpacing = 0
                    let block = Self.wideBlock()
                    block.backgroundColor = .quaternarySystemFill
                    block.setWidth(10, type: .absoluteValueType, for: .padding)
                    blocks.append(block)
                case .blockQuote:
                    color = .secondaryLabelColor
                    let block = Self.wideBlock()
                    block.setBorderColor(.tertiaryLabelColor)
                    block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                    block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
                    blocks.insert(block, at: 0)
                case let .listItem(ordinal): if item == nil { item = (component.identity, ordinal) }
                case .orderedList, .unorderedList:
                    if isOrdered == nil { isOrdered = component.kind == .orderedList }
                    depth += 1
                case .thematicBreak:
                    color = .tertiaryLabelColor
                    style.alignment = .center
                case let .tableCell(index): column = index
                case .tableHeaderRow: row = (0, true)
                case let .tableRow(index): row = (index, false)
                case let .table(columns):
                    let table = tables[component.identity] ?? NSTextTable()
                    table.numberOfColumns = columns.count
                    table.collapsesBorders = true
                    tables[component.identity] = table
                    let cell = NSTextTableBlock(
                        table: table, startingRow: row.index, rowSpan: 1, startingColumn: column ?? 0, columnSpan: 1,
                    )
                    cell.setBorderColor(.separatorColor)
                    cell.setWidth(1, type: .absoluteValueType, for: .border)
                    cell.setWidth(6, type: .absoluteValueType, for: .padding)
                    if row.isHeader { font = .systemFont(ofSize: fontSize, weight: .semibold) }
                    style.paragraphSpacing = 0
                    style.paragraphSpacingBefore = 0
                    if let column, columns.indices.contains(column) {
                        switch columns[column].alignment {
                        case .center: style.alignment = .center
                        case .right: style.alignment = .right
                        default: break
                        }
                    }
                    blocks.append(cell)
                default: break
                }
            }
            if let item {
                let indent = CGFloat(depth) * 22
                style.headIndent = indent
                style.firstLineHeadIndent = indent
                style.paragraphSpacing = 4
                style.paragraphSpacingBefore = 0
                if marked.insert(item.id).inserted {
                    prefix = (isOrdered == true ? "\(item.ordinal)." : "•") + "\t"
                    style.firstLineHeadIndent = indent - 18
                    style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                }
            }
            style.textBlocks = blocks
            // The background of a block covers its margin, so the space belongs to what follows.
            if followsCode { style.paragraphSpacingBefore = max(style.paragraphSpacingBefore, 12) }
            followsCode = isCode

            let paragraph = NSMutableAttributedString(string: prefix)
            for run in content.runs {
                paragraph.append(text(of: run, in: content, font: font, isCode: isCode))
            }
            if isCode, let grammar = language.flatMap({ CodeLanguage(fileName: "a.\($0)")?.grammar }) {
                TextColors.color(paragraph, grammar: grammar)
            }
            paragraph.append(NSAttributedString(string: "\n"))
            let all = NSRange(location: 0, length: paragraph.length)
            paragraph.addAttribute(.paragraphStyle, value: style, range: all)
            paragraph.enumerateAttribute(.font, in: all) { value, range, _ in
                if value == nil { paragraph.addAttribute(.font, value: font, range: range) }
            }
            paragraph.enumerateAttribute(.foregroundColor, in: all) { value, range, _ in
                if value == nil { paragraph.addAttribute(.foregroundColor, value: color, range: range) }
            }
            result.append(paragraph)
        }

        private func text(
            of run: AttributedString.Runs.Run, in content: AttributedSubstring, font: NSFont, isCode: Bool,
        ) -> NSAttributedString {
            var text = String(content[run.range].characters)
            if isCode {
                if text.hasSuffix("\n") { text.removeLast() }
            } else {
                // A paragraph separator would end the item or cell.
                text = text.replacing("\n", with: "\u{2028}")
            }
            var font = font, attributes: [NSAttributedString.Key: Any] = [:]
            let inline = run.inlinePresentationIntent ?? []
            var traits: NSFontTraitMask = []
            if inline.contains(.stronglyEmphasized) { traits.insert(.boldFontMask) }
            if inline.contains(.emphasized) { traits.insert(.italicFontMask) }
            if inline.contains(.code) {
                font = .monospacedSystemFont(ofSize: font.pointSize * 0.92, weight: .regular)
                attributes[.backgroundColor] = NSColor.quaternarySystemFill
            }
            if !traits.isEmpty { font = NSFontManager.shared.convert(font, toHaveTrait: traits) }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            attributes[.font] = font
            return NSAttributedString(string: text, attributes: attributes)
        }
    }
}

enum TextColors {
    /// Text beyond this stays black and white, because nobody would wait for it.
    nonisolated static let limit = 1_000_000

    static func color(_ token: SyntaxHighlighter.Token) -> NSColor {
        switch token {
        case .comment: .secondaryLabelColor
        case .string: .systemRed
        case .number: .systemOrange
        case .keyword: .systemPink
        case .key: .systemTeal
        }
    }

    static func color(_ text: NSMutableAttributedString, grammar: SyntaxGrammar) {
        apply(SyntaxHighlighter.spans(in: text.string, grammar: grammar), to: text)
    }

    static func apply(_ spans: [SyntaxHighlighter.Span], to text: NSMutableAttributedString) {
        text.beginEditing()
        for span in spans where NSMaxRange(span.range) <= text.length {
            text.addAttribute(.foregroundColor, value: color(span.token), range: span.range)
        }
        text.endEditing()
    }
}
