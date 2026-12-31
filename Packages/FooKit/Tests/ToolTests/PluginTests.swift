import AppKit
import Darwin
@testable import FooCore
import FooProtocol
import Foundation
import Network
@testable import Plugins
import Testing

struct PluginManifestTests {
    private func manifest(_ changes: [String: Any] = [:]) throws -> PluginManifest {
        let file: [String: Any] = ["id": "a", "name": "A", "command": ["./run"]]
        return try PluginManifest(data: JSONSerialization.data(withJSONObject: file.merging(changes) { $1 }))
    }

    @Test func `fills in what is left out`() throws {
        let small = try manifest()
        #expect(small.command == ["./run"] && small.version == nil && small.permissions.isEmpty)
        #expect(small.symbol == "puzzlepiece.extension")
        #expect(try manifest(["symbol": "number"]).symbol == "number")
        #expect(try manifest(["symbol": "no such symbol"]).symbol == "puzzlepiece.extension")
        #expect(try manifest(["permissions": ["ui", "tool.screenshot"]]).permissions == [.ui, .screenshot])
    }

    /// The members of the older format are only unknown ones.
    @Test(arguments: ["service", "views", "commands", "colour"]) func `names what it does not know`(name: String) {
        #expect { try manifest([name: ["a"]]) } throws: { error in
            error.localizedDescription.contains("“\(name)”") && error.localizedDescription.contains("permissions")
        }
        #expect(throws: Never.self) { try manifest(["$schema": "https://example.com/plugin.json"]) }
    }

    @Test(arguments: ["", "A", "a b", "../a", "a/b", "-a", "a..b", "a.", "ä", String(repeating: "a", count: 65)])
    func `rejects an identifier`(id: String) {
        #expect(throws: FooError.self) { try manifest(["id": id]) }
    }

    @Test(arguments: ["a", "dev.semicoder.counter", "a-1"]) func `accepts an identifier`(id: String) throws {
        #expect(try manifest(["id": id]).id == id)
    }

    @Test func `rejects other mistakes`() {
        let wrong: [[String: Any]] = [
            ["name": " "], ["command": [String]()], ["command": [""]], ["command": "node main.js"],
            ["command": ["a\0b"]], ["permissions": ["capture"]], ["version": "2"], ["description": ""], ["id": "foo"],
            ["requires": ["foo": "0.6"]], ["requires": ["a": "1.0.0"]], ["requires": ["B": "1.0.0"]],
        ]
        for changes in wrong {
            #expect(throws: FooError.self, "\(changes)") { try manifest(changes) }
        }
        #expect(throws: FooError.self) { try PluginManifest(data: Data(#"{"id":"a","name":"A"}"#.utf8)) }
        #expect(throws: FooError.self) { try PluginManifest(data: Data("{".utf8)) }
    }
}

/// What programs send, as `sdk/src/foo.ts` writes it.
struct PluginOffersTests {
    private func read<Value: Decodable>(_ json: [String: Any], as _: Value.Type = Value.self) throws -> Value {
        try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func interface(_ arguments: [[String: Any]]) throws -> PluginInterface {
        try read(["name": "a", "arguments": arguments])
    }

    @Test func `reads commands and icons`() throws {
        #expect(try read(["id": "go", "title": "Go"]) == PluginCommand(
            id: "go", title: "Go", symbol: nil, description: nil, isInPanel: false,
        ))
        let tray: PluginTray = try read([
            "id": "main", "title": "5:00", "view": ["file": "ui/index.html", "width": 260], "hasMenu": false,
        ])
        #expect(tray.view == .init(
            content: .file("ui/index.html"), size: CGSize(width: 260, height: 480), isDetached: false,
        ))
        #expect(try read(["id": "main"], as: PluginTray.self).view == nil)
        for title in [String(repeating: "a", count: 41), "a\nb"] {
            #expect(throws: FooError.self) { try read(["id": "main", "title": title], as: PluginTray.self) }
        }
        for id in ["", "a/b", "a b", ".a"] {
            #expect(throws: FooError.self, "\(id)") { try read(["id": id, "title": "A"], as: PluginCommand.self) }
        }
        #expect(throws: FooError.self) { try read(["id": "a", "title": " "], as: PluginCommand.self) }
    }

    @Test func `reads windows`() throws {
        let window: PluginWindowOptions = try read(["id": "main", "path": "/"])
        #expect(window == .init(
            id: "main", title: nil, content: .path("/"), size: CGSize(width: 900, height: 640), isResizable: true,
            hasFrame: true, hidesOnBlur: false, isInDock: true, isShown: true, hasClose: false,
        ))
        let popup: PluginWindowOptions = try read([
            "id": "main", "file": "a.html", "width": 1, "height": 1e9, "hideOnBlur": true, "frame": false,
        ])
        #expect(popup.size == CGSize(width: 160, height: 4000) && !popup.hasFrame && !popup.isInDock)
    }

    /// The path is appended to the address, so it could name another host.
    @Test func `rejects other places`() {
        for path in ["", "a", "@example.com/", "//example.com", "/\\example.com", "http://example.com"] {
            #expect(throws: FooError.self, "\(path)") { try read(["path": path], as: PluginContent.self) }
        }
        for name in ["", "/etc/hosts", "../a.html", "ui/../../a.html", "./a.html", "ui/", "a\0.html"] {
            #expect(throws: FooError.self, "\(name)") { try read(["file": name], as: PluginContent.self) }
        }
        #expect(throws: FooError.self) { try read([:], as: PluginContent.self) }
        #expect(throws: FooError.self) { try read(["path": "/", "file": "a.html"], as: PluginContent.self) }
    }

    @Test func `reads the arguments of an interface`() throws {
        #expect(try interface([]).arguments == [])
        #expect(try interface([
            ["name": "projectPath", "type": "string", "required": true, "description": "Folder"],
            ["name": "size", "type": "number", "values": [1, 1.5], "default": 1],
            ["name": "value", "type": "any", "values": ["a", 1, true, NSNull()], "default": "a"],
        ]).arguments == [
            .init(name: "projectPath", type: .string, required: true, description: "Folder"),
            .init(name: "size", type: .number, values: [.integer(1), .number(1.5)], default: .integer(1)),
            .init(
                name: "value", type: .any, values: [.string("a"), .integer(1), .boolean(true), .null],
                default: .string("a"),
            ),
        ])
        let wrong: [[String: Any]] = [
            ["name": "", "type": "string"], ["name": "a b", "type": "string"], ["name": "a", "type": "text"],
            ["name": "a", "type": "string", "values": [String]()], ["name": "a", "type": "string", "values": ["b", 1]],
            ["name": "a", "type": "integer", "default": 1.5], ["name": "a", "type": "integer", "default": true],
        ]
        for argument in wrong {
            #expect(throws: FooError.self, "\(argument)") { try interface([argument]) }
        }
    }

    @Test func `checks what A caller sends`() throws {
        let interface = try interface([
            ["name": "path", "type": "string", "required": true], ["name": "by", "type": "integer", "default": 1],
            ["name": "side", "type": "string", "values": ["a", "b"]], ["name": "any", "type": "any"],
        ])
        #expect(try interface.complete(.object(["path": .string("/"), "side": .null, "any": .null])) == .object([
            "path": .string("/"), "by": .integer(1), "any": .null,
        ]))
        let wrong: [JSONValue] = [
            .null, .array([]), .object([:]), .object(["path": .null]), .object(["path": .integer(1)]),
            .object(["path": .string(""), "by": .string("1")]), .object(["path": .string(""), "side": .string("c")]),
            .object(["path": .string(""), "other": .integer(1)]),
        ]
        for arguments in wrong {
            #expect(throws: FooError.self, "\(arguments)") { try interface.complete(arguments) }
        }
    }

    @Test func `keeps what the program registers again`() throws {
        var register = PluginRegister<PluginCommand>()
        func command(_ id: String, _ title: String = "A") throws -> PluginCommand {
            try read(["id": id, "title": title])
        }
        for id in ["a", "b", "c"] {
            try register.add(command(id))
        }
        register.finish()
        register.begin()
        // Nothing goes before the program is ready.
        #expect(register.items.map(\.id) == ["a", "b", "c"])
        try register.add(command("c"))
        try register.add(command("a", "New"))
        register.finish()
        #expect(register.items.map(\.id) == ["a", "c"] && register["a"]?.title == "New")
        register.remove("a")
        #expect(register.items.map(\.id) == ["c"])
        for number in 1 ..< PluginRegister<PluginCommand>.limit {
            try register.add(command("n\(number)"))
        }
        #expect(throws: FooError.self) { try register.add(command("more")) }
    }
}

struct PluginEndpointTests {
    @Test func `recognizes its own address`() throws {
        let endpoint = PluginEndpoint(port: 20001, secret: "")
        #expect(try endpoint.contains(#require(endpoint.url("/a?b=c"))))
        for other in ["http://localhost:20002/", "https://localhost:20001/", "http://localhost:20001@example.com/"] {
            #expect(try !endpoint.contains(#require(URL(string: other))))
        }
    }
}

struct SidecarProcessTests {
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    private func shell(_ script: String, grace: Duration = .seconds(5)) throws -> SidecarProcess {
        try SidecarProcess(.init(
            executable: "/bin/sh", arguments: ["-c", script], environment: ["GREETING": "hello"],
            folder: folder.url, output: folder.url.appending(path: "log"),
        ), grace: grace)
    }

    /// The numbers that a script has written.
    private func numbers(_ count: Int) async throws -> [Int32] {
        try await wait { folder.text("log").split(separator: "\n").count >= count }
        return folder.text("log").split(separator: "\n").compactMap { Int32($0) }
    }

    @Test func `runs in its folder with only its own environment`() async throws {
        #expect(try await shell("echo $GREETING; pwd; echo ${HOME:-none}; echo oops >&2").waitForExit() == .status(0))
        let lines = folder.text("log").split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines.first == "hello")
        #expect(lines[1].hasSuffix(folder.url.lastPathComponent))
        #expect(lines[2...] == ["none", "oops"])
    }

    @Test func `tells how it ended`() async throws {
        #expect(try await shell("exit 3").waitForExit() == .status(3))
        #expect(try await shell("kill -9 $$").waitForExit() == .signal(9))
        let command = SidecarProcess.Command(
            executable: "/no/such/program", folder: folder.url, output: folder.url.appending(path: "log"),
        )
        #expect(throws: SidecarProcess.Failure.system(ENOENT)) { try SidecarProcess(command) }
    }

    /// Otherwise a plugin could record the screen with the permission of Foo.
    @Test func `is responsible for itself`() async throws {
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        let symbol = try #require(dlsym(
            UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid",
        ))
        let responsible = unsafeBitCast(symbol, to: Responsible.self)
        let process = try shell("sleep 20 & echo $!; echo $$; wait")
        let pids = try await numbers(2)
        #expect(responsible(pids[1]) == pids[1])
        // The same is true for what it starts.
        #expect(responsible(pids[0]) == pids[1])
        await process.stop()
    }

    @Test func `talks over descriptors of its own`() async throws {
        let process = try SidecarProcess(.init(
            executable: "/bin/sh", arguments: [
                "-c",
                "echo log; read line <&3; echo \"got $line\" >&4; cat <&3 >/dev/null",
            ],
            folder: folder.url, output: folder.url.appending(path: "log"), hasChannel: true,
        ))
        let channel = try #require(process.channel)
        try channel.input.write(contentsOf: Data("hello\n".utf8))
        #expect(channel.output.availableData == Data("got hello\n".utf8))
        // The program notices when Foo is gone.
        try channel.input.close()
        #expect(await process.waitForExit() == .status(0))
        #expect(folder.text("log") == "log\n")
    }

    @Test func `writing to A program that has ended only fails`() async throws {
        let process = try SidecarProcess(.init(
            executable: "/usr/bin/true", folder: folder.url, output: folder.url.appending(path: "log"),
            hasChannel: true,
        ))
        _ = await process.waitForExit()
        #expect(throws: (any Error).self) { try process.channel?.input.write(contentsOf: Data("a".utf8)) }
    }

    @Test func `ends together with what it has started`() async throws {
        let process = try shell("sleep 60 & echo $!; echo $$; wait")
        let pids = try await numbers(2)
        #expect(pids.allSatisfy(isAlive))
        await process.stop()
        #expect(!pids.contains(where: isAlive))
    }

    @Test func `leaves nothing behind after A crash`() async throws {
        let process = try shell("sleep 60 & echo $!; exit 1")
        #expect(await process.waitForExit() == .status(1))
        #expect(try await !numbers(1).contains(where: isAlive))
    }

    @Test func `kills what does not want to stop`() async throws {
        let process = try shell("trap '' TERM; echo $$; while :; do sleep 0.1; done", grace: .milliseconds(300))
        _ = try await numbers(1)
        let start = ContinuousClock.now
        await process.stop()
        #expect(await process.waitForExit() == .signal(SIGKILL))
        #expect(start.duration(to: .now) < .seconds(5))
    }

    @Test func `ends A leftover, but not another process with its number`() async throws {
        let process = try shell("sleep 60 & echo $!; echo $$; wait")
        let pids = try await numbers(2)
        let identity = try #require(process.identity)
        #expect(identity.pid == pids[1])
        let json = try JSONEncoder().encode(["pid": UInt64(identity.pid), "start": identity.start - 1])
        try await SidecarProcess.endLeftover(JSONDecoder().decode(ProcessIdentity.self, from: json))
        #expect(pids.allSatisfy(isAlive))
        await SidecarProcess.endLeftover(identity)
        _ = await process.waitForExit()
        #expect(!pids.contains(where: isAlive))
    }
}

struct PluginEnvironmentTests {
    @Test func `finds programs like A shell`() throws {
        let folder = try TemporaryFolder()
        let program = folder.url.appending(path: "run")
        try Data("#!/bin/sh\n".utf8).write(to: program)
        func find(_ name: String) -> String? {
            PluginEnvironment.executable(name, in: folder.url, path: "/no/such/folder:/bin")
        }
        #expect(find("./run") == nil)
        chmod(program.path(percentEncoded: false), 0o755)
        #expect(find("./run")?.hasSuffix("/run") == true)
        // Not without a slash, as in every shell.
        #expect(find("run") == nil)
        #expect(find("sh") == "/bin/sh")
        #expect(find("/bin/sh") == "/bin/sh")
        #expect(find("/bin") == nil)
    }

    @Test func `reads the path from the shell`() async throws {
        let folder = try TemporaryFolder()
        let shell = folder.url.appending(path: "shell")
        func path(_ script: String, timeout: Duration = .seconds(20)) async throws -> String {
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: shell)
            chmod(shell.path(percentEncoded: false), 0o755)
            return await PluginEnvironment.shellPath(
                shell: shell.path(percentEncoded: false), timeout: timeout,
            )
        }
        #expect(try await path("echo Welcome; echo /a:/b") == "/a:/b")
        #expect(try await path("echo /a; exit 1") == PluginEnvironment.defaultPath)
        #expect(try await path("sleep 20", timeout: .milliseconds(500)) == PluginEnvironment.defaultPath)
    }

    @Test func `keeps A port only while it is free`() async throws {
        let port = try #require(await LocalPort.choose(preferred: nil, avoiding: []))
        #expect(LocalPort.range.contains(port))
        #expect(await LocalPort.choose(preferred: port, avoiding: []) == port)
        let server = try await HTTPStub(port: port) { _ in "" }
        #expect(await LocalPort.isListening(port))
        #expect(await LocalPort.choose(preferred: port, avoiding: []) != port)
        server.stop()
    }
}

struct PluginStoreTests {
    private let bench: PluginBench

    init() throws {
        bench = try PluginBench()
    }

    @Test func `starts nothing without A yes`() throws {
        try bench.write("a")
        let store = bench.store()
        #expect(store.installed.map(\.id) == ["a"])
        #expect(store.enabled.isEmpty && store.services.isEmpty)
    }

    @Test func `runs until it is turned off, and again after A restart`() async throws {
        try bench.write("a")
        let first = bench.store()
        var changes = 0
        first.didChange = { changes += 1 }
        let service = try first.enable("a")
        #expect(changes == 1)
        #expect(first.enabled.map(\.id) == ["a"])
        try await wait { service.isReady }
        await first.stop()
        #expect(service.state == .stopped)
        #expect(bench.starts("a").allSatisfy { !isAlive($0) })

        // The next time Foo opens.
        let second = bench.store()
        let again = try #require(second.services["a"])
        try await wait { again.isReady }
        try second.disable("a")
        #expect(second.enabled.isEmpty)
        try await wait { again.state == .stopped }
        #expect(bench.store().services.isEmpty)
    }

    @Test func `starts again after A crash, then gives up`() async throws {
        try bench.write("a", command: ["sh", "-c", "echo start $$; exit 7"])
        let store = bench.store()
        let service = try store.enable("a")
        try await wait { if case .failed = service.state { true } else { false } }
        #expect(bench.starts("a").count == 3)
        guard case let .failed(message) = service.state else { return }
        #expect(message.contains("7"))
        await #expect(throws: FooError.self) { try await service.ready() }

        // Something else than what the user has agreed to.
        try bench.write("a")
        store.reload()
        #expect(store.services.isEmpty && store.changed == ["a"])
        let repaired = try store.enable("a")
        #expect(store.changed.isEmpty)
        try await wait { repaired.isReady }
        await store.stop()
    }

    @Test func `keeps what is there while it starts again`() async throws {
        try bench.write("a", offers: [
            ("command.add", ["id": "one", "title": "One"]), ("command.add", ["id": "two", "title": "Two"]),
        ])
        let store = bench.store()
        var counts: [Int] = []
        store.didHappen = { counts.append($0.service.offers.commands.items.count); _ = $1 }
        let service = try store.enable("a")
        try await wait { service.isReady }
        counts = []
        try bench.support.write([["command.add", ["id": "two", "title": "Two"]]], to: "Plugins/a/offers.json")
        try kill(#require(bench.starts("a").first), SIGKILL)
        try await wait { bench.starts("a").count == 2 && service.isReady }
        #expect(service.offers.commands.items.map(\.id) == ["two"])
        #expect(counts.dropLast().allSatisfy { $0 == 2 } && counts.last == 1)
        await store.stop()
    }

    @Test func `explains why it cannot start`() async throws {
        try bench.write("missing", command: ["no-such-program"])
        try bench.write("deaf", command: ["sleep", "60"])
        try bench.write("refuses", command: ["perl", "-e", #"""
        open(my $out, ">&=", 4); $| = 1; print $out qq({"id":1,"method":"fail","params":{"message":"no such file"}}\n);
        close $out; exit 1;
        """#])
        var timing = bench.timing
        timing.ready = .milliseconds(200)
        for (id, reason) in [("missing", "no-such-program"), ("deaf", "foo.ready()")] {
            let store = bench.store(timing)
            let service = try store.enable(id)
            try await wait { if case .failed = service.state { true } else { false } }
            if case let .failed(message) = service.state { #expect(message.contains(reason)) }
            await store.stop()
        }
        // The program knows better, and another attempt would not help.
        let store = bench.store()
        let service = try store.enable("refuses")
        try await wait { service.state == .failed("no such file") }
        await store.stop()
    }

    @Test func `ends what A crashed Foo has left behind`() async throws {
        try bench.write("a", command: ["sh", "-c", "echo start $$; exec sleep 60"])
        // It still exists, so it must not start its program again.
        var timing = bench.timing
        timing.retries = []
        let crashed = bench.store(timing)
        try crashed.enable("a")
        try await wait { bench.starts("a").count == 1 }
        // The first store has written down its process.
        let next = bench.store()
        try await wait { bench.starts("a").count == 2 }
        #expect(!isAlive(bench.starts("a")[0]))
        await crashed.stop()
        await next.stop()
    }

    @Test func `opens A port for A server`() async throws {
        try bench.write("a")
        let store = bench.store()
        let service = try store.enable("a")
        guard case let .object(first) = try await service.tell("port"), case let .integer(port)? = first["port"],
              case let .string(secret)? = first["secret"] else { return #expect(Bool(false)) }
        #expect(secret.count > 30 && LocalPort.range.contains(UInt16(port)))
        #expect(try await service.tell("port") == .object(first))
        #expect(service.endpoint == nil)
        let server = try await HTTPStub(port: UInt16(port)) { _ in "" }
        try await wait { service.endpoint == PluginEndpoint(port: UInt16(port), secret: secret) }
        server.stop()

        // The page keeps its data only at the same address, but the secret is new.
        await service.restart()
        #expect(service.endpoint == nil)
        guard case let .object(second) = try await service.tell("port") else { return #expect(Bool(false)) }
        #expect(second["port"] == first["port"] && second["secret"] != first["secret"])
        await store.stop()
    }

    @Test func `asks again when the program or the permissions change`() async throws {
        try bench.write("a")
        let store = bench.store()
        try store.enable("a")
        for permissions in [["app"], []] {
            try bench.write("a", permissions: permissions)
            store.reload()
            #expect(store.services.isEmpty == !permissions.isEmpty)
            #expect(store.changed == (permissions.isEmpty ? [] : ["a"]))
        }
        try bench.write("a", command: ["sleep", "60"])
        store.reload()
        #expect(store.services.isEmpty && store.changed == ["a"])
        await store.stop()
    }

    /// Any program can write there.
    @Test func `the file does not turn A plugin on`() async throws {
        try bench.write("a")
        let first = bench.store()
        let service = try first.enable("a")
        try await wait { service.isReady }
        await first.stop()
        #expect(!bench.support.text("plugins.json").contains("perl"))
        let second = bench.store()
        #expect(second.services.count == 1)
        await second.stop()

        let approvals = bench.approvals
        let approval = try #require(approvals.data)
        approvals.data = nil
        try bench.support.write(
            #"{"a":{"approval":\#(String(decoding: approval, as: UTF8.self))}}"#,
            to: "plugins.json",
        )
        #expect(bench.store().services.isEmpty)
        // Nothing runs either while the approvals cannot be read, and they are not lost.
        (approvals.data, approvals.failure) = (approval, .failed("locked"))
        let locked = bench.store()
        #expect(locked.services.isEmpty && approvals.data == approval)
        approvals.failure = nil
        locked.reload()
        #expect(locked.services.count == 1)
        await locked.stop()
    }

    @Test func `follows changes in the folder`() async throws {
        try bench.write("a")
        try bench.write("b")
        let store = bench.store()
        let old = try store.enable("a")
        try await wait { old.isReady }
        // What only Foo shows is no reason to start again.
        let file = bench.support.text("Plugins/a/plugin.json")
        try bench.support.write(
            file.replacing("{", with: #"{"symbol":"number","#, maxReplacements: 1),
            to: "Plugins/a/plugin.json",
        )
        store.reload()
        #expect(store.services["a"] === old && store.active["a"]?.manifest.symbol == "number")

        try bench.write("a", name: "Renamed")
        store.reload()
        let new = try #require(store.services["a"])
        #expect(new !== old && store.enabled.first?.manifest.name == "Renamed")
        try await wait { new.isReady && old.state == .stopped }

        // Nobody can tell which of the two was meant.
        try bench.write("b", id: "a")
        store.reload()
        #expect(store.services.isEmpty && store.installed.allSatisfy { $0.problem != nil })
        try bench.write("b")
        store.reload()
        #expect(store.enabled.map(\.id) == ["a"])

        // A new plugin in its place has to be turned on again.
        try FileManager.default.removeItem(at: bench.support.url.appending(path: "Plugins/a"))
        store.reload()
        try bench.write("a")
        store.reload()
        #expect(store.installed.count == 2 && store.services.isEmpty)
        await store.stop()
    }

    @Test func `asks again for another folder with the same id`() async throws {
        let project = try TemporaryFolder()
        try bench.write("a")
        let link = bench.support.url.appending(path: "Plugins/a")
        for name in ["old", "new"] {
            try FileManager.default.copyItem(at: link, to: project.url.appending(path: name))
        }
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: project.url.appending(path: "old"))
        let first = bench.store()
        try first.enable("a")
        await first.stop()

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: project.url.appending(path: "new"))
        let second = bench.store()
        #expect(second.services.isEmpty && second.changed == ["a"])
        try second.enable("a")
        await second.stop()
        let third = bench.store()
        #expect(third.services["a"] != nil && third.changed.isEmpty)
        await third.stop()
    }

    @Test func `installs A link and never replaces anything`() throws {
        let project = try TemporaryFolder(), plugins = bench.support.url.appending(path: "Plugins")
        try bench.write("a")
        for name in ["a", "other"] {
            try FileManager.default.copyItem(at: plugins.appending(path: "a"), to: project.url.appending(path: name))
        }
        try FileManager.default.removeItem(at: plugins.appending(path: "a"))
        let store = bench.store()
        for _ in 1 ... 2 {
            #expect(try store.install(project.url.appending(path: "a")).manifest?.id == "a")
            #expect(store.installed.map(\.id) == ["a"] && store.services.isEmpty)
        }
        // The same id in another place, a folder without a manifest, and a name that is taken.
        #expect(throws: FooError.self) { try store.install(project.url.appending(path: "other")) }
        #expect(throws: FooError.self) { try store.install(project.url) }
        try FileManager.default.removeItem(at: plugins.appending(path: "a"))
        try Data("mine".utf8).write(to: plugins.appending(path: "a"))
        #expect(throws: FooError.self) { try store.install(project.url.appending(path: "a")) }
        #expect(bench.support.text("Plugins/a") == "mine")
    }

    @Test func `follows A link and ignores files`() throws {
        let project = try TemporaryFolder()
        try bench.write("a")
        let plugins = bench.support.url.appending(path: "Plugins")
        try FileManager.default.moveItem(at: plugins.appending(path: "a"), to: project.url.appending(path: "a"))
        try FileManager.default.createSymbolicLink(
            at: plugins.appending(path: "link"), withDestinationURL: project.url.appending(path: "a"),
        )
        try Data().write(to: plugins.appending(path: "notes.txt"))
        try FileManager.default.createDirectory(at: plugins.appending(path: "z"), withIntermediateDirectories: true)
        let installed = bench.store().installed
        #expect(installed.map(\.id) == ["link", "z"])
        #expect(installed.map { $0.manifest?.id } == ["a", nil])
        #expect(installed[1].problem != nil)
    }
}

/// Answers every request with the result of a closure, or never when it is nil.
final nonisolated class HTTPStub: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "http-stub")

    init(port: UInt16, answer: @escaping @Sendable (String) -> String?) async throws {
        listener = try NWListener(using: .tcp, on: #require(NWEndpoint.Port(rawValue: port)))
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            Self.read(connection, Data(), answer)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] state in
                guard state == .ready else { return }
                listener.stateUpdateHandler = nil
                continuation.resume()
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private static func read(
        _ connection: NWConnection, _ received: Data, _ answer: @escaping @Sendable (String) -> String?,
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            guard let data, error == nil else { return }
            let request = String(decoding: received + data, as: UTF8.self)
            guard request.contains("\r\n\r\n"), request.hasSuffix("}") else {
                if !isComplete { read(connection, received + data, answer) }
                return
            }
            guard let text = answer(request) else { return }
            connection.send(content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
