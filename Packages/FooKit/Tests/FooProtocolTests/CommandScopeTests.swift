import ArgumentParser
@testable import FooCLIKit
@testable import FooProtocol
import Foundation
import Testing

struct CommandScopeTests {
    private let rect = ScreenRect(x: 0, y: 0, width: 800, height: 600)
    private let question = Question("Secret question", detail: "Secret detail")
    private let call = PluginCallCommand(plugin: "counter", interface: "add", arguments: "\"secret\"", timeout: nil)

    @Test func `every command names what it needs`() {
        #expect(StatusCommand().scope == nil)
        #expect(OpenSettingsCommand(page: nil).scope == .settings)
        #expect(ShowPanelCommand().scope == .panel)
        #expect(ConfigGetCommand(key: nil).scope == .readConfig)
        #expect(ConfigSetCommand(key: "a", value: nil).scope == .writeConfig)
        #expect(ListDisplaysCommand().scope == .list)
        #expect(ListWindowsCommand().scope == .list)
        #expect(ListMicrophonesCommand().scope == .list)
        #expect(HistoryCommand(limit: 1).scope == .history)
        #expect(CaptureCommand(target: .screen(nil)).scope == .capture)
        #expect(RecognizeTextCommand(path: nil).scope == .ocr)
        #expect(PinCommand(path: "").scope == .pin)
        #expect(PickColorCommand().scope == .color)
        #expect(ConfirmCommand(question: question).scope == .ui)
        #expect(InputCommand(question: question).scope == .ui)
        #expect(ChooseCommand(question: question, choices: []).scope == .ui)
        #expect(RecordStartCommand(target: .selectArea).scope == .record)
        #expect(RecordControlCommand(action: .stop).scope == .record)
        #expect(ExportCommand(input: "a", output: "b").scope == .export)
        #expect(AIModelsCommand().scope == .ai)
        #expect(AIStreamCommand(request: "", timeout: nil).scope == .ai)
        #expect(PluginListCommand().scope == nil)
        #expect(call.scope == .plugin("counter"))
        #expect(PluginOpenCommand(plugin: "counter").scope == .plugin("counter"))
        #expect(PluginStatusCommand().scope == .plugins)
        #expect(PluginInstallCommand(path: "/a").scope == .plugins)
        #expect(PluginRestartCommand(plugin: "counter").scope == .plugins)
        #expect(PluginLogCommand(plugin: "counter", lines: 1).scope == .plugins)
    }

    /// Tokens store these texts.
    @Test func `keeps the names of scopes`() {
        let names = [
            "capture", "record", "ocr", "color", "list", "ui", "pin", "panel", "settings", "search", "history",
            "export", "open", "config.get", "config.set", "ai", "plugins",
        ]
        #expect(CommandScope.builtIn.map(\.rawValue) == names)
        #expect(names.map(CommandScope.init) == CommandScope.builtIn)
        #expect(CommandScope(rawValue: "plugin:counter") == .plugin("counter"))
        #expect(CommandScope.plugin("counter").rawValue == "plugin:counter")
        #expect(CommandScope(rawValue: "plugin") == nil)
    }

    /// It can start any command of Foo, also a screenshot.
    @Test func `opening a result needs more than searching`() {
        #expect(SearchCommand(query: "a", limit: 1, opens: false).scope == .search)
        #expect(SearchCommand(query: "a", limit: 1, opens: true).scope == .open)
    }

    @Test func `describes calls without private text`() {
        var capture = CaptureCommand(target: .area(rect))
        #expect(capture.auditDetail == "area 0,0,800,600")
        capture.output = "/tmp/a.png"
        #expect(capture.auditDetail == "area 0,0,800,600 → /tmp/a.png")
        capture.isTransient = true
        #expect(capture.auditDetail == "area 0,0,800,600")
        #expect(RecordStartCommand(target: .screen(7)).auditDetail == "screen 7")
        #expect(ConfigSetCommand(key: "a.b", value: "secret").auditDetail == "a.b")
        #expect(SearchCommand(query: "secret", limit: 1, opens: true).auditDetail == nil)
        #expect(call.auditDetail == "counter add")
        for command in [InputCommand(question: question), ConfirmCommand(question: question)] as [any RemoteCommand] {
            #expect(command.auditDetail == nil)
        }
        #expect(ChooseCommand(question: question, choices: ["secret"]).auditDetail == nil)
        for (model, detail) in [
            (#""a/b/c:free""#, "a/b/c:free"), (#""a secret/question""#, nil), (#""secret""#, nil), ("null", nil), (
                "{",
                nil,
            ),
        ] as [(String, String?)] {
            let request = #"{"context":{"messages":["secret"]},"model":\#(model)}"#
            #expect(AIStreamCommand(request: request, timeout: nil).auditDetail == detail)
        }
    }

    /// The app writes this for any numbers a caller sends.
    @Test func `writes any rectangle`() {
        #expect(ScreenRect(x: 1e300, y: -.infinity, width: .nan, height: -0.4).description.contains("inf,nan,0"))
        #expect(ScreenRect(x: -100.9, y: 2.5, width: 3, height: 4).description == "-100,2,3,4")
    }

    @Test func `sends the token and the caller`() throws {
        let caller = CallerInfo(name: "test", executable: "/bin/test", processID: 7)
        let data = try WireFormat.encoder().encode(RequestEnvelope(StatusCommand(), token: "foo_x", caller: caller))
        let header = try WireFormat.decoder().decode(RequestHeader.self, from: data)
        #expect(header.token == "foo_x")
        #expect(header.caller == caller)
        #expect(RemoteError(.notAllowed, "").exitStatus == 6)
    }
}

struct HelpTests {
    private func help(_ arguments: [String], allowing scopes: Set<CommandScope>?) -> String {
        do {
            var command = try FooCLI.parseAsRoot(arguments)
            try command.run()
            return ""
        } catch {
            return CommandList.$allowed.withValue(scopes) { FooCLI.fullMessage(for: error) }
        }
    }

    /// The names in the list of subcommands.
    private func commands(in help: String) -> [String] {
        help.split(separator: "\n", omittingEmptySubsequences: false)
            .drop { !$0.hasPrefix("SUBCOMMANDS:") }.dropFirst().prefix { !$0.isEmpty }
            // Descriptions that continue on another line start further to the right.
            .filter { !$0.hasPrefix("   ") }
            .compactMap { $0.split(separator: " ").first.map(String.init) }
    }

    @Test(arguments: [["--help"], ["-h"], ["help"]]) func `lists what the caller may do`(arguments: [String]) {
        let text = help(arguments, allowing: [.ui, .open])
        #expect(commands(in: text) == ["search", "ui", "plugin", "status"])
        #expect(text.contains("12"))
    }

    /// Without it, nobody would find the guide.
    @Test func `always shows plugins, but only the commands that work`() {
        #expect(commands(in: help(["-h"], allowing: [])) == ["plugin", "status"])
        #expect(commands(in: help(["plugin", "-h"], allowing: [.ui])) == ["list", "guide"])
        #expect(commands(in: help(["plugin", "-h"], allowing: [.plugin("a")])) == ["list", "call", "open", "guide"])
        let author = commands(in: help(["plugin", "-h"], allowing: [.plugins]))
        #expect(author == ["list", "guide", "install", "status", "restart", "log"])
    }

    @Test func `lists everything when nothing is known`() {
        #expect(commands(in: help(["-h"], allowing: nil)).count == FooCLI.commands.entries.count)
    }

    @Test func `reading and changing settings are separate`() {
        #expect(commands(in: help(["config", "-h"], allowing: [.readConfig])) == ["get"])
        #expect(commands(in: help(["config", "-h"], allowing: [.writeConfig])) == ["set", "reset"])
        #expect(commands(in: help(["-h"], allowing: [.readConfig])) == ["plugin", "config", "status"])
    }

    @Test func `still explains A hidden command`() {
        #expect(help(["capture", "-h"], allowing: [.ui]).contains("--rect"))
        #expect(help(["help", "capture"], allowing: [.ui]).contains("--rect"))
        #expect(commands(in: help(["record", "-h"], allowing: [.ui])).contains("stop"))
    }

    @Test func `completions contain every command`() {
        #expect(!CommandList.isShown(for: ["--generate-completion-script", "fish"]))
        #expect(!CommandList.isShown(for: ["--generate-completion-script=zsh"]))
        #expect(!CommandList.isShown(for: ["--version"]))
        #expect(CommandList.isShown(for: []))
        #expect(CommandList.isShown(for: ["-h"]))
    }

    @Test func `every scope belongs to A command`() {
        // `foo plugin` is always shown, so its scope is only named inside of it.
        let scopes = FooCLI.commands.entries.flatMap(\.scopes) + [.plugins]
        #expect(Set(scopes) == Set(CommandScope.builtIn))
        #expect(scopes.count == CommandScope.builtIn.count)
        #expect(Plugin.commands.entries.contains { $0.scopes == [.plugins] })
    }
}
