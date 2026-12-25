import ArgumentParser
@testable import FooCLIKit
import FooProtocol
import Foundation
import Testing

struct CommandLineTests {
    @Test(arguments: [
        ["capture", "area", "--rect", "0,0,10,10", "--copy"], ["capture", "window", "--window", "7", "--no-shadow"],
        ["capture", "screen", "-o", "-", "--format", "heic"], ["record", "start"], [
            "record",
            "start",
            "area",
            "--keys",
        ],
        ["record", "pause"], ["export", "a.mp4", "b.gif", "--from", "1", "--fps", "15"], ["ocr"], ["ocr", "-"],
        ["pin", "a.png"], ["color", "--json"], ["list", "windows"], ["history", "--limit", "3"], ["config", "get"],
        ["config", "set", "general.language", "en"], ["config", "reset", "general.language"], ["settings", "about"],
        ["panel"], ["status"], ["search"], ["search", "wx", "--limit", "3"], ["search", "计算器", "--open", "--json"],
        ["ui", "alert", "Done", "--button", "Fine", "--timeout", "2.5"], ["ui", "confirm", "Sure?"],
        ["ui", "confirm", "Sure?", "--button", "a", "--button", "b", "--cancel-button", "c", "--destructive"],
        ["ui", "input", "Name", "--default", "x", "--placeholder", "y", "--detail", "z", "--multiline"],
        ["ui", "input", "Password", "--secure", "--json"], ["ui", "choose", "Which?"],
        ["ui", "choose", "Which?", "a", "b", "--selected", "b"],
        ["ui", "choose", "Which?", "a", "b", "--selected", "b", "--selected", "a", "--multiple"],
        ["ai", "ask", "Why?"], ["ai", "ask", "-", "-f", "a.png", "--file", "b.txt", "--json"], ["ai", "stream"],
        ["ai", "ask", "Why?", "-f", "-", "-m", "a/b", "--system", "x", "--reasoning", "low", "--timeout", "3"],
        ["ai", "models", "--json"],
    ])
    func accepts(_ arguments: [String]) throws {
        _ = try FooCLI.parseAsRoot(arguments)
    }

    @Test(arguments: [
        ["capture"], ["capture", "moon"], ["capture", "screen", "--rect", "0,0,1,1"], [
            "capture",
            "area",
            "--window",
            "1",
        ],
        ["capture", "screen", "-o", "-", "--json"], ["capture", "screen", "--delay", "-1"],
        ["record", "start", "screen", "-o", "a.gif"], ["record", "start", "--duration", "0"], ["config", "set", "x"],
        ["search", "--open"], ["search", " "], ["search", "a", "--limit", "0"],
        ["ui", "confirm"], ["ui", "alert", " "], ["ui", "alert", "x", "--timeout", "0"],
        ["ui", "alert", "x", "--button", ""], ["ui", "confirm", "x", "--button", "a", "--button", "a"],
        ["ui", "confirm", "x", "--button", "a", "--cancel-button", "a"],
        ["ui", "confirm", "x"] + ["a", "b", "c", "d", "e"].flatMap { ["--button", $0] },
        ["ui", "input", "x", "--secure", "--multiline"], ["ui", "input", "x", "--secure", "--default", "y"],
        ["ui", "choose", "x", "a", "--selected", "b"],
        ["ui", "choose", "x", "a", "b", "--selected", "a", "--selected", "b"],
        ["ai", "ask"], ["ai", "ask", " "], ["ai", "ask", "-", "--file", "-"], ["ai", "ask", "x", "--timeout", "0"],
        ["ai", "ask", "x", "--reasoning", "much"], ["ai", "stream", "--json"],
    ])
    func rejects(_ arguments: [String]) {
        #expect(throws: (any Error).self) { try FooCLI.parseAsRoot(arguments) }
    }

    @Test func `parses rectangles`() {
        #expect(ScreenRect(text: "1,2.5, 30,40") == ScreenRect(x: 1, y: 2.5, width: 30, height: 40))
        #expect(ScreenRect(text: "-100,0,5,5") == ScreenRect(x: -100, y: 0, width: 5, height: 5))
        for text in ["", "1,2,3", "1,2,0,4", "1,2,3,-4", "a,b,c,d", "1,2,3,4,5"] {
            #expect(ScreenRect(text: text) == nil)
        }
    }

    @Test func `aligns columns with chinese text`() {
        #expect(Console.table([["访达", "x"], ["Safari", "y"]]) == "访达    x\nSafari  y")
    }

    @Test func `lists the arguments of plugins`() {
        let plugins = [
            PluginInfo(id: "game", name: "Game", version: nil, hasPage: false, interfaces: [
                .init(name: "status", description: "Status", arguments: nil),
                .init(name: "set", description: "Changes it", arguments: [
                    .init(name: "path", type: .string, required: true, description: "Folder"),
                    .init(name: "side", type: .string, values: [.string("a"), .string("b")], default: .string("a")),
                    .init(name: "on", type: .boolean),
                ]),
            ]),
            PluginInfo(id: "x", name: "X", version: nil, hasPage: false, interfaces: [
                .init(name: "get", description: "Reads it", arguments: []),
            ]),
        ]
        #expect(Plugin.List.describe(plugins) == """
        game  status  Status
        game  set     Changes it
                path  string   \(text("Folder (required)", "Folder（必填）"))
                side  string   \(text("a | b, default a", "a | b，默认 a"))
                on    boolean
        x     get     Reads it
        """)
    }

    @Test func `passes on any JSON`() throws {
        let text = #"{"a":[null,true,1,1.5,"b",{}]}"#
        let value = try WireFormat.decoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value == .object(["a": .array([
            .null, .boolean(true), .integer(1), .number(1.5), .string("b"), .object([:]),
        ])]))
        #expect(value.description == text)
        #expect(JSONValue.string("b").description == "b" && JSONValue.string("").description == #""""#)
    }

    @Test func `writes A question in the format of the sidecar`() throws {
        let image = Data([0x89, 0x50, 0x4E, 0x47, 0xFF])
        let request = try AIRequest(
            model: "a/b", system: nil, question: "Why?",
            files: [.init(image, name: "a.txt"), .init(Data("text".utf8), name: "b.txt")], reasoning: .low,
        )
        #expect(try request.json() == """
        {"context":{"messages":[{"content":[{"data":"iVBOR/8=","mimeType":"image/png","type":"image"},\
        {"text":"<file name=\\"b.txt\\">\\ntext\\n</file>","type":"text"},{"text":"Why?","type":"text"}],\
        "role":"user"}]},"model":"a/b","options":{"reasoning":"low"}}
        """)
        #expect(throws: (any Error).self) { try AIRequest.Part(Data([0xFF, 0xFE, 0x00]), name: "x") }
    }

    @Test func `reads the events of A model`() throws {
        #expect(try AIEvent(#"{"type":"text_delta","contentIndex":0,"delta":"你好"}"#) == .text("你好"))
        #expect(try AIEvent(#"{"type":"thinking_delta","contentIndex":0,"delta":"Hm"}"#) == .other)
        #expect(try AIEvent(#"{"type":"done","message":{"a":1}}"#) == .done(.object(["a": .integer(1)])))
    }

    @Test func `makes paths absolute`() {
        #expect(Paths.absolute("/a/../b.png") == "/b.png")
        #expect(Paths.absolute("x.png").hasPrefix("/"))
        #expect(!Paths.absolute("~/x.png").contains("~"))
    }

    @Test func `reads choices from lines`() {
        #expect(UI.Choose.lines(of: Data("one\r\n\n  two \n \n三".utf8)) == ["one", "  two ", "三"])
        #expect(UI.Choose.lines(of: Data()) == [])
    }
}

struct CallerTests {
    @Test(arguments: [
        ("/bin/zsh", ["-zsh"], nil), ("/bin/zsh", ["/bin/zsh", "-lc", "foo ui alert x"], nil),
        ("/bin/bash", ["bash", "-e", "./scripts/deploy.sh", "now"], "deploy.sh"),
        ("/bin/bash", ["bash", "./scripts/deploy.sh", "now"], "deploy.sh"),
        ("/bin/zsh", ["/bin/zsh", "-u", "/tmp/a.zsh"], "a.zsh"), ("/usr/bin/login", ["login", "-fp", "me"], nil),
        ("/usr/bin/python3", ["python3", "tool.py"], "tool.py"), (
            "/usr/bin/python3",
            ["python3", "-c", "1"],
            "python3",
        ),
        ("/usr/bin/ruby", ["ruby", "-e", "1"], "ruby"),
        ("/x/Python.app/Contents/MacOS/Python", ["/x/bin/python3.14", "a/b.py"], "b.py"),
        (
            "/Applications/No Such.app/Contents/Frameworks/No Such Helper.app/Contents/MacOS/No Such Helper",
            [],
            "No Such",
        ),
        ("/opt/homebrew/bin/tmux", ["tmux"], "tmux"), ("/x/versions/2.1.0", ["claude", "-p"], "claude"),
    ] as [(String, [String], String?)])
    func `names the program`(executable: String, arguments: [String], expected: String?) {
        #expect(Caller.name(executable: executable, arguments: arguments) == expected)
    }

    @Test func `reads the arguments of A process`() throws {
        var buffer = withUnsafeBytes(of: Int32(3).littleEndian) { Array($0) }
        buffer += Array("/bin/sh\0\0\0\0sh\0\0a b\0HOME=/x\0".utf8)
        let process = try #require(Caller.parse(buffer))
        #expect(process.executable == "/bin/sh")
        // An empty argument counts. The environment does not belong to them.
        #expect(process.arguments == ["sh", "", "a b"])
        #expect(Caller.parse([1, 0]) == nil)
    }
}
