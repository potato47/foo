import Foundation

/// A language by the name of the file.
nonisolated enum CodeLanguage: Equatable {
    case markdown, plain
    case code(name: String, SyntaxGrammar)

    init?(fileName: String) {
        let name = fileName.lowercased()
        let fileExtension = (name as NSString).pathExtension
        if let match = Self.names[name] ?? Self.extensions[fileExtension] {
            self = match
        } else if name.hasPrefix("dockerfile") {
            self = .code(name: "Dockerfile", .docker)
        } else {
            return nil
        }
    }

    var name: String? {
        switch self {
        case .markdown: "Markdown"
        case .plain: nil
        case let .code(name, _): name
        }
    }

    var grammar: SyntaxGrammar? {
        if case let .code(_, grammar) = self { grammar } else { nil }
    }

    private static let names: [String: CodeLanguage] = [
        "makefile": .code(name: "Makefile", .shell), "gnumakefile": .code(name: "Makefile", .shell),
        "gemfile": .code(name: "Ruby", .ruby), "rakefile": .code(name: "Ruby", .ruby),
        "podfile": .code(name: "Ruby", .ruby), "cmakelists.txt": .code(name: "CMake", .shell),
        ".gitignore": .code(name: "Git", .configuration), ".zshrc": .code(name: "Shell", .shell),
        ".bashrc": .code(name: "Shell", .shell), ".zprofile": .code(name: "Shell", .shell),
        "license": .plain, "readme": .plain,
    ]

    private static let extensions: [String: CodeLanguage] = {
        let languages: [(String, SyntaxGrammar, [String])] = [
            ("Swift", .swift, ["swift", "swiftinterface"]),
            ("TypeScript", .script, ["ts", "tsx", "mts", "cts"]),
            ("JavaScript", .script, ["js", "jsx", "mjs", "cjs"]),
            ("C", .c, ["c", "h"]), ("C++", .c, ["cpp", "cc", "cxx", "hpp", "hh", "hxx"]),
            ("Objective-C", .c, ["m", "mm"]), ("Metal", .c, ["metal"]),
            ("C#", .java, ["cs"]), ("Java", .java, ["java"]), ("Kotlin", .java, ["kt", "kts"]),
            ("Scala", .java, ["scala"]), ("Groovy", .java, ["groovy", "gradle"]), ("Dart", .java, ["dart"]),
            ("PHP", .php, ["php"]), ("Go", .go, ["go"]), ("Rust", .rust, ["rs"]), ("Zig", .rust, ["zig"]),
            ("Protocol Buffers", .c, ["proto"]), ("Python", .python, ["py", "pyi", "pyw"]),
            ("Ruby", .ruby, ["rb", "gemspec"]), ("Shell", .shell, ["sh", "bash", "zsh", "fish", "command"]),
            ("Makefile", .shell, ["mk"]), ("CMake", .shell, ["cmake"]), ("Perl", .shell, ["pl", "pm"]),
            ("R", .python, ["r"]), ("Lua", .lua, ["lua"]), ("SQL", .sql, ["sql"]),
            ("JSON", .json, ["json", "jsonc", "json5", "jsonl", "xcstrings", "geojson", "webmanifest"]),
            ("YAML", .yaml, ["yml", "yaml"]), ("TOML", .configuration, ["toml"]),
            ("INI", .configuration, ["ini", "conf", "cfg", "env", "properties", "editorconfig", "xcconfig"]),
            ("HTML", .markup, ["html", "htm", "xhtml"]), ("Vue", .markup, ["vue"]), ("Svelte", .markup, ["svelte"]),
            ("XML", .markup, ["xml", "plist", "entitlements", "storyboard", "xib", "xsd", "xsl"]),
            ("CSS", .style, ["css", "scss", "less"]), ("GraphQL", .script, ["graphql", "gql"]),
        ]
        var result: [String: CodeLanguage] = [
            "md": .markdown, "markdown": .markdown, "mdown": .markdown, "mkd": .markdown, "mdx": .markdown,
            "txt": .plain, "log": .plain, "csv": .plain, "tsv": .plain, "diff": .plain, "patch": .plain,
            "srt": .plain, "vtt": .plain, "lock": .plain,
        ]
        for (name, grammar, extensions) in languages {
            for item in extensions {
                result[item] = .code(name: name, grammar)
            }
        }
        return result
    }()
}

/// The few rules that are enough to color a language.
nonisolated struct SyntaxGrammar: Equatable {
    struct Quote: Equatable {
        let open: String
        let close: String
        var spansLines = false
    }

    var lineComments: [String] = []
    var blockComments: [Quote] = []
    /// Longer ones first.
    var quotes: [Quote] = []
    var keywords: Set<String> = []
    var ignoresCase = false
    /// A word before a colon or an equals sign is a name, as in YAML.
    var hasKeys = false
    var isMarkup = false

    private static let double = Quote(open: "\"", close: "\"")
    private static let single = Quote(open: "'", close: "'")
    private static let template = Quote(open: "`", close: "`", spansLines: true)
    private static let slashes = Quote(open: "/*", close: "*/", spansLines: true)

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(separator: " ").map(String.init))
    }

    static let swift = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes],
        quotes: [Quote(open: "\"\"\"", close: "\"\"\"", spansLines: true), double],
        keywords: words("""
        actor any as associatedtype async await break case catch class continue convenience default defer deinit do \
        else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout \
        internal is isolated lazy let mutating nil nonisolated open operator override package private protocol public \
        repeat required rethrows return self Self set some static struct subscript super switch throw throws true try \
        typealias unowned var weak where while
        """),
    )
    static let script = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [template, double, single],
        keywords: words("""
        abstract any as async await boolean break case catch class const continue debugger declare default delete do \
        else enum export extends false finally for from function get if implements import in instanceof interface is \
        keyof let namespace never new null number object of private protected public readonly return satisfies set \
        static string super switch symbol this throw true try type typeof undefined unknown var void while yield
        """),
    )
    static let c = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [double, single],
        keywords: words("""
        auto bool break case catch char class const constexpr continue default define delete do double else endif enum \
        explicit extern false final float for friend goto if ifdef ifndef include inline int long message mutable \
        namespace new noexcept nullptr operator override package private protected public register repeated return \
        self short signed sizeof static struct super switch template this throw true try typedef typename union \
        unsigned using virtual void volatile while NULL YES NO nil
        """),
    )
    static let java = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes],
        quotes: [Quote(open: "\"\"\"", close: "\"\"\"", spansLines: true), double, single],
        keywords: words("""
        abstract as async await base bool boolean break byte case catch char class companion const continue data def \
        default do double else enum extends false final finally float for fun get if implements import in int interface \
        internal is late lateinit long namespace native new null object open operator out override package private \
        protected public readonly record required return sealed set short static string struct super suspend switch \
        synchronized this throw throws trait true try typeof using val var virtual void volatile when where while with \
        yield
        """),
    )
    static let php = SyntaxGrammar(
        lineComments: ["//", "#"], blockComments: [slashes], quotes: [double, single],
        keywords: words("""
        abstract and array as break case catch class const continue declare default do echo else elseif extends false \
        final finally fn for foreach function global if implements include instanceof interface match namespace new \
        null or private protected public readonly require require_once return static switch this throw trait true try \
        use var while yield
        """),
    )
    static let go = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [template, double, single],
        keywords: words("""
        any bool break byte case chan const continue default defer else error fallthrough false float64 for func go \
        goto if import int int64 interface map nil package range return rune select string struct switch true type uint \
        var
        """),
    )
    /// Without single quotes, which are also the names of lifetimes.
    static let rust = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [Quote(open: "\"", close: "\"", spansLines: true)],
        keywords: words("""
        as async await bool break comptime const continue crate defer dyn else enum errdefer extern false fn for if \
        impl in let loop match mod move mut null orelse pub ref return self Self static str struct super switch test \
        trait true try type undefined union unsafe use usize var where while
        """),
    )
    static let python = SyntaxGrammar(
        lineComments: ["#"], quotes: [
            Quote(open: "\"\"\"", close: "\"\"\"", spansLines: true), Quote(
                open: "'''",
                close: "'''",
                spansLines: true,
            ),
            double, single,
        ],
        keywords: words("""
        and as assert async await break case class continue def del elif else except False finally for from function \
        global if import in is lambda match None nonlocal not or pass raise return self True try while with yield \
        TRUE FALSE NULL
        """),
    )
    static let ruby = SyntaxGrammar(
        lineComments: ["#"], quotes: [double, single],
        keywords: words("""
        alias and begin break case class def do else elsif end ensure false for if in module next nil not or raise redo \
        require require_relative rescue retry return self super then true undef unless until when while yield
        """),
    )
    static let shell = SyntaxGrammar(
        lineComments: ["#"], quotes: [
            Quote(open: "\"", close: "\"", spansLines: true), Quote(open: "'", close: "'", spansLines: true),
        ],
        keywords: words("""
        alias begin break case continue do done echo elif else end esac eval exec exit export fi for function if in \
        include local my return select set shift source sub switch then trap typeset unset until use while
        """),
    )
    static let docker = SyntaxGrammar(
        lineComments: ["#"], quotes: [double, single],
        keywords: words(
            "ADD ARG AS CMD COPY ENTRYPOINT ENV EXPOSE FROM HEALTHCHECK LABEL RUN SHELL USER VOLUME WORKDIR",
        ),
    )
    static let lua = SyntaxGrammar(
        lineComments: ["--"], blockComments: [Quote(open: "--[[", close: "]]", spansLines: true)],
        quotes: [Quote(open: "[[", close: "]]", spansLines: true), double, single],
        keywords: words("""
        and break do else elseif end false for function goto if in local nil not or repeat return then true until while
        """),
    )
    static let sql = SyntaxGrammar(
        lineComments: ["--"], blockComments: [slashes], quotes: [single, double],
        keywords: words("""
        add all alter and as asc begin between by case check column commit constraint create cross default delete desc \
        distinct drop else end exists false foreign from full group having if in index inner insert into is join key \
        left like limit not null offset on or order outer primary references replace returning right rollback select \
        set table then transaction trigger true union unique update using values view when where with
        """),
        ignoresCase: true,
    )
    static let json = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [double], keywords: ["true", "false", "null"],
        hasKeys: true,
    )
    static let yaml = SyntaxGrammar(
        lineComments: ["#"], quotes: [double, single], keywords: ["true", "false", "null", "yes", "no", "on", "off"],
        hasKeys: true,
    )
    static let configuration = SyntaxGrammar(
        lineComments: ["#", ";"], quotes: [Quote(open: "\"\"\"", close: "\"\"\"", spansLines: true), double, single],
        keywords: ["true", "false"], hasKeys: true,
    )
    static let markup = SyntaxGrammar(
        blockComments: [Quote(open: "<!--", close: "-->", spansLines: true)], isMarkup: true,
    )
    static let style = SyntaxGrammar(
        lineComments: ["//"], blockComments: [slashes], quotes: [double, single],
        keywords: ["important", "media", "import", "supports", "keyframes", "include", "mixin", "use"], hasKeys: true,
    )
}

/// Finds what to color. It does not understand the language, so it may be
/// wrong in rare cases, but it is fast and never fails.
nonisolated enum SyntaxHighlighter {
    enum Token: Equatable { case comment, string, number, keyword, key }

    struct Span: Equatable {
        let range: NSRange
        let token: Token
    }

    static func spans(in text: String, grammar: SyntaxGrammar) -> [Span] {
        let units = Array(text.utf16)
        var scanner = Scanner(units: units, grammar: grammar)
        scanner.run()
        return scanner.spans
    }

    private struct Scanner {
        let units: [UInt16]
        let grammar: SyntaxGrammar
        var spans: [Span] = []
        private var position = 0
        private let lineComments: [[UInt16]]
        private let blockComments: [(open: [UInt16], close: [UInt16], spansLines: Bool)]
        private let quotes: [(open: [UInt16], close: [UInt16], spansLines: Bool)]

        init(units: [UInt16], grammar: SyntaxGrammar) {
            self.units = units
            self.grammar = grammar
            lineComments = grammar.lineComments.map { Array($0.utf16) }
            blockComments = grammar.blockComments.map { (Array($0.open.utf16), Array($0.close.utf16), true) }
            quotes = grammar.quotes.map { (Array($0.open.utf16), Array($0.close.utf16), $0.spansLines) }
        }

        private static let newline: UInt16 = 10, backslash: UInt16 = 92

        private func matches(_ pattern: [UInt16], at index: Int) -> Bool {
            guard index + pattern.count <= units.count else { return false }
            for offset in pattern.indices where units[index + offset] != pattern[offset] {
                return false
            }
            return true
        }

        private func isWord(_ unit: UInt16) -> Bool {
            (48 ... 57).contains(unit) || (65 ... 90).contains(unit) || (97 ... 122).contains(unit) || unit == 95
                || unit > 127
        }

        private func isDigit(_ unit: UInt16) -> Bool {
            (48 ... 57).contains(unit)
        }

        private mutating func add(_ start: Int, _ token: Token) {
            spans.append(Span(range: NSRange(location: start, length: position - start), token: token))
        }

        /// Moves behind `close`, or to the end of the line or the text.
        private mutating func skip(to close: [UInt16], spansLines: Bool, escapes: Bool) {
            while position < units.count {
                if matches(close, at: position) {
                    position += close.count
                    return
                }
                if units[position] == Self.newline, !spansLines { return }
                position += escapes && units[position] == Self.backslash ? 2 : 1
            }
            position = units.count
        }

        /// Whether the next thing on the line is a colon or an equals sign.
        private func isKey(before index: Int) -> Bool {
            var index = index
            while index < units.count, units[index] == 32 || units[index] == 9 {
                index += 1
            }
            return index < units.count && (units[index] == 58 || units[index] == 61)
        }

        mutating func run() {
            while position < units.count {
                let start = position, unit = units[position]
                // A comment sign inside of a word is part of it, such as in an address.
                let followsWord = start > 0 && !(units[start - 1] == 32 || units[start - 1] < 32)
                if let comment = blockComments.first(where: { matches($0.open, at: start) }) {
                    position += comment.open.count
                    skip(to: comment.close, spansLines: true, escapes: false)
                    add(start, .comment)
                } else if lineComments.contains(where: {
                    matches($0, at: start) && ($0.count > 1 ? start == 0 || units[start - 1] != 58 : !followsWord)
                }) {
                    skip(to: [Self.newline], spansLines: false, escapes: false)
                    add(start, .comment)
                } else if grammar.isMarkup {
                    if unit == 60 { tag() } else { position += 1 }
                } else if let quote = quotes.first(where: { matches($0.open, at: start) }) {
                    position += quote.open.count
                    skip(to: quote.close, spansLines: quote.spansLines, escapes: true)
                    add(start, grammar.hasKeys && isKey(before: position) ? .key : .string)
                } else if isDigit(unit) {
                    while position < units.count, isWord(units[position]) || units[position] == 46 {
                        position += 1
                    }
                    add(start, .number)
                } else if isWord(unit) {
                    word()
                } else {
                    position += 1
                }
            }
        }

        private mutating func word() {
            let start = position
            while position < units.count, isWord(units[position]) || (grammar.hasKeys && units[position] == 45) {
                position += 1
            }
            if grammar.hasKeys, isKey(before: position) { return add(start, .key) }
            // No keyword is longer.
            guard position - start <= 16 else { return }
            let text = String(decoding: units[start ..< position], as: UTF16.self)
            if grammar.keywords.contains(grammar.ignoresCase ? text.lowercased() : text) { add(start, .keyword) }
        }

        /// The name of an element, and its attributes with their values.
        private mutating func tag() {
            let start = position
            position += 1
            while position < units.count, isWord(units[position]) || [47, 33, 63, 45, 58].contains(units[position]) {
                position += 1
            }
            guard position > start + 1 else { return }
            add(start, .keyword)
            while position < units.count, units[position] != 62 {
                let start = position, unit = units[position]
                if unit == 34 || unit == 39 {
                    position += 1
                    skip(to: [unit], spansLines: true, escapes: false)
                    add(start, .string)
                } else if isWord(unit) {
                    while position < units.count, isWord(units[position]) || [45, 58].contains(units[position]) {
                        position += 1
                    }
                    add(start, .key)
                } else {
                    position += 1
                }
            }
            if position < units.count {
                let start = position
                position += 1
                add(start, .keyword)
            }
        }
    }
}
