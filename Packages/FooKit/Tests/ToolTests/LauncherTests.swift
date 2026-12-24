import AppKit
@testable import FooCore
@testable import FooUI
import Foundation
@testable import Launcher
import SwiftUI
import Testing

struct SearchTextTests {
    @Test(arguments: [
        ("音乐", ["yin", "yue"]), ("长城", ["chang", "cheng"]), ("重庆银行", ["chong", "qing", "yin", "hang"]),
        ("微信", ["wei", "xin"]), ("西安", ["xi", "an"]),
    ])
    func `reads words, not single characters`(name: String, syllables: [String]) {
        let found = Pinyin.parts(of: name).flatMap { part -> [String] in
            if case let .syllables(syllables) = part { syllables } else { [] }
        }
        #expect(found == syllables)
    }

    @Test func `splits only into as many syllables as there are characters`() {
        #expect(Pinyin.split("xian", like: ["xi", "an"]) == ["xi", "an"])
        #expect(Pinyin.split("xian", like: ["xian"]) == ["xian"])
        #expect(Pinyin.split("yinyue", like: ["yin", "le"]) == ["yin", "yue"])
        #expect(Pinyin.split("yin", like: ["yin", "le"]) == nil)
    }
}

struct MatcherTests {
    private func score(_ query: String, _ name: String) -> Double? {
        Matcher.score(SearchText.query(query), in: SearchText(name))
    }

    @Test(arguments: [
        ("luping", "录屏"), ("yinyue", "音乐"), ("微信", "微信"), ("weixin", "微信"), ("wx", "微信"), ("weix", "微信"), (
            "wei xin",
            "微信",
        ),
        ("vsc", "Visual Studio Code"), ("code", "Visual Studio Code"), ("vscode", "Visual Studio Code"),
        ("visual code", "Visual Studio Code"), ("jqqy", "截取区域"), ("区域", "截取区域"), ("te", "TextEdit"),
        ("edit", "TextEdit"), ("qqyy", "QQ音乐"), ("chrm", "Google Chrome"), ("cafe", "Café"), (
            "capture",
            "capture.area",
        ),
    ])
    func finds(query: String, name: String) {
        #expect(score(query, name) != nil)
    }

    @Test(arguments: [
        ("wx", "Xcode"),
        ("zz", "微信"),
        ("", "微信"),
        ("hm", "Google Chrome"),
        ("safarii", "Safari"),
        ("pause", "票据显示程序")
    ])
    func rejects(query: String, name: String) {
        #expect(score(query, name) == nil)
    }

    @Test func `prefers initials of the whole name`() throws {
        #expect(try #require(score("wx", "微信")) > #require(score("wx", "王者万象棋")))
        #expect(try #require(score("jsq", "计算器")) > #require(score("jsq", "活动监视器")))
    }

    @Test func `prefers closer matches`() throws {
        let names = ["Notes", "Notes Pro", "My Notes", "Nice Old Test Editor Set", "Keynotes"]
        let scores = try names.map { try #require(score("notes", $0)) }
        #expect(scores == scores.sorted(by: >) && Set(scores).count == scores.count)
    }
}

struct LauncherSearchTests {
    private func app(_ name: String, aliases: [String] = [], lastUsed: Date? = nil) -> LauncherItem {
        let url = URL(filePath: "/Applications/\(name).app")
        return LauncherItem(InstalledApp(url: url, name: name, aliases: aliases, lastUsed: lastUsed), detail: "") {}
    }

    private func titles(_ query: String, _ items: [LauncherItem], weights: [String: Double] = [:]) -> [String] {
        LauncherSearch.results(for: query, in: items, limit: 8) { weights[$0] ?? 0 }.map(\.title)
    }

    @Test func `finds other names`() {
        let items = [app("日历", aliases: ["Calendar", "iCal"]), app("微信", aliases: ["WeChat"])]
        #expect(titles("ical", items) == ["日历"])
        #expect(titles("rili", items) == ["日历"])
        #expect(titles("wechat", items) == ["微信"])
    }

    @Test func `finds commands by title and identifier`() {
        let command = LauncherItem(command: "capture.area", title: "截取区域", detail: "", symbol: "") {}
        for query in ["截取", "jqqy", "capture", "area"] {
            #expect(titles(query, [app("Safari"), command]) == ["截取区域"])
        }
    }

    @Test func `use moves an item up`() {
        let items = [app("CodeEdit"), app("Visual Studio Code"), app("Encoder")]
        #expect(titles("code", items) == ["CodeEdit", "Visual Studio Code", "Encoder"])
        let weights = [items[1].id: 4.0, items[2].id: 100.0]
        #expect(titles("code", items, weights: weights) == ["Visual Studio Code", "CodeEdit", "Encoder"])
    }

    @Test func `an empty query lists what was used`() {
        let items = [
            app("Never"), app("Yesterday", lastUsed: .now.addingTimeInterval(-86400)), app("Today", lastUsed: .now),
            app("From Foo"),
        ]
        #expect(titles(" ", items, weights: [items[3].id: 1]) == ["From Foo", "Today", "Yesterday"])
        #expect(titles("!", items) == [])
    }

    @Test func `open windows come first until something is typed`() {
        let window = LauncherItem(
            command: "plugin.counter", title: "Counter", detail: "", symbol: "", hasOpenWindow: true,
        ) {}
        let items = [app("Code", lastUsed: .now), app("Notes", lastUsed: .now), window]
        let weights = [items[0].id: 100.0]
        #expect(titles("", items, weights: weights) == ["Counter", "Code", "Notes"])
        #expect(titles("co", items, weights: weights) == ["Code", "Counter"])
        #expect(titles("notes", items) == ["Notes"])
    }

    @Test func `keeps the selection when apps are added`() {
        let model = LauncherModel { _ in 0 }
        model.items = [app("Notes"), app("Notion")]
        model.query = "not"
        model.move(by: 1)
        #expect(model.selected?.title == "Notion")
        model.items = [app("Notability"), app("Notes"), app("Notion")]
        #expect(model.selected?.title == "Notion")
        model.move(by: 1)
        #expect(model.selection == 0)
        model.query = "zzz"
        model.move(by: 1)
        #expect(model.selected == nil)
    }
}

struct LauncherPanelTests {
    private func command(_ title: String) -> LauncherItem {
        LauncherItem(command: title, title: title, detail: "", symbol: "") {}
    }

    @Test func `starts again each time it opens`() {
        var weights = ["A": 2.0, "B": 1.0]
        let model = LauncherModel { weights[$0] ?? 0 }
        model.reset(with: [command("A"), command("B")])
        model.query = "b"
        model.showsNumbers = true
        model.hovered = "B"
        // What was just opened comes first, and is selected.
        weights["B"] = 3
        model.reset(with: [command("A"), command("B")])
        #expect(model.query.isEmpty && !model.showsNumbers && model.hovered == nil)
        #expect(model.results.map(\.title) == ["B", "A"])
        #expect(model.selection == 0)
    }

    /// The panel is prepared while it is hidden.
    @Test func `takes the size of its content while hidden`() {
        let model = LauncherModel { _ in 1 }
        let panel = LauncherPanel(model: model, open: { _ in }, dismiss: {})
        panel.layOut()
        let empty = panel.frame.height
        model.reset(with: [command("A"), command("B")])
        panel.layOut()
        #expect(panel.frame.height > empty + 80)
        model.reset(with: [])
        panel.layOut()
        #expect(panel.frame.height == empty)
        #expect(!panel.isVisible)
    }
}

struct LauncherStorageTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)")

    @Test func `remembers use, and forgets it slowly`() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "launcher.json")
        let now = Date.now
        let store = UsageStore(url: file)
        store.record("a", at: now.addingTimeInterval(-14 * 86400))
        store.record("a", at: now)
        let restored = UsageStore(url: file)
        #expect(abs(restored.weight(of: "a", at: now) - 1.5) < 0.01)
        #expect(restored.weight(of: "b") == 0)
        restored.record("b", at: now.addingTimeInterval(365 * 86400))
        #expect(UsageStore(url: file).weight(of: "a", at: now) == 0)
    }

    @Test func `starts empty with A damaged file`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "launcher.json")
        try Data("nonsense".utf8).write(to: file)
        #expect(UsageStore(url: file).weight(of: "a") == 0)
    }

    /// Spotlight knows nothing about these folders, so the file name is used.
    @Test func `finds apps in subfolders without Spotlight`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in [
            "One.app/Contents/Inner.app",
            "Tools/Two.app",
            "A/B/Three.app",
            "A/B/C/Four.app",
            "Not an app",
            ".Five.app",
        ] {
            try FileManager.default.createDirectory(
                at: folder.appending(path: path), withIntermediateDirectories: true,
            )
        }
        let apps = AppIndex.scan([folder]).map { InstalledApp(url: $0) }
        #expect(Set(apps.map(\.name)) == ["One", "Two", "Three"])
    }
}

struct CommandTests {
    /// Most actions touch the user interface.
    @Test func `actions run on the main thread`() async throws {
        final class Module: FooModule {
            let id = "test"
            var ranOnMain = false
            lazy var commands = [FooCommand(id: "a", title: "", symbol: "") { [unowned self] in
                ranOnMain = pthread_main_np() == 1
            }]
        }
        let module = Module()
        let defaults = try #require(UserDefaults(suiteName: "foo-tests-commands"))
        try await CommandRegistry(modules: [module], settings: SettingsStore(defaults: defaults)).perform("a")
        #expect(module.ranOnMain)
        var item = LauncherItem(command: "a", title: "", detail: "", symbol: "") { module.ranOnMain = false }
        try await item.open()
        #expect(!module.ranOnMain)
        item = LauncherItem(command: "a", title: "", detail: "", symbol: "") {
            module.ranOnMain = pthread_main_np() == 1
        }
        try await item.open()
        #expect(module.ranOnMain)
    }

    @Test func `full title and availability have defaults`() {
        let plain = FooCommand(id: "a", title: "Area", symbol: "") {}
        #expect(plain.fullTitle == "Area" && plain.isAvailable)
        let full = FooCommand(
            id: "a", title: "Area", fullTitle: { "Capture Area" }, symbol: "", isAvailable: { false },
        ) {}
        #expect(full.fullTitle == "Capture Area" && !full.isAvailable)
    }
}

struct LauncherKeyTests {
    private func send(_ selector: Selector, to view: NSTextView = NSTextView()) -> (PanelTextField.Key?, Bool) {
        var received: PanelTextField.Key?
        let field = PanelTextField(text: .constant(""), placeholder: "", fontSize: 22) { received = $0 }
        let isHandled = PanelTextField.Coordinator(field).control(NSTextField(), textView: view, doCommandBy: selector)
        return (received, isHandled)
    }

    @Test func `keys control the list`() {
        #expect(send(#selector(NSResponder.moveDown)) == (.down, true))
        #expect(send(#selector(NSResponder.moveUp)) == (.up, true))
        #expect(send(#selector(NSResponder.insertNewline)) == (.submit, true))
        #expect(send(#selector(NSResponder.cancelOperation)) == (.close, true))
        #expect(send(#selector(NSResponder.moveLeft)) == (nil, false))
    }

    /// Return and the arrows choose a word while 微信 is typed as pinyin.
    @Test func `keys belong to the input method while it composes`() {
        let view = NSTextView()
        view.setMarkedText("wei xin", selectedRange: NSRange(location: 7, length: 0), replacementRange: NSRange())
        #expect(view.hasMarkedText())
        for selector in [
            #selector(NSResponder.insertNewline), #selector(NSResponder.moveDown),
            #selector(NSResponder.cancelOperation),
        ] {
            #expect(send(selector, to: view) == (nil, false))
        }
    }

    @Test func `command and a number open that item`() throws {
        var opened: [String] = []
        var dismissals = 0
        let model = LauncherModel { _ in 0 }
        model.items = ["Note A", "Note B"].map { LauncherItem(command: $0, title: $0, detail: "", symbol: "") {} }
        model.query = "note"
        let panel = LauncherPanel(model: model, open: { opened.append($0.title) }, dismiss: { dismissals += 1 })
        func press(_ key: String) throws -> Bool {
            try panel.performKeyEquivalent(with: #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0,
            )))
        }
        #expect(try press("2") && press("8"))
        #expect(opened == ["Note B"])
        // ⌘Q closes the field, not Foo. A command has no file to show.
        #expect(try press("q") && press("\r"))
        #expect(dismissals == 1)
    }
}
