import AppKit
import FooCore
import FooUI
import SwiftUI

/// Shows code, Markdown and other text.
struct TextContent: View {
    let session: PreviewSession
    let url: URL
    @State private var loaded: Loaded?
    @State private var problem: String?
    @State private var settings = SettingsStore.shared

    private struct Loaded {
        let file: TextFile
        let spans: [SyntaxHighlighter.Span]
        let lineCount: Int
    }

    var body: some View {
        if let loaded {
            let isMarkdown = session.kind == .markdown && !session.showsSource
            VStack(spacing: 0) {
                if loaded.file.isTruncated {
                    let size = TextFile.limit.formatted(.byteCount(style: .file))
                    Text(tr("Only the first \(size) of this file are shown."))
                        .font(.callout)
                        .frame(maxWidth: .infinity)
                        .padding(6)
                        .background(.yellow.opacity(0.2))
                }
                TextPage(
                    session: session, content: isMarkdown ? .markdown(loaded.file.text) : .code(
                        loaded.file.text, loaded.spans,
                    ), wrapsLines: isMarkdown || settings[.previewWrapsLines],
                )
                .id(isMarkdown)
            }
        } else if let problem {
            FileInfo(entry: session.current, problem: problem)
        } else {
            Color.clear.task { await load() }
        }
    }

    private func load() async {
        let language = CodeLanguage(fileName: url.lastPathComponent)
        do {
            let loaded = try await Self.read(url, grammar: language?.grammar)
            guard !Task.isCancelled else { return }
            self.loaded = loaded
            session.details = [
                language?.name ?? tr("Plain Text"), tr("\(loaded.lineCount) lines"), loaded.file.encoding,
            ]
        } catch {
            problem = error.localizedDescription
        }
    }

    @concurrent private nonisolated static func read(_ url: URL, grammar: SyntaxGrammar?) async throws -> Loaded {
        let file = try TextFile(contentsOf: url)
        let units = file.text.utf16
        let spans = grammar.map { units.count > TextColors.limit ? [] : SyntaxHighlighter.spans(
            in: file.text, grammar: $0,
        ) }
        let breaks = units.count { $0 == 10 }
        // The last line may not have a line break.
        return Loaded(
            file: file, spans: spans ?? [], lineCount: breaks + (units.isEmpty || units.last == 10 ? 0 : 1),
        )
    }
}

private struct TextPage: NSViewRepresentable {
    enum Content {
        case code(String, [SyntaxHighlighter.Span])
        case markdown(String)
    }

    let session: PreviewSession
    let content: Content
    let wrapsLines: Bool

    func makeNSView(context _: Context) -> TextScrollView {
        let view = TextScrollView()
        switch content {
        case let .code(text, spans):
            let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            let styled = NSMutableAttributedString(
                string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor],
            )
            TextColors.apply(spans, to: styled)
            view.show(styled, hasLineNumbers: true)
        case let .markdown(text):
            view.show(MarkdownRenderer.render(text), hasLineNumbers: false)
        }
        let folder = session.current.url.deletingLastPathComponent()
        view.openLink = { [session] in Self.open($0, from: folder, in: session) }
        session.viewer = view
        return view
    }

    func updateNSView(_ view: TextScrollView, context _: Context) {
        view.wrapsLines = wrapsLines
    }

    /// Files open here and never in another app, which might run them.
    private static func open(_ link: URL, from folder: URL, in session: PreviewSession) {
        if let scheme = link.scheme?.lowercased(), scheme != "file" {
            if ["http", "https", "mailto"].contains(scheme) { NSWorkspace.shared.open(link) }
            return
        }
        let path = link.path(percentEncoded: false)
        guard !path.isEmpty else { return }
        let file = path.hasPrefix("/") ? URL(filePath: path) : folder.appending(path: path)
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
            Toast.showError(tr("“\(path)” does not exist."))
            return
        }
        session.select(FileEntry(file))
    }
}

/// Text that can be selected and searched, but not changed.
final class TextScrollView: NSScrollView, PreviewViewer, NSTextViewDelegate {
    var openLink: (URL) -> Void = { _ in }
    /// The line numbers need the older layout manager, and so do tables.
    private let textView = NSTextView(usingTextLayoutManager: false)

    var wrapsLines = true {
        didSet { if wrapsLines != oldValue { updateWrapping() } }
    }

    init() {
        super.init(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.delegate = self
        documentView = textView
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        updateWrapping()
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError()
    }

    func show(_ text: NSAttributedString, hasLineNumbers: Bool) {
        textView.textStorage?.setAttributedString(text)
        textView.textContainerInset = hasLineNumbers ? CGSize(width: 4, height: 8) : CGSize(width: 24, height: 20)
        // Guessed heights would put the background of blocks in the wrong place.
        textView.layoutManager?.allowsNonContiguousLayout = hasLineNumbers
        guard hasLineNumbers else { return }
        verticalRulerView = LineNumbers(textView, in: self)
        hasVerticalRuler = true
        rulersVisible = true
    }

    private func updateWrapping() {
        let unlimited = CGFloat.greatestFiniteMagnitude
        hasHorizontalScroller = !wrapsLines
        textView.isHorizontallyResizable = !wrapsLines
        textView.autoresizingMask = wrapsLines ? .width : []
        textView.textContainer?.widthTracksTextView = wrapsLines
        textView.textContainer?.size = CGSize(width: wrapsLines ? contentSize.width : unlimited, height: unlimited)
        if wrapsLines { textView.setFrameSize(CGSize(width: contentSize.width, height: textView.frame.height)) }
        verticalRulerView?.needsDisplay = true
    }

    func textView(_: NSTextView, clickedOnLink link: Any, at _: Int) -> Bool {
        if let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) { openLink(url) }
        return true
    }

    func perform(_ action: PreviewAction) -> Bool {
        switch action {
        case .find: find(.showFindInterface)
        case .findNext: find(.nextMatch)
        case .findPrevious: find(.previousMatch)
        case .dismiss where isFindBarVisible: find(.hideFindInterface)
        default: return false
        }
        return true
    }

    private func find(_ action: NSTextFinder.Action) {
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        textView.performTextFinderAction(sender)
    }
}

private final class LineNumbers: NSRulerView {
    private weak var textView: NSTextView?
    /// Where each line begins.
    private let starts: [Int]
    private let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
        .foregroundColor: NSColor.tertiaryLabelColor,
    ]

    init(_ textView: NSTextView, in scrollView: NSScrollView) {
        self.textView = textView
        var starts = [0]
        for (index, unit) in textView.string.utf16.enumerated() where unit == 10 {
            starts.append(index + 1)
        }
        self.starts = starts
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        // Otherwise it draws over the text.
        clipsToBounds = true
        ruleThickness = CGFloat(max(2, String(starts.count).count)) * 7 + 18
        scrollView.contentView.postsBoundsChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(update), name: name, object: nil)
        }
    }

    @available(*, unavailable) required init(coder _: NSCoder) {
        fatalError()
    }

    @objc private func update(_ notification: Notification) {
        let sender = notification.object as? NSView
        if sender === textView || sender === scrollView?.contentView { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in _: NSRect) {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let visible = layout.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        let characters = layout.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
        let length = textView.string.utf16.count
        let offset = convert(CGPoint.zero, from: textView).y + textView.textContainerInset.height
        // The line that contains the first visible character.
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= characters.location { low = middle } else { high = middle - 1 }
        }
        for line in low ..< starts.count {
            if starts[line] > NSMaxRange(characters) { break }
            let rect: CGRect
            if starts[line] < length {
                let glyph = layout.glyphIndexForCharacter(at: starts[line])
                rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            } else {
                rect = layout.extraLineFragmentRect
                // A line break at the very end does not begin another line.
                if length > 0 || rect.isEmpty { break }
            }
            let label = NSAttributedString(string: "\(line + 1)", attributes: attributes)
            let size = label.size()
            label.draw(at: CGPoint(
                x: ruleThickness - size.width - 8, y: rect.minY + offset + (rect.height - size.height) / 2,
            ))
        }
    }
}
