import ArgumentParser
@testable import FooCLIKit
@testable import FooProtocol
import Foundation
import Testing

struct APIModuleTests {
    private let rect = ScreenRect(x: 0, y: 0, width: 800, height: 600)
    private let question = Question("Secret question", detail: "Secret detail")
    private let call = PluginCallCommand(plugin: "counter", interface: "add", arguments: .string("secret"))

    /// The settings and plugins store these texts.
    @Test func `keeps the names of modules`() {
        #expect(APIModule.allCases.map(\.rawValue) == [
            "tool.screenshot",
            "tool.recording",
            "tool.preview",
            "tool.speech",
            "ui",
            "ai",
            "plugin",
            "app",
        ])
        #expect(APIModule.defaults.isDisjoint(with: [.screenshot, .recording, .ai]))
        #expect(APIModule.screenshot.commandLine == "foo tool screenshot")
    }

    @Test func `names start with the module`() {
        #expect(CaptureCommand.name == "tool.screenshot.capture")
        #expect(HistoryCommand<ScreenshotAPI>.name == "tool.screenshot.history")
        #expect(HistoryCommand<RecordingAPI>.name == "tool.recording.history")
        #expect(StopRecordingCommand.name == "tool.recording.stop")
        #expect(ConfigSetCommand.name == "app.config.set")
        #expect(StatusCommand.isAlwaysAllowed && !ConfigGetCommand.isAlwaysAllowed)
    }

    @Test func `describes calls without private text`() throws {
        var capture = CaptureCommand(target: .area(rect))
        #expect(capture.auditDetail == "area 0,0,800,600")
        capture.output = "/tmp/a.png"
        #expect(capture.auditDetail == "area 0,0,800,600 → /tmp/a.png")
        capture.isTransient = true
        #expect(capture.auditDetail == "area 0,0,800,600")
        #expect(OpenPreviewCommand(paths: ["/a"]).auditDetail == "/a")
        #expect(OpenPreviewCommand(paths: ["/a", "/b", "/c"]).auditDetail == "/a + 2")
        #expect(RecordStartCommand(target: .screen(7)).auditDetail == "screen 7")
        #expect(ConfigSetCommand(key: "a.b", value: "secret").auditDetail == "a.b")
        #expect(call.auditDetail == "counter add")
        for command in [InputCommand(question: question), ConfirmCommand(question: question)] as [any RemoteCommand] {
            #expect(command.auditDetail == nil)
        }
        #expect(ChooseCommand(question: question, choices: ["secret"]).auditDetail == nil)
        #expect(SpeakCommand(text: "secret").auditDetail == nil)
        for (model, detail) in [
            (#""a/b/c:free""#, "a/b/c:free"), (#""a secret/question""#, nil), (#""secret""#, nil), ("null", nil),
        ] as [(String, String?)] {
            let request = #"{"context":{"messages":["secret"]},"model":\#(model)}"#
            #expect(try AIStreamCommand(json: Data(request.utf8)).auditDetail == detail)
        }
    }

    /// The app writes this for any numbers a caller sends.
    @Test func `writes any rectangle`() {
        #expect(ScreenRect(x: 1e300, y: -.infinity, width: .nan, height: -0.4).description.contains("inf,nan,0"))
        #expect(ScreenRect(x: -100.9, y: 2.5, width: 3, height: 4).description == "-100,2,3,4")
    }

    @Test func `sends the caller and the command`() throws {
        let caller = CallerInfo(name: "test", executable: "/bin/test", processID: 7)
        let request = try RequestHeader.request(PinCommand(path: "/a\nb"), caller: caller)
        let (header, json) = try RequestHeader.split(request)
        #expect(header.command == "tool.screenshot.pin" && header.version == WireFormat.version)
        #expect(header.caller == caller)
        #expect(try PinCommand(json: json).path == "/a\nb")
        #expect(RemoteError(.notAllowed, "").exitStatus == 6)
    }

    @Test func `reads every reply that it writes`() throws {
        let json = Data(#"{"error":{"a":"}"}}"#.utf8)
        for reply in [Reply.event(json), .result(json), .failure(RemoteError(.cancelled, "\"No\""))] {
            #expect(try Reply(frame: reply.frame) == reply)
            #expect((try? JSONSerialization.jsonObject(with: reply.frame)) != nil)
        }
    }
}

struct HelpTests {
    private func help(_ arguments: [String], open modules: Set<APIModule>?) -> String {
        do {
            var command = try FooCLI.parseAsRoot(arguments)
            try command.run()
            return ""
        } catch {
            return CommandList.$open.withValue(modules) { FooCLI.fullMessage(for: error) }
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

    @Test(arguments: [["--help"], ["-h"], ["help"]]) func `lists what is open`(arguments: [String]) {
        #expect(commands(in: help(arguments, open: APIModule.defaults)) == ["tool", "ui", "plugin", "app"])
        #expect(commands(in: help(["tool", "-h"], open: APIModule.defaults)) == ["preview", "speech"])
        #expect(commands(in: help(arguments, open: [.recording])) == ["tool", "plugin", "app"])
        #expect(commands(in: help(["tool", "-h"], open: [.recording])) == ["recording"])
        // The number of commands that are missing.
        #expect(help(arguments, open: APIModule.defaults).contains("1"))
    }

    /// Without it, nobody would find the guide.
    @Test func `always shows what needs no right`() {
        #expect(commands(in: help(["-h"], open: [])) == ["plugin", "app"])
        #expect(commands(in: help(["plugin", "-h"], open: [])) == ["guide", "types", "try"])
        #expect(commands(in: help(["plugin", "-h"], open: [.plugin])).count == 13)
        #expect(commands(in: help(["app", "-h"], open: [])) == ["status"])
    }

    @Test func `lists everything when nothing is known`() {
        #expect(commands(in: help(["-h"], open: nil)) == ["tool", "ui", "ai", "plugin", "app"])
        #expect(commands(in: help(["tool", "screenshot", "-h"], open: nil)) == [
            "area", "window", "screen", "scroll", "ocr", "color", "pin", "windows", "displays", "history",
        ])
    }

    @Test func `still explains A hidden command`() {
        #expect(help(["tool", "screenshot", "area", "-h"], open: [.ui]).contains("--rect"))
        #expect(help(["help", "tool", "screenshot", "area"], open: [.ui]).contains("--rect"))
        #expect(commands(in: help(["tool", "recording", "-h"], open: [.ui])).contains("stop"))
    }

    @Test func `completions contain every command`() {
        #expect(!CommandList.isShown(for: ["--generate-completion-script", "fish"]))
        #expect(!CommandList.isShown(for: ["--generate-completion-script=zsh"]))
        #expect(!CommandList.isShown(for: ["--version"]))
        #expect(CommandList.isShown(for: []))
        #expect(CommandList.isShown(for: ["-h"]))
    }

    @Test func `every module belongs to A command`() {
        let entries = FooCLI.commands.entries + ToolCommand.commands.entries + Plugin.commands.entries
            + AppCommand.commands.entries
        #expect(Set(entries.flatMap(\.modules)) == Set(APIModule.allCases))
    }
}
