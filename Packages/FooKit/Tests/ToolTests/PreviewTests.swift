import AppKit
@testable import FooCore
import Foundation
@testable import PreviewTool
import Testing
import UniformTypeIdentifiers

struct FileKindTests {
    private func kind(_ name: String, _ start: String = "text") -> FileKind {
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        return FileKind(type: type, fileName: name, start: Data(start.utf8))
    }

    @Test func `knows the common files`() {
        for name in ["a.swift", "a.json", "a.html", "a.csv", "Makefile", ".gitignore", "a.unknown", "noextension"] {
            #expect(kind(name) == .text, "\(name)")
        }
        #expect(kind("README.md") == .markdown)
        for (name, expected) in [
            ("a.png", .image), ("a.heic", .image), ("a.mov", .video), ("a.mp3", .audio), ("a.pdf", .document),
            ("a.docx", .document), ("a.zip", .other),
        ] as [(String, FileKind)] {
            #expect(kind(name, "\0binary") == expected, "\(name)")
        }
        #expect(kind("a.svg", "<svg/>") == .image)
        #expect(kind("a.rtf", "{\\rtf1") == .document)
    }

    /// The system knows `.ts` only as video.
    @Test func `tells TypeScript from video`() {
        #expect(kind("a.ts", "const a = 1") == .text)
        #expect(kind("a.ts", "G\0\u{1}") == .video)
    }

    @Test func `reads the common encodings`() throws {
        #expect(TextFile(Data("你好".utf8)).text == "你好")
        // The limit may cut a character in half.
        #expect(TextFile(Data("你好".utf8).dropLast()).text == "你")
        #expect(TextFile(Data([0xEF, 0xBB, 0xBF, 0x61])).text == "a")
        let chinese = TextFile(Data([0xC4, 0xE3, 0xBA, 0xC3]))
        #expect(chinese.text == "你好" && chinese.encoding == "GB 18030")
        #expect(try TextFile(#require("a你".data(using: .utf16))).text == "a你")
        #expect(TextFile(Data()).text.isEmpty)
        #expect(TextFile.looksLikeText(Data()) && !TextFile.looksLikeText(Data([0x61, 0])))
    }
}

struct SyntaxHighlighterTests {
    private func tokens(_ text: String, _ name: String) throws -> [String] {
        let grammar = try #require(CodeLanguage(fileName: name)?.grammar)
        return SyntaxHighlighter.spans(in: text, grammar: grammar).map {
            "\($0.token) \((text as NSString).substring(with: $0.range))"
        }
    }

    @Test func `colors code`() throws {
        #expect(try tokens(#"let a = "x\"// y" // 你 let"#, "a.swift") == [
            "keyword let", #"string "x\"// y""#, "comment // 你 let",
        ])
        #expect(try tokens("/* a\nb */ return 0x1F", "a.c") == ["comment /* a\nb */", "keyword return", "number 0x1F"])
        #expect(try tokens("a = 'http://x' # no", "a.py") == ["string 'http://x'", "comment # no"])
        #expect(try tokens(#"{"a": "b", "c": true}"#, "a.json") == [
            #"key "a""#, #"string "b""#, #"key "c""#, "keyword true",
        ])
        #expect(try tokens("SELECT 1", "a.sql") == ["keyword SELECT", "number 1"])
        #expect(try tokens(#"<a href="x">let</a>"#, "a.html") == [
            "keyword <a", "key href", #"string "x""#, "keyword >", "keyword </a", "keyword >",
        ])
    }

    @Test func `survives what is not finished`() throws {
        for text in ["\"", "\"\\", "/*", "<", "<a", "<a b='", "'''", "", "\n\"a\nb"] {
            for name in ["a.swift", "a.py", "a.html", "a.json"] {
                let length = text.utf16.count
                let grammar = try #require(CodeLanguage(fileName: name)?.grammar)
                #expect(SyntaxHighlighter.spans(in: text, grammar: grammar)
                    .allSatisfy { NSMaxRange($0.range) <= length })
            }
        }
    }
}

struct MarkdownRendererTests {
    @Test func `draws the parts of A document`() {
        let source = "---\ntitle: x\n---\n# Title\n\nSome **bold** `code`.\n\n1. one\n2. two\n\n"
            + "| a | b |\n|---|---|\n| c | d |\n\n```swift\nlet a = 1\n```\n\n![secret](https://example.com/a.png)\n"
        let result = MarkdownRenderer.render(source)
        let text = result.string
        #expect(text.hasPrefix("Title\nSome bold code.\n1.\tone\n2.\ttwo\na\nb\nc\nd\nlet a = 1\n"))
        #expect(!text.contains("title: x"))
        var tables = 0, attachments = 0
        result.enumerateAttributes(in: NSRange(location: 0, length: result.length)) { attributes, _, _ in
            let style = attributes[.paragraphStyle] as? NSParagraphStyle
            if style?.textBlocks.contains(where: { $0 is NSTextTableBlock }) == true { tables += 1 }
            if attributes[.attachment] != nil { attachments += 1 }
        }
        #expect(tables == 4 && attachments == 0)
    }
}

struct PreviewActionTests {
    private func action(
        _ code: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = [], media: Bool = false,
    ) -> PreviewAction? {
        PreviewAction(keyCode: code, characters: characters, modifiers: modifiers, isMedia: media)
    }

    @Test func `keys depend on the file`() {
        #expect(action(124) == .step(1) && action(123) == .step(-1))
        #expect(action(124, media: true) == .seek(5) && action(124, "", .command, media: true) == .file(1))
        #expect(action(49, " ") == .close && action(49, " ", media: true) == .togglePlay)
        #expect(action(53) == .dismiss)
        #expect(action(47, ".") == nil && action(47, ".", media: true) == .frame(1))
        // These belong to the text and to other shortcuts.
        #expect(action(124, "", .shift) == nil && action(49, " ", .command) == nil && action(3, "f") == nil)
        #expect(action(3, "f", .command) == .find)
    }
}

@Suite(.serialized)
struct PreviewSessionTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "foo-preview-\(UUID().uuidString)").plain
        try FileManager.default.createDirectory(at: folder.appending(path: "z"), withIntermediateDirectories: true)
        for name in ["a2.txt", "a10.txt", "b.txt", ".hidden", "z/c.txt"] {
            try Data(name.utf8).write(to: folder.appending(path: name))
        }
    }

    private func file(_ name: String) -> URL {
        folder.appending(path: name)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test func `goes through the files next to it`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = PreviewSession([file("a2.txt")])
        // Reading the folder may make macOS ask, so nothing does at first.
        #expect(!session.showsSidebar && session.position == nil && session.rows.count == 1)
        await session.step(by: 1)
        #expect(session.current.name == "a10.txt")
        #expect(session.position?.index == 2 && session.position?.count == 3)
        await session.step(by: 1)
        await session.step(by: 1)
        #expect(session.current.name == "a2.txt")
        await session.step(by: -1)
        #expect(session.current.name == "b.txt")
        try await wait { session.kind == .text }
    }

    @Test func `shows A folder as A tree`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = PreviewSession([folder])
        #expect(session.showsSidebar && session.current.isFolder)
        try await wait { session.rows.count == 5 }
        #expect(session.rows.map(\.entry.name).dropFirst() == ["z", "a2.txt", "a10.txt", "b.txt"])
        session.expand(file("z"))
        try await wait { session.rows.count == 6 }
        #expect(session.rows[2].entry.name == "c.txt" && session.rows[2].depth == 2)
        await session.step(by: 1)
        #expect(session.current.name == "c.txt")
        try FileManager.default.removeItem(at: file("b.txt"))
        await session.refresh()
        #expect(session.rows.count == 5)
    }

    @Test func `recognizes its files`() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = PreviewSession([file("b.txt")]), both = PreviewSession([file("a2.txt"), file("b.txt")])
        #expect(one.matches([file("b.txt")]) && !one.matches([file("a2.txt")]) && !one.matches([folder]))
        #expect(both.matches([file("a2.txt"), file("b.txt")]) && !both.matches([file("b.txt"), file("a2.txt")]))
        #expect(PreviewSession([folder]).matches([URL(filePath: folder.path + "/")]))
    }

    @Test func `reads the loudness of sound`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // One second of 16-bit mono. Only the second half is loud.
        var samples = [Int16](repeating: 0, count: 8000)
        for index in 4000 ..< 8000 {
            samples[index] = index % 2 == 0 ? 16000 : -16000
        }
        func bytes(_ value: some FixedWidthInteger) -> Data {
            withUnsafeBytes(of: value.littleEndian) { Data($0) }
        }
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + 16000)) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
        data += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16000))
        data += bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(UInt32(16000))
        for sample in samples {
            data += bytes(sample)
        }
        let url = file("sound.wav")
        try data.write(to: url)
        let levels = try await Waveform.levels(of: url, count: 10)
        #expect(levels.count == 10 && levels[0] < 0.05 && levels[8] > 0.9)
    }
}

struct DefaultAppsTests {
    private final class Registry: DefaultAppRegistry {
        var apps: [UTType: URL] = [:]
        func defaultApp(for type: UTType) -> URL? {
            apps[type] ?? URL(filePath: "/System/Applications/TextEdit.app")
        }

        func setDefaultApp(_ app: URL, for type: UTType) async throws {
            apps[type] = app
        }
    }

    @Test func `gives files back to the app before`() async throws {
        let name = "foo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let registry = Registry(), foo = URL(filePath: "/Applications/Foo.app")
        registry.apps[.png] = URL(filePath: "/System/Applications/Preview.app")
        let apps = DefaultApps(registry: registry, settings: SettingsStore(defaults: defaults), foo: foo)
        #expect(apps.groups.isEmpty)
        try await apps.set(.images, isDefault: true)
        #expect(apps.groups == [.images] && registry.apps[.png]?.plain == foo)
        try await apps.set(.images, isDefault: false)
        #expect(apps.groups.isEmpty)
        #expect(registry.apps[.png]?.lastPathComponent == "Preview.app")
        #expect(registry.apps[.jpeg]?.lastPathComponent == "TextEdit.app")
    }
}
