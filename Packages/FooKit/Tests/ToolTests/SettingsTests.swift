import AppKit
@testable import FooCore
import Foundation
@testable import ScreenshotTool
import Testing

struct SettingsTests {
    private let defaults = UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")!
    private let number = SettingKey<Int>("test.number", default: 5, in: 1 ... 10)
    private let mode = SettingKey<Appearance>("test.mode", default: .system)

    @Test func `stores values as text`() {
        let store = SettingsStore(defaults: defaults)
        #expect(store[number] == 5)
        store[number] = 7
        #expect(defaults.string(forKey: "test.number") == "7")
        #expect(SettingsStore(defaults: defaults)[number] == 7)
    }

    @Test func `ignores invalid stored values`() {
        defaults.set("99", forKey: "test.number")
        defaults.set("pink", forKey: "test.mode")
        let store = SettingsStore(defaults: defaults)
        #expect(store[number] == 5)
        #expect(store[mode] == .system)
    }

    @Test func `checks values from the command line`() {
        let store = SettingsStore(defaults: defaults)
        store.register(number)
        store.register(mode)
        #expect(store.set("3", forName: "test.number"))
        #expect(!store.set("11", forName: "test.number"))
        #expect(!store.set("x", forName: "test.number"))
        #expect(!store.set("1", forName: "test.unknown"))
        #expect(store.entry(named: "test.number")?.value == "3")
        #expect(store.entry(named: "test.mode")?.allowed == ["system", "light", "dark"])
        store.set(nil, forName: "test.number")
        #expect(store[number] == 5)
    }

    @Test func `tells observers`() {
        let store = SettingsStore(defaults: defaults)
        var values: [Int] = []
        store.observe(number) { values.append($0) }
        store[number] = 6
        store[number] = 6
        #expect(values == [6])
    }
}

struct LocalizationTests {
    @Test func `resolves the language`() {
        #expect(AppLanguage.english.locale.identifier == "en")
        #expect(AppLanguage.simplifiedChinese.locale.identifier == "zh-Hans")
    }

    @Test func `translates at once`() {
        let previous = Localization.shared.locale
        defer { Localization.shared.apply(previous.identifier == "zh-Hans" ? .simplifiedChinese : .english) }
        Localization.shared.apply(.simplifiedChinese)
        #expect(Permission.microphone.title == "麦克风")
        Localization.shared.apply(.english)
        #expect(Permission.microphone.title == "Microphone")
    }
}

struct HotKeyTests {
    @Test(arguments: [
        "opt+cmd+4",
        "ctrl+opt+shift+cmd+a",
        "f5",
        "cmd+space",
    ]) func `survives A round trip`(text: String) throws {
        let hotKey = try #require(HotKey(settingText: text))
        #expect(hotKey.settingText == text)
    }

    @Test(arguments: ["", "cmd+", "a", "shift+a", "cmd+nokey", "hyper+a"]) func rejects(text: String) {
        #expect(HotKey(settingText: text) == nil)
    }

    @Test func `none is different from unset`() {
        #expect(HotKeySetting(settingText: "none")?.hotKey == nil)
        #expect(HotKeySetting(settingText: "nonsense") == nil)
    }
}

struct CommandRegistryTests {
    private final class Module: FooModule {
        let id = "test"
        var runs = 0
        private(set) lazy var commands = [
            FooCommand(id: "test.ok", title: "OK", symbol: "circle") { [unowned self] in runs += 1 },
            FooCommand(id: "test.captures", title: "Captures", symbol: "circle", capturesPanel: true) {},
            FooCommand(id: "test.fails", title: "Fails", symbol: "circle") { throw FooError.failed("Broken") },
            FooCommand(id: "test.cancels", title: "Cancels", symbol: "circle") { @MainActor in
                throw FooError.cancelled
            },
        ]
    }

    @Test func `runs commands and reports failures`() async throws {
        let module = Module()
        let store = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: store)
        var failures: [String] = [], started: [String] = []
        registry.didFail = { failures.append($0.localizedDescription) }
        registry.willRun = { id, _ in started.append(id) }
        for id in ["test.ok", "test.fails", "test.cancels", "test.unknown"] {
            registry.run(id)
        }
        for _ in 0 ..< 50 where started.count < 3 || failures.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(module.runs == 1)
        // The user knows about a cancellation.
        #expect(failures == ["Broken"])
        #expect(started.sorted() == ["test.cancels", "test.fails", "test.ok"])
    }

    @Test func `only a shortcut for a capture keeps the panel`() async throws {
        let module = Module()
        let store = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: store)
        var kept: [Bool] = []
        registry.willRun = { kept.append($1) }
        try await registry.perform("test.captures", fromHotKey: true)
        try await registry.perform("test.captures")
        try await registry.perform("test.ok", fromHotKey: true)
        #expect(kept == [true, false, false])
    }

    private final class ChangingModule: FooModule {
        let id = "changing"
        var commands: [FooCommand] = []
    }

    @Test func `follows a module whose commands change`() async throws {
        let module = ChangingModule()
        let store = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: store)
        #expect(registry.commands.isEmpty)
        var runs = 0
        let command = FooCommand(id: "changing.a", title: "A", symbol: "circle") { runs += 1 }
        module.commands = [command]
        registry.commandsDidChange()
        try await registry.perform("changing.a")
        #expect(runs == 1)
        #expect(store.registeredNames == ["hotkey.changing.a"])

        // The shortcut is still there when the command comes back.
        let hotKey = try #require(HotKey(settingText: "ctrl+opt+shift+cmd+f19"))
        registry.setHotKey(hotKey, for: command)
        module.commands = []
        registry.commandsDidChange()
        #expect(registry.command("changing.a") == nil)
        module.commands = [command]
        registry.commandsDidChange()
        #expect(registry.hotKey(for: command) == hotKey)
        registry.suspendHotKeys()
    }
}

struct ColorFormatTests {
    @Test(arguments: [
        (ColorFormat.hex, "#FF8000"), (.rgb, "rgb(255, 128, 0)"), (.hsl, "hsl(30, 100%, 50%)"),
        (.swiftUI, "Color(red: 1.000, green: 0.502, blue: 0.000)"),
    ])
    func `writes orange`(format: ColorFormat, expected: String) {
        #expect(format.string(red: 1, green: 128 / 255, blue: 0) == expected)
    }

    @Test func `matches reference values for OKLCH`() {
        // From the CSS Color 4 definition of sRGB red and white.
        #expect(ColorFormat.oklch.string(red: 1, green: 0, blue: 0) == "oklch(62.8% 0.258 29.2)")
        #expect(ColorFormat.oklch.string(red: 1, green: 1, blue: 1) == "oklch(100.0% 0.000 0.0)")
    }

    @Test func `handles gray`() {
        #expect(ColorFormat.hsl.string(red: 0.5, green: 0.5, blue: 0.5) == "hsl(0, 0%, 50%)")
    }
}
