import AppKit
import Darwin
@testable import FooCore
import FooProtocol
import Foundation
import Network
@testable import Plugins
import Testing
import WebKit

/// A folder that is deleted at the end of a test.
private final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "foo-plugins-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func text(_ name: String) -> String {
        (try? String(contentsOf: url.appending(path: name), encoding: .utf8)) ?? ""
    }
}

private extension PluginStore {
    var services: [String: PluginService] {
        active.compactMapValues(\.service)
    }
}

/// Waits up to ten seconds.
private func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
}

private func isAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0
}

struct PluginManifestTests {
    private func manifest(_ changes: [String: Any] = [:]) throws -> PluginManifest {
        let file: [String: Any] = ["id": "a", "name": "A", "service": ["command": ["./run"]]]
        return try PluginManifest(data: JSONSerialization.data(withJSONObject: file.merging(changes) { $1 }))
    }

    private func service(_ changes: [String: Any]) throws -> PluginManifest.Service {
        let service = ["command": ["./run"]].merging(changes) { $1 }
        return try #require(try manifest(["service": service]).service)
    }

    private func view(_ changes: [String: Any] = [:]) throws -> PluginManifest.View {
        let view = ["id": "main", "path": "/"].merging(changes) { $1 }
        return try #require(try manifest(["views": [view]]).views.first)
    }

    @Test func `fills in what is left out`() throws {
        let small = try manifest()
        #expect(small.views.isEmpty && small.service?.interfaces.isEmpty == true && small.version == nil)
        #expect(small.symbol == "puzzlepiece.extension")
        #expect(try manifest(["symbol": "number"]).symbol == "number")
        #expect(try manifest(["symbol": "no such symbol"]).symbol == "puzzlepiece.extension")
        let view = try view()
        #expect(view.title == "A" && view.symbol == "puzzlepiece.extension" && view.content == .path("/"))
        #expect(view.size == CGSize(width: 900, height: 640))
        #expect(try self.view(["width": 1, "height": 1e9]).size == CGSize(width: 240, height: 4000))
        #expect(try self.view(["title": "B", "symbol": "number"]).symbol == "number")
        #expect(view.menubar == nil)
        let icon = try self.view(["menubar": "panel"])
        #expect(icon.menubar == .panel && icon.size == CGSize(width: 360, height: 480))
        #expect(try self.view(["menubar": "window"]).menubar == .window)
        #expect(throws: FooError.self) { try self.view(["menubar": "dock"]) }
    }

    /// The members of the older format are only unknown ones.
    @Test(arguments: ["command", "page", "interfaces", "colour"]) func `names what it does not know`(name: String) {
        #expect { try manifest([name: ["a"]]) } throws: { error in
            error.localizedDescription.contains("“\(name)”") && error.localizedDescription.contains("views")
        }
        #expect(throws: Never.self) { try manifest(["$schema": "https://example.com/plugin.json"]) }
    }

    @Test func `has to offer something`() {
        #expect(throws: FooError.self) { try PluginManifest(data: Data(#"{"id":"a","name":"A"}"#.utf8)) }
        // Nobody would answer this address.
        let file = #"{"id":"a","name":"A","views":[{"id":"main","path":"/"}]}"#
        #expect(throws: FooError.self) { try PluginManifest(data: Data(file.utf8)) }
    }

    @Test(arguments: ["", "A", "a b", "../a", "a/b", "-a", "a..b", "a.", "ä", String(repeating: "a", count: 65)])
    func `rejects an identifier`(id: String) {
        #expect(throws: FooError.self) { try manifest(["id": id]) }
    }

    @Test(arguments: ["a", "dev.semicoder.counter", "a-1"]) func `accepts an identifier`(id: String) throws {
        #expect(try manifest(["id": id]).id == id)
    }

    /// The path is appended to the address, so it could name another host.
    @Test(arguments: ["", "a", "@example.com/", "//example.com", "/\\example.com", "http://example.com"])
    func `rejects A path`(path: String) {
        #expect(throws: FooError.self) { try view(["path": path]) }
        #expect(throws: FooError.self) { try service(["interfaces": [["name": "a", "path": path]]]) }
    }

    @Test func `rejects other mistakes`() {
        #expect(throws: FooError.self) { try manifest(["name": " "]) }
        #expect(throws: FooError.self) { try service(["command": [String]()]) }
        #expect(throws: FooError.self) { try service(["command": "node server.js"]) }
        #expect(throws: FooError.self) { try service(["command": ["a\0b"]]) }
        #expect(throws: FooError.self) { try service(["interfaces": [["name": "a b", "path": "/"]]]) }
        #expect(throws: FooError.self) { try view(["id": "a/b"]) }
        #expect(throws: FooError.self) { try view(["title": " "]) }
        let twice = ["name": "a", "path": "/"]
        #expect(throws: FooError.self) { try service(["interfaces": [twice, twice]]) }
        let views = [["id": "a", "path": "/"], ["id": "a", "path": "/b"]]
        #expect(throws: FooError.self) { try manifest(["views": views]) }
        #expect(throws: FooError.self) { try PluginManifest(data: Data("{".utf8)) }
    }

    @Test func `reads the file of A view`() throws {
        func content(_ view: [String: Any]) throws -> PluginManifest.View.Content? {
            let view = ["id": "main"].merging(view) { $1 }
            let file: [String: Any] = ["id": "a", "name": "A", "views": [view]]
            return try PluginManifest(data: JSONSerialization.data(withJSONObject: file)).views.first?.content
        }
        #expect(try content(["file": "ui/index.html"]) == .file("ui/index.html"))
        for name in ["", "/etc/hosts", "../a.html", "ui/../../a.html", "./a.html", "ui/", "a\0.html"] {
            #expect(throws: FooError.self, "\(name)") { try content(["file": name]) }
        }
        #expect(throws: FooError.self) { try content([:]) }
        #expect(throws: FooError.self) { try view(["file": "a.html"]) }
    }

    @Test func `reads the commands`() throws {
        func command(_ changes: [String: Any], services: Bool = true) throws -> PluginManifest.Command {
            let command = ["id": "go", "title": "Go"].merging(changes) { $1 }
            var file: [String: Any] = ["id": "a", "name": "A", "commands": [command]]
            if services {
                file["service"] = ["command": ["./run"], "interfaces": [["name": "add", "path": "/add"]]]
            }
            return try #require(try PluginManifest(data: JSONSerialization.data(withJSONObject: file)).commands.first)
        }
        let script = try command(["run": "echo a", "output": "copy"], services: false)
        #expect(script.action == .run("echo a") && script.output == .copy)
        let interface = try command(["interface": "add"])
        #expect(interface.output == .none)
        if case let .interface(found) = interface.action { #expect(found.path == "/add") }
        let wrong: [[String: Any]] = [
            [:], ["run": "a", "interface": "add"], ["interface": "remove"], ["run": " "], ["run": "a\0b"],
            ["run": String(repeating: "a", count: 501)], ["run": "a", "output": "print"], ["run": "a", "title": ""],
        ]
        for changes in wrong {
            #expect(throws: FooError.self, "\(changes)") { try command(changes) }
        }
        #expect(throws: FooError.self) { try command(["interface": "add"], services: false) }
    }

    /// The question before a plugin is turned on shows the same.
    @Test func `names everything that Foo would run`() throws {
        let commands = [["id": "b", "title": "B", "run": "two"], ["id": "a", "title": "A", "run": "one"]]
        #expect(try manifest(["commands": commands]).programs == [
            ["./run"], ["/bin/sh", "-c", "one"], ["/bin/sh", "-c", "two"],
        ])
    }

    @Test func `reads the arguments of an interface`() throws {
        func arguments(_ arguments: Any?) throws -> [PluginInfo.Argument]? {
            var interface: [String: Any] = ["name": "a", "path": "/"]
            interface["arguments"] = arguments
            return try #require(try service(["interfaces": [interface]]).interfaces.first).arguments
        }
        // Saying nothing is not the same as taking nothing.
        #expect(try arguments(nil) == nil)
        #expect(try arguments([Any]()) == [])
        #expect(try arguments([
            ["name": "projectPath", "type": "string", "required": true, "description": "Folder"],
            ["name": "size", "type": "number", "values": [1, 1.5], "default": 1],
            ["name": "force", "type": "boolean", "default": false],
            ["name": "value", "type": "any", "values": ["a", 1, true, NSNull()], "default": "a"],
        ]) == [
            .init(name: "projectPath", type: .string, required: true, description: "Folder"),
            .init(name: "size", type: .number, values: [.integer(1), .number(1.5)], default: .integer(1)),
            .init(name: "force", type: .boolean, default: .boolean(false)),
            .init(
                name: "value", type: .any, values: [.string("a"), .integer(1), .boolean(true), .null],
                default: .string("a"),
            ),
        ])

        let wrong: [[String: Any]] = [
            ["name": "a"], ["type": "string"], ["name": "", "type": "string"], ["name": "a b", "type": "string"],
            ["name": "a", "type": "text"], ["name": "a", "type": "string", "required": "yes"],
            ["name": "a", "type": "string", "values": [String]()], ["name": "a", "type": "string", "values": ["b", 1]],
            ["name": "a", "type": "integer", "default": 1.5], ["name": "a", "type": "integer", "default": true],
        ]
        for argument in wrong {
            #expect(throws: FooError.self, "\(argument)") { try arguments([argument]) }
        }
        let twice = ["name": "a", "type": "string"]
        #expect(throws: FooError.self) { try arguments([twice, twice]) }
        #expect(throws: FooError.self) { try arguments(["a": "string"]) }
    }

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
    private let support: TemporaryFolder
    private let timing = PluginService.Timing(
        ready: .seconds(10), poll: .milliseconds(10), grace: .seconds(2),
        retries: [.milliseconds(10), .milliseconds(10)], stable: .seconds(60),
    )
    /// Listens without answering, which is enough for a service that runs.
    private let listen = "echo start $PORT $$; exec /usr/bin/nc -lk 127.0.0.1 $PORT"

    init() throws {
        support = try TemporaryFolder()
    }

    private let approvals = MemoryStorage()
    private let router = RemoteRouter(access: AccessControl(storage: MemoryStorage()), audit: .init(
        folder: FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)"),
    ))
    private var api: PluginAPI {
        PluginAPI(router: router)
    }

    private func store(_ timing: PluginService.Timing? = nil) -> PluginStore {
        PluginStore(support: support.url, timing: timing ?? self.timing, approvals: approvals, api: api) {
            "/usr/bin:/bin"
        }
    }

    private func write(
        _ folder: String,
        id: String? = nil,
        name: String = "Test",
        views: [[String: String]] = [],
        _ script: String,
    ) throws {
        let url = support.url.appending(path: "Plugins/\(folder)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file: [String: Any] = [
            "id": id ?? folder, "name": name, "service": ["command": ["sh", "-c", script]], "views": views,
        ]
        try JSONSerialization.data(withJSONObject: file).write(to: url.appending(path: "plugin.json"))
    }

    private func enable(_ id: String, in store: PluginStore) throws -> PluginService {
        try store.setEnabled(true, #require(store.installed.first { $0.manifest?.id == id }))
        return try #require(store.services[id])
    }

    private func isRunning(_ service: PluginService) -> Bool {
        if case .running = service.state { true } else { false }
    }

    /// The words of each line that begins with "start": the port and the process.
    private func starts(_ id: String) -> [[String]] {
        support.text("PluginLogs/\(id).log").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    }

    @Test func `starts nothing without A yes`() throws {
        try write("a", listen)
        let store = store()
        #expect(store.installed.map(\.id) == ["a"])
        #expect(store.enabled.isEmpty && store.services.isEmpty)
    }

    @Test func `runs until it is turned off, and again after A restart`() async throws {
        try write("a", listen)
        let first = store()
        var changes = 0
        first.didChange = { changes += 1 }
        let service = try enable("a", in: first)
        #expect(changes == 1)
        #expect(first.enabled.map(\.id) == ["a"])
        try await wait { isRunning(service) }
        let endpoint = try await service.endpoint(until: nil)
        #expect(endpoint.secret.count > 30)
        await first.stop()
        #expect(service.state == .stopped)
        #expect(await !LocalPort.isListening(endpoint.port))

        // The next time Foo opens.
        let second = store()
        let again = try #require(second.services["a"])
        try await wait { isRunning(again) }
        let next = try await again.endpoint(until: nil)
        #expect(next.port == endpoint.port)
        #expect(next.secret != endpoint.secret)
        try second.setEnabled(false, #require(second.installed.first))
        #expect(second.enabled.isEmpty)
        try await wait { again.state == .stopped }
        #expect(store().services.isEmpty)
    }

    @Test func `starts again after A crash, then gives up`() async throws {
        // Ends as soon as Foo has seen that it listens.
        try write("a", "echo start $PORT $$; exit 7")
        let store = store()
        let service = try enable("a", in: store)
        try await wait { if case .failed = service.state { true } else { false } }
        #expect(starts("a").count == 3)
        #expect(Set(starts("a").map { $0[1] }).count == 1)
        guard case let .failed(message) = service.state else { return }
        #expect(message.contains("7"))
        await #expect(throws: FooError.self) { try await service.endpoint(until: nil) }

        // Something else than what the user has agreed to.
        try write("a", listen)
        store.reload()
        #expect(store.services.isEmpty && store.changed == ["a"])
        let repaired = try enable("a", in: store)
        #expect(store.changed.isEmpty)
        try await wait { isRunning(repaired) }
        await store.stop()
    }

    @Test func `comes back after it was killed`() async throws {
        try write("a", listen)
        let store = store()
        let service = try enable("a", in: store)
        try await wait { isRunning(service) }
        let pid = try #require(Int32(starts("a")[0][2]))
        kill(pid, SIGKILL)
        try await wait { starts("a").count == 2 && isRunning(service) }
        #expect(starts("a")[0][1] == starts("a")[1][1])
        await store.stop()
    }

    @Test func `explains why it cannot start`() async throws {
        try write("missing", listen)
        let file = ["id": "missing", "name": "A", "service": ["command": ["no-such-program"]]] as [String: Any]
        try JSONSerialization.data(withJSONObject: file)
            .write(to: support.url.appending(path: "Plugins/missing/plugin.json"))
        try write("deaf", "sleep 60")
        var timing = timing
        timing.ready = .milliseconds(200)
        let store = store(timing)
        for (id, reason) in [("missing", "no-such-program"), ("deaf", "PORT")] {
            let service = try enable(id, in: store)
            try await wait { if case .failed = service.state { true } else { false } }
            if case let .failed(message) = service.state { #expect(message.contains(reason)) }
        }
        await store.stop()
    }

    @Test func `ends what A crashed Foo has left behind`() async throws {
        try write("a", listen)
        // It still exists, so it must not start its program again.
        var timing = timing
        timing.retries = []
        let crashed = store(timing)
        let service = try enable("a", in: crashed)
        try await wait { isRunning(service) }
        let pid = try #require(Int32(starts("a")[0][2]))
        // The first store has written down its process.
        let next = store(PluginService.Timing(poll: .milliseconds(10)))
        let again = try #require(next.services["a"])
        try await wait { isRunning(again) }
        #expect(!isAlive(pid) && starts("a").count == 2)
        #expect(starts("a")[0][1] == starts("a")[1][1])
        await crashed.stop()
        await next.stop()
    }

    @Test func `gives access only to what the user has agreed to`() async throws {
        let folder = support.url.appending(path: "Plugins/a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ permissions: [String]?) throws {
            var file: [String: Any] = [
                "id": "a", "name": "A",
                "service": ["command": ["sh", "-c", "echo ${FOO_URL-none} ${FOO_TOKEN-none}; \(listen)"]],
            ]
            file["permissions"] = permissions
            try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "plugin.json"))
        }
        func variables() -> [String] {
            let lines = support.text("PluginLogs/a.log").split(separator: "\n").filter { !$0.hasPrefix("start") }
            return lines.last?.split(separator: " ").map(String.init) ?? []
        }
        func status(_ path: String) async throws -> Int? {
            let variables = variables()
            var request = try URLRequest(url: #require(URL(string: variables[0] + path)))
            request.httpMethod = "POST"
            request.setValue("Bearer \(variables[1])", forHTTPHeaderField: "Authorization")
            return try await (URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode
        }
        router.handle(ShowPanelCommand.self) { _ in Acknowledgement() }
        router.handle(HistoryCommand<ScreenshotAPI>.self) { _ in [] }

        let store = store()
        try write(nil)
        store.reload()
        let first = try enable("a", in: store)
        try await wait { isRunning(first) }
        #expect(variables() == ["none", "none"])

        // The user has not agreed to this.
        try write(["app"])
        store.reload()
        #expect(store.services.isEmpty && store.changed == ["a"])
        let service = try enable("a", in: store)
        try await wait { isRunning(service) }
        #expect(try await status("/app/panel") == 200)
        #expect(try await status("/tool/screenshot/history") == 403)
        await store.stop()
        await #expect(throws: URLError.self) { try await status("/app/panel") }

        try write(["capture"])
        store.reload()
        #expect(store.installed.first?.problem?.contains("tool.screenshot") == true)
    }

    /// Any program can write there.
    @Test func `the file does not turn A plugin on`() async throws {
        try write("a", listen)
        let first = store()
        let service = try enable("a", in: first)
        try await wait { isRunning(service) }
        await first.stop()
        #expect(!support.text("plugins.json").contains("sh"))
        let second = store()
        #expect(second.services.count == 1)
        await second.stop()

        let approval = try #require(approvals.data)
        approvals.data = nil
        try Data(#"{"a":{"approval":\#(String(decoding: approval, as: UTF8.self))}}"#.utf8)
            .write(to: support.url.appending(path: "plugins.json"))
        #expect(store().services.isEmpty)
        // Nothing runs either while the approvals cannot be read, and they are not lost.
        (approvals.data, approvals.failure) = (approval, .failed("locked"))
        let locked = store()
        #expect(locked.services.isEmpty && approvals.data == approval)
        approvals.failure = nil
        locked.reload()
        #expect(locked.services.count == 1)
        await locked.stop()
    }

    @Test func `follows changes in the folder`() async throws {
        try write("a", listen)
        try write("b", id: "b", listen)
        let store = store()
        let old = try enable("a", in: store)
        try await wait { isRunning(old) }
        store.reload()
        #expect(store.services["a"] === old)

        try write("a", name: "Renamed", listen)
        store.reload()
        let new = try #require(store.services["a"])
        #expect(new !== old && store.enabled.first?.manifest.name == "Renamed")
        try await wait { isRunning(new) && old.state == .stopped }

        // Nobody can tell which of the two was meant.
        try write("b", id: "a", listen)
        store.reload()
        #expect(store.services.isEmpty && store.installed.allSatisfy { $0.problem != nil })
        try write("b", listen)
        store.reload()
        #expect(store.enabled.map(\.id) == ["a"])

        // A new plugin in its place has to be turned on again.
        let folder = support.url.appending(path: "Plugins/a")
        try FileManager.default.removeItem(at: folder)
        store.reload()
        try write("a", listen)
        store.reload()
        #expect(store.installed.count == 2 && store.services.isEmpty)
        await store.stop()
    }

    /// Editing a view must not lose what the service is doing.
    @Test func `A service goes on when only the views change`() async throws {
        try write("a", views: [["id": "main", "path": "/"]], listen)
        let store = store()
        let service = try enable("a", in: store)
        try write("a", views: [["id": "main", "path": "/new"], ["id": "more", "path": "/"]], listen)
        store.reload()
        #expect(store.services["a"] === service && store.changed.isEmpty)
        #expect(store.active["a"]?.manifest.views.map(\.content) == [.path("/new"), .path("/")])

        // Without views, it no longer gets the address of Foo.
        try write("a", listen)
        store.reload()
        #expect(store.services["a"] != nil && store.services["a"] !== service)
        await store.stop()
    }

    @Test func `asks again for another folder with the same id`() async throws {
        let project = try TemporaryFolder()
        try write("a", listen)
        let plugins = support.url.appending(path: "Plugins"), link = plugins.appending(path: "a")
        for name in ["old", "new"] {
            try FileManager.default.copyItem(at: link, to: project.url.appending(path: name))
        }
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: project.url.appending(path: "old"))
        let first = store()
        _ = try enable("a", in: first)
        await first.stop()

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: project.url.appending(path: "new"))
        let second = store()
        #expect(second.services.isEmpty && second.changed == ["a"])
        _ = try enable("a", in: second)
        await second.stop()
        let third = store()
        #expect(third.services["a"] != nil && third.changed.isEmpty)
        await third.stop()
    }

    @Test func `installs A link and never replaces anything`() throws {
        let project = try TemporaryFolder(), plugins = support.url.appending(path: "Plugins")
        try write("a", listen)
        for name in ["a", "other"] {
            try FileManager.default.copyItem(at: plugins.appending(path: "a"), to: project.url.appending(path: name))
        }
        try FileManager.default.removeItem(at: plugins.appending(path: "a"))
        let store = store()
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
        #expect(support.text("Plugins/a") == "mine")
    }

    @Test func `follows A link and ignores files`() throws {
        let project = try TemporaryFolder()
        try write("a", listen)
        let plugins = support.url.appending(path: "Plugins")
        try FileManager.default.moveItem(at: plugins.appending(path: "a"), to: project.url.appending(path: "a"))
        try FileManager.default.createSymbolicLink(
            at: plugins.appending(path: "link"), withDestinationURL: project.url.appending(path: "a"),
        )
        try Data().write(to: plugins.appending(path: "notes.txt"))
        try FileManager.default.createDirectory(at: plugins.appending(path: "z"), withIntermediateDirectories: true)
        let installed = store().installed
        #expect(installed.map(\.id) == ["link", "z"])
        #expect(installed.map { $0.manifest?.id } == ["a", nil])
        #expect(installed[1].problem != nil)
    }
}

struct PluginCommandsTests {
    private let support: TemporaryFolder
    private let store: PluginStore
    private let slot: PluginCommands
    private let router: RemoteRouter
    private let module: PluginsModule

    init() throws {
        support = try TemporaryFolder()
        router = RemoteRouter(
            access: AccessControl(storage: MemoryStorage()), audit: .init(folder: support.url.appending(path: "Audit")),
        )
        store = PluginStore(
            support: support.url, timing: .init(grace: .seconds(1)), approvals: MemoryStorage(),
            api: PluginAPI(router: router),
        ) { "/usr/bin:/bin" }
        slot = PluginCommands(store: store)
        module = PluginsModule(store: store, slots: [slot])
        module.register(with: router, settings: .shared)
    }

    private func write(_ commands: [String: String]) throws {
        let folder = support.url.appending(path: "Plugins/a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let commands = commands.sorted { $0.key < $1.key }.map { ["id": $0.key, "title": $0.key, "run": $0.value] }
        let file: [String: Any] = ["id": "a", "name": "A", "commands": commands]
        try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "plugin.json"))
        store.reload()
    }

    private func enable() throws {
        try store.setEnabled(true, #require(store.installed.first))
    }

    private func run(_ command: String, from caller: RemoteCaller = .commandLine(nil)) async throws -> String {
        try await router.send(PluginRunCommand(plugin: "a", command: command), from: caller).output
    }

    @Test func `runs A script without A service`() async throws {
        try write([
            "hello": "pwd; echo \"$PORT|$FOO_PLUGIN_SECRET|$FOO_URL\"; echo hidden >&2; cat",
            "data": "echo kept > \"$FOO_PLUGIN_DATA/file\"", "fails": "echo why >&2; exit 3",
        ])
        await #expect(throws: RemoteError.self) { try await run("hello") }
        try enable()
        #expect(store.active["a"]?.service == nil)
        #expect(try await router.send(PluginStatusCommand()).map(\.state) == [.on])
        #expect(try await router.send(PluginRestartCommand(plugin: "a")).state == .on)

        let lines = try await run("hello").split(separator: "\n").map(String.init)
        #expect(lines.count == 2 && lines[0].hasSuffix("/Plugins/a") && lines[1] == "||")
        #expect(try await run("data").isEmpty)
        #expect(support.text("PluginData/a/file") == "kept\n")
        await #expect { try await run("fails") } throws: { ($0 as? RemoteError)?.message.contains("3") == true }
        await #expect { try await run("other") } throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        #expect(support.text("PluginLogs/a.log") == "hidden\nwhy\n")
        #expect(module.commands.map(\.id) == [
            "plugin.a/command/data", "plugin.a/command/fails", "plugin.a/command/hello",
        ])
        #expect(module.commands.allSatisfy { !$0.isInMenu })
    }

    @Test func `runs once at A time, and ends when the plugin is turned off`() async throws {
        let script = "sleep 60 & echo $$ $! > \"$FOO_PLUGIN_DATA/pids\"; wait"
        try write(["long": script])
        try enable()
        func pids() -> [Int32] {
            support.text("PluginData/a/pids").split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }
        }
        let task = Task { try await run("long") }
        try await wait { pids().count == 2 }
        await #expect(throws: RemoteError.self) { try await run("long") }
        #expect(pids().allSatisfy(isAlive))
        try store.setEnabled(false, #require(store.installed.first))
        await #expect { try await task.value } throws: { ($0 as? RemoteError)?.code == .cancelled }
        #expect(!pids().contains(where: isAlive))

        try FileManager.default.removeItem(at: support.url.appending(path: "PluginData/a/pids"))
        try enable()
        let second = Task { try await run("long") }
        try await wait { pids().count == 2 }
        await module.stop()
        _ = await second.result
        #expect(!pids().contains(where: isAlive))
    }

    @Test func `asks again when A script changes`() async throws {
        try write(["a": "echo 1"])
        try enable()
        #expect(try await run("a") == "1")
        try write(["a": "echo 2"])
        #expect(store.active.isEmpty && store.changed == ["a"])
    }

    @Test func `A plugin may use itself, but nobody else`() async throws {
        try write(["a": "echo 1"])
        try enable()
        let own = RemoteCaller.plugin(.init(id: "a", name: "A", modules: []))
        let other = RemoteCaller.plugin(.init(id: "b", name: "B", modules: []))
        #expect(try await run("a", from: own) == "1")
        await #expect { try await run("a", from: other) } throws: { ($0 as? RemoteError)?.code == .notAllowed }
        // Installing and restarting are not among the things that belong to itself.
        await #expect { try await router.send(PluginRestartCommand(plugin: "a"), from: own) } throws: {
            ($0 as? RemoteError)?.code == .notAllowed
        }
    }
}

struct PluginSiteTests {
    /// Sends two events and never ends by itself.
    private struct Endless: StreamingCommand, Codable {
        typealias Response = Acknowledgement
        static let module = APIModule.ui
        static let action = "endless"
    }

    private final class Flag {
        var value = false
    }

    private let ended = Flag()
    private let folder: TemporaryFolder
    private let api: PluginAPI
    private let manifest: PluginManifest

    init() throws {
        folder = try TemporaryFolder()
        let files = FileManager.default, ui = folder.url.appending(path: "ui")
        try files.createDirectory(at: ui.appending(path: "assets"), withIntermediateDirectories: true)
        for (name, text) in [
            "secret.txt": "secret", "ui/index.html": "<script type=module src=/assets/main.js></script>",
            "ui/assets/main.js": "document.title = 'ready'", "ui/ä b.css": "a {}",
        ] {
            try Data(text.utf8).write(to: folder.url.appending(path: name))
        }
        try files.createSymbolicLink(
            at: ui.appending(path: "out.txt"), withDestinationURL: folder.url.appending(path: "secret.txt"),
        )
        try files.createSymbolicLink(
            at: ui.appending(path: "in.js"), withDestinationURL: ui.appending(path: "assets/main.js"),
        )
        let router = RemoteRouter(
            access: AccessControl(storage: MemoryStorage()), audit: AuditLog(folder: folder.url.appending(path: "log")),
        )
        router.handle(InputCommand.self) { .init(text: "\($0.question.message)!") }
        router.handle(ShowPanelCommand.self) { _ in Acknowledgement() }
        router.handle(Endless.self) { [ended] _, emit in
            defer { ended.value = true }
            try await emit(Data(#"{"part":1}"#.utf8))
            try await emit(Data(#"{"part":2}"#.utf8))
            try await Task.sleep(for: .seconds(60))
            return Acknowledgement()
        }
        api = PluginAPI(router: router)
        manifest = try PluginManifest(data: Data(
            #"{"id":"a","name":"A","permissions":["ui"],"views":[{"id":"main","file":"ui/index.html"}]}"#.utf8,
        ))
    }

    private var files: PluginFiles {
        PluginFiles(
            root: folder.url.appending(path: "ui"), page: "index.html", plugin: "a", name: "A", permissions: [.ui],
        )
    }

    private func request(
        _ address: String, token: String? = nil, method: String = "GET", body: String = "",
    ) throws -> URLRequest {
        var request = try URLRequest(url: #require(URL(string: address)))
        request.httpMethod = method
        request.httpBody = Data(body.utf8)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    @Test func `reads only its own folder`() async throws {
        let site = PluginSite(api: api)
        func answer(_ path: String) async throws -> PluginSite.Response {
            try await site.respond(to: request("foo-plugin://a\(path)")) { _ in }
        }
        #expect(try await answer("/").status == 403)
        site.show(files)
        let page = try await answer("/")
        #expect(page.status == 200 && page.type == "text/html; charset=utf-8")
        #expect(try await answer("/assets/main.js?v=1").type == "text/javascript; charset=utf-8")
        #expect(try await answer("/%C3%A4%20b.css").type == "text/css; charset=utf-8")
        #expect(try await answer("/in.js").status == 200)
        for path in [
            "/missing", "/assets", "/out.txt", "/../secret.txt", "/%2e%2e/secret.txt", "/..%2Fsecret.txt",
            "/assets/%2e%2e%2f%2e%2e%2fsecret.txt", "/a%00",
        ] {
            #expect(try await answer(path).status == 404, "\(path)")
        }
        #expect(try await site.respond(to: request("foo-plugin://b/")) { _ in }.status == 403)
        #expect(try await site.respond(to: request("foo-plugin://a/", method: "POST")) { _ in }.status == 405)
        site.show(nil)
        #expect(try await answer("/").status == 403 && site.script == nil)
    }

    @Test func `reaches Foo only with the token of the page`() async throws {
        let site = PluginSite(api: api)
        site.show(files)
        let script = try #require(site.script)
        #expect(script.isForMainFrameOnly && script.injectionTime == .atDocumentStart)
        let token = try #require(script.source.firstMatch(of: /token: '(\w+)'/)).1
        func status(_ path: String, _ token: String?, method: String = "POST") async throws -> Int {
            let request = try self.request(
                "foo-plugin://a/_foo/v1\(path)", token: token, method: method, body: #"{"message":"Hi"}"#,
            )
            return await site.respond(to: request) { _ in }.status
        }
        #expect(try await status("/ui/input", String(token)) == 200)
        #expect(try await status("/ui/input", nil) == 401)
        #expect(try await status("/ui/input", "wrong") == 401)
        #expect(try await status("/ui/input", String(token), method: "GET") == 405)
        #expect(try await status("/ui/nothing", String(token)) == 404)
        // The plugin has no permission for this.
        #expect(try await status("/app/panel", String(token)) == 403)

        // Other programs can reach the port, so it does not know this token.
        let access = try await api.grant([.ui], toPlugin: "b", name: "B")
        var request = try URLRequest(url: #require(URL(string: access.url + "/ui/input")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 401)
        api.withdraw(access.token)

        // It ends with the page.
        site.show(files)
        #expect(try await status("/ui/input", String(token)) == 401)
    }

    /// The parts above, as WebKit uses them.
    @Test func `shows A page that uses Foo`() async throws {
        let browser = PluginBrowser(manifest, api: api)
        await browser.open(.files(files))
        #expect(browser.problem == nil)
        try await wait { browser.page.title == "ready" }
        let answer = try await browser.page.callJavaScript("""
        const response = await fetch(foo.url + '/ui/input', {
            method: 'POST', headers: { Authorization: `Bearer ${foo.token}` }, body: '{"message":"Hi"}',
        })
        return `${response.status} ${(await response.json()).text}`
        """)
        #expect(answer as? String == "200 Hi!")

        // The events arrive before the answer is complete, and the page can give up.
        let events = try await browser.page.callJavaScript("""
        const abort = new AbortController()
        const response = await fetch(foo.url + '/ui/endless', {
            method: 'POST', headers: { Authorization: `Bearer ${foo.token}` }, body: '{}', signal: abort.signal,
        })
        let text = ''
        const reader = response.body.pipeThrough(new TextDecoderStream()).getReader()
        while (text.split('\\n').length < 3) text += (await reader.read()).value
        abort.abort()
        return text
        """)
        #expect(events as? String == "{\"part\":1}\n{\"part\":2}\n")
        try await wait { ended.value }
        await browser.open(nil)
        #expect(browser.page.url?.scheme == "about")
    }
}

@MainActor
struct PluginMenuBarTests {
    private let support: TemporaryFolder
    private let store: PluginStore
    private let slot: PluginMenuBar
    private let router: RemoteRouter
    private let module: PluginsModule
    private let id = PluginViewID(plugin: "a", view: "mini")

    init() throws {
        support = try TemporaryFolder()
        let folder = support.url.appending(path: "Plugins/a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        router = RemoteRouter(
            access: AccessControl(storage: MemoryStorage()),
            audit: AuditLog(folder: support.url.appending(path: "log")),
        )
        store = PluginStore(support: support.url, approvals: MemoryStorage(), api: PluginAPI(router: router)) { "" }
        slot = PluginMenuBar(store: store) {}
        module = PluginsModule(store: store, slots: [slot])
        module.register(with: router, settings: .shared)
        try write()
        // The page uses its own icon, which needs no permission.
        try Data("""
        <script>
        fetch(foo.url + '/plugin/menubar', {
            method: 'POST', headers: { Authorization: `Bearer ${foo.token}` },
            body: JSON.stringify({ plugin: 'a', view: 'mini', title: '5:00' }),
        }).then((answer) => { document.title = answer.status })
        </script>
        """.utf8).write(to: folder.appending(path: "index.html"))
        store.reload()
        try store.installed.forEach { try store.setEnabled(true, $0) }
    }

    private func write(title: String = "Mini", menubar: String = "panel") throws {
        let views = [
            ["id": "mini", "title": title, "file": "index.html", "menubar": menubar, "symbol": "timer"],
            ["id": "main", "file": "index.html"],
        ]
        try JSONSerialization.data(withJSONObject: ["id": "a", "name": "A", "views": views])
            .write(to: support.url.appending(path: "Plugins/a/plugin.json"))
    }

    @Test func `loads the page before the panel opens, and keeps it`() async throws {
        let icon = try #require(slot[id])
        #expect(slot[PluginViewID(plugin: "a", view: "main")] == nil)
        try await wait { icon.current.title == "5:00" }
        try await wait { icon.browser.page.title == "200" }
        _ = try await icon.browser.page.callJavaScript("window.state = 1")

        // Another title is no reason to lose what the user has done.
        try write(title: "New")
        store.reload()
        #expect(slot[id] === icon && icon.current.title == "5:00")
        #expect(try await icon.browser.page.callJavaScript("return window.state") as? Int == 1)

        try store.setEnabled(false, #require(store.installed.first))
        #expect(slot[id] == nil)
        try await wait { icon.browser.source == nil }
        await module.stop()
    }

    @Test func `moves the page between the panel and A window`() async throws {
        // The choice of the user is kept in the settings of the tests.
        let setting = "\(id.name).menubar"
        defer { UserDefaults.standard.removeObject(forKey: setting) }
        let icon = try #require(slot[id])
        try await wait { icon.current.title == "5:00" }
        _ = try await icon.browser.page.callJavaScript("window.state = 1")
        let panel = icon.host
        #expect(icon.form == .panel && !(panel is PluginIconWindow))

        // The plugin decides first.
        try write(menubar: "window")
        store.reload()
        #expect(slot[id] === icon && icon.form == .window && icon.host is PluginIconWindow)
        #expect(icon.host.styleMask.contains(.resizable) && icon.browser.window === icon.host)
        #expect(!panel.isVisible && icon.host.contentView?.bounds.height == 480 + PluginTitleBar.height)
        icon.show()
        #expect(icon.host.isVisible)
        icon.host.performClose(nil)
        #expect(!icon.host.isVisible)

        // Then the user does, whatever the plugin says.
        icon.form = .panel
        #expect(icon.host === panel && icon.browser.window === panel)
        try write(menubar: "panel")
        store.reload()
        try write(menubar: "window")
        store.reload()
        #expect(icon.form == .panel && icon.host === panel)
        // It is still the same page.
        #expect(try await icon.browser.page.callJavaScript("return window.state") as? Int == 1)
        await module.stop()
    }

    @Test func `loads the page again after A crash`() async throws {
        let icon = try #require(slot[id])
        try await wait { icon.current.title == "5:00" }
        func webView(in view: NSView?) -> WKWebView? {
            (view as? WKWebView) ?? view?.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        let page = try #require(webView(in: icon.browser.window?.contentView))
        let pid = try #require(page.value(forKey: "_webProcessIdentifier") as? Int32)
        try #require(pid > 0)
        icon.label = .init()
        kill(pid, SIGKILL)
        // Only the page sets it.
        try await wait { icon.current.title == "5:00" }
        #expect(icon.browser.problem == nil)
        // It does not try again and again.
        try kill(#require(page.value(forKey: "_webProcessIdentifier") as? Int32), SIGKILL)
        try await wait { icon.browser.problem != nil }
        await module.stop()
    }

    @Test func `runs the example`() async throws {
        let example = URL(filePath: #filePath).appending(path: "../../../../../examples/plugins/timer")
            .standardizedFileURL
        let plugin = try store.install(example)
        #expect(plugin.problem == nil)
        try store.setEnabled(true, plugin)
        let icon = try #require(slot[PluginViewID(plugin: "timer", view: "main")])
        try await wait { icon.browser.page.title == "倒计时" }
        // Only a running timer shows its time.
        #expect(icon.current == ("", "timer"))
        _ = try await icon.browser.page.callJavaScript("document.getElementById('toggle').click()")
        try await wait { ["25:00", "24:59"].contains(icon.current.title) }
        _ = try await icon.browser.page.callJavaScript("document.getElementById('toggle').click()")
        try await wait { icon.current.title.isEmpty }
        // The next test begins with nothing.
        _ = try await icon.browser.page.callJavaScript("localStorage.clear()")
        await module.stop()
    }

    @Test func `changes the icon`() async throws {
        let icon = try #require(slot[id])
        try await wait { icon.current.title == "5:00" }
        func set(_ view: String = "mini", title: String? = nil, symbol: String? = nil) async throws {
            _ = try await router.send(PluginMenuBarCommand(plugin: "a", view: view, title: title, symbol: symbol))
        }
        try await set(title: "1", symbol: "number")
        #expect(icon.current == ("1", "number"))
        try await set()
        #expect(icon.current == ("", "timer"))
        for (view, title, symbol) in [
            ("mini", nil, "no such symbol"), ("main", nil, nil), ("other", nil, nil),
            ("mini", String(repeating: "a", count: 41), nil), ("mini", "a\nb", nil),
        ] as [(String, String?, String?)] {
            await #expect { try await set(view, title: title, symbol: symbol) }
                throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        }
        await module.stop()
    }
}

@MainActor
struct PluginRequestTests {
    private func send(
        timeout: Duration? = nil, _ answer: @escaping @Sendable (String) -> String?,
    ) async throws -> String {
        let port = try #require(await LocalPort.choose(preferred: nil, avoiding: []))
        let server = try await HTTPStub(port: port, answer: answer)
        defer { server.stop() }
        return try await PluginRequest.send(
            Data(#"{"by":2}"#.utf8), to: "/api/add?a=b", at: PluginEndpoint(port: port, secret: "s3cret"),
            until: timeout.map { .now + $0 },
        )
    }

    private func response(_ status: String, _ body: String = "", headers: String = "") -> String {
        "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\(headers)\r\n\(body)"
    }

    @Test func `sends the arguments and the secret`() async throws {
        let request = try await send { "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n\($0)" }
        #expect(request.hasPrefix("POST /api/add?a=b HTTP/1.1\r\n"))
        #expect(request.contains("Cookie: foo_secret=s3cret\r\n"))
        #expect(request.contains("Content-Type: application/json\r\n"))
        #expect(request.hasSuffix(#"{"by":2}"#))
    }

    @Test func `tells apart wrong arguments and failures`() async throws {
        let (bad, empty, moved) = (
            response("422 No", "by is missing\n"), response("500 No"),
            response("302 Found", headers: "Location: http://localhost:1/\r\n"),
        )
        await #expect { try await send { _ in bad } } throws: {
            ($0 as? FooError)?.code == .invalidRequest && $0.localizedDescription == "by is missing"
        }
        for (answer, status) in [(empty, "500"), (moved, "302")] {
            await #expect { try await send { _ in answer } } throws: {
                ($0 as? FooError)?.code == .failed && $0.localizedDescription.contains(status)
            }
        }
    }

    @Test func `does not wait forever`() async throws {
        await #expect { try await send(timeout: .milliseconds(200)) { _ in nil } }
            throws: { ($0 as? FooError)?.code == .failed }
        let task = Task { try await send { _ in nil } }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect { try await task.value } throws: { FooError.isCancellation($0) }
    }
}

struct PluginsModuleTests {
    /// Answers with the arguments, if the request contains the secret.
    private let echo = """
    use IO::Socket::INET;
    my $server = IO::Socket::INET->new(Listen => 5, LocalAddr => "127.0.0.1", LocalPort => $ENV{PORT}, ReuseAddr => 1);
    while (my $client = $server->accept) {
        my ($known, $length, $body) = ("no", 0, "");
        while (my $line = <$client>) {
            $length = $1 if $line =~ /^content-length: (\\d+)/i;
            $known = "yes" if index($line, "foo_secret=$ENV{FOO_PLUGIN_SECRET}") >= 0;
            last if $line eq "\\r\\n";
        }
        read($client, $body, $length) if $length;
        print $client "HTTP/1.1 200 OK\\r\\nConnection: close\\r\\n\\r\\n$known $body";
        close $client;
    }
    """

    private let support: TemporaryFolder
    private let store: PluginStore
    private let access = AccessControl(storage: MemoryStorage())
    private let audit: AuditLog
    private let router: RemoteRouter
    private let module: PluginsModule
    private let opened = Opened()

    /// Remembers what it would show.
    private final class Opened: PluginViewSlot {
        var views: [String] = []
        var plugins: [String] = []
        var reloaded: [String] = []

        func hosts(_: PluginManifest.View) -> Bool {
            true
        }

        func isOpen(_: PluginViewID) -> Bool {
            false
        }

        func show(_ view: PluginManifest.View, of plugin: ActivePlugin) {
            views.append(PluginViewID(plugin: plugin.id, view: view.id).name)
        }

        func update(_ plugins: [ActivePlugin]) {
            self.plugins = plugins.map(\.id)
        }

        func reload(_ plugin: ActivePlugin) {
            reloaded.append(plugin.id)
        }
    }

    init() throws {
        support = try TemporaryFolder()
        for id in ["a", "b", "quiet"] {
            let folder = support.url.appending(path: "Plugins/\(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var service: [String: Any] = ["command": ["perl", "-e", echo]]
            if id != "quiet" { service["interfaces"] = [["name": "add", "path": "/add"]] }
            var file: [String: Any] = ["id": id, "name": id.uppercased(), "service": service]
            if id == "quiet" {
                file["views"] = [["id": "main", "path": "/"], ["id": "more.b", "path": "/b", "title": "More"]]
            }
            try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "plugin.json"))
        }
        audit = AuditLog(folder: support.url.appending(path: "Audit"))
        router = RemoteRouter(access: access, audit: audit)
        store = PluginStore(
            support: support.url, timing: .init(poll: .milliseconds(10)), approvals: MemoryStorage(),
            api: PluginAPI(router: router),
        ) { "/usr/bin:/bin" }
        module = PluginsModule(store: store, slots: [opened])
        module.register(with: router, settings: .shared)
        try store.installed.forEach { try store.setEnabled(true, $0) }
    }

    private func fails(_ command: some RemoteCommand, _ code: RemoteError.Code) async {
        await #expect { try await router.send(command) } throws: { ($0 as? RemoteError)?.code == code }
    }

    @Test func `calls the interfaces of plugins that are turned on`() async throws {
        #expect(try await router.send(PluginListCommand()).map(\.id) == ["a", "b", "quiet"])

        func call(_ plugin: String, _ interface: String = "add") -> PluginCallCommand {
            PluginCallCommand(
                plugin: plugin,
                interface: interface,
                arguments: .object(["by": .string("private")]),
                timeout: 20,
            )
        }
        #expect(try await router.send(call("a")) == .string(#"yes {"by":"private"}"#))
        await fails(call("a", "remove"), .invalidRequest)
        try access.set(.plugin, isAllowed: false)
        await fails(call("a"), .notAllowed)
        await fails(PluginListCommand(), .notAllowed)
        try access.set(.plugin, isAllowed: true)
        audit.load()
        let calls = audit.entries.filter { $0.command == "plugin.call" }
        #expect(calls.count == 3 && calls.first?.detail == "a add")
        #expect(try !String(decoding: WireFormat.encoder().encode(calls), as: UTF8.self).contains("private"))

        try store.setEnabled(false, #require(store.installed.first))
        await fails(call("a"), .invalidRequest)
        await module.stop()
    }

    @Test func `helps to write A plugin, but does not turn it on`() async throws {
        let project = try TemporaryFolder()
        func write(_ script: String) throws {
            let file: [String: Any] = ["id": "new", "name": "New", "service": ["command": ["sh", "run.sh"]]]
            try JSONSerialization.data(withJSONObject: file).write(to: project.url.appending(path: "plugin.json"))
            try Data(script.utf8).write(to: project.url.appending(path: "run.sh"))
        }
        let install = PluginInstallCommand(path: project.url.path(percentEncoded: false))
        let restart = PluginRestartCommand(plugin: "new")
        try write("echo first; exec /usr/bin/nc -lk 127.0.0.1 $PORT")
        #expect(try await router.send(install).state == .off)
        await fails(restart, .invalidRequest)
        await fails(PluginLogCommand(plugin: "new", lines: 1), .invalidRequest)
        #expect(store.active["new"] == nil)

        // What only the user can do.
        try store.setEnabled(true, #require(store.installed.first { $0.id == "new" }))
        #expect(try await router.send(restart).state == .running)
        #expect(opened.reloaded == ["new"])
        try write("echo second; echo third; exit 3")
        await #expect { try await router.send(restart) }
            throws: { ($0 as? RemoteError)?.message.contains("3") == true }
        #expect(try await router.send(PluginLogCommand(plugin: "new", lines: 2)).text == "second\nthird")

        try Data("{".utf8).write(to: project.url.appending(path: "plugin.json"))
        let states = try await router.send(PluginStatusCommand())
        let new = try #require(states.first { $0.id == "new" })
        #expect(new.state == .invalid && new.problem != nil)
        await fails(install, .invalidRequest)
        await module.stop()
    }

    @Test func `opens the views of A plugin`() async throws {
        await fails(PluginOpenCommand(plugin: "a"), .invalidRequest)
        await fails(PluginOpenCommand(plugin: "quiet", view: "other"), .invalidRequest)
        #expect(opened.views.isEmpty)
        _ = try await router.send(PluginOpenCommand(plugin: "quiet"))
        _ = try await router.send(PluginOpenCommand(plugin: "quiet", view: "more.b"))
        #expect(opened.views == ["plugin.quiet/view/main", "plugin.quiet/view/more.b"])

        try store.setEnabled(false, #require(store.installed.first { $0.id == "quiet" }))
        await fails(PluginOpenCommand(plugin: "quiet"), .invalidRequest)
        #expect(opened.views.count == 2 && opened.plugins == ["a", "b"])
        await module.stop()
    }

    @Test func `offers A command for each view`() async throws {
        #expect(module.commands.map(\.id) == ["plugin.quiet/view/main", "plugin.quiet/view/more.b"])
        #expect(module.commands.map(\.title) == ["QUIET", "More"])
        #expect(module.commands[0].fullTitle == "QUIET" && module.commands[1].fullTitle.contains("QUIET"))
        #expect(module.available.map(\.id) == ["a", "b", "quiet"])
        #expect(module.available.map(\.views.count) == [0, 0, 2])
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: settings)
        module.commandsDidChange = { registry.commandsDidChange() }
        #expect(registry.command("plugin.quiet/view/main") != nil)
        try store.installed.forEach { try store.setEnabled(false, $0) }
        #expect(registry.commands.isEmpty && opened.plugins.isEmpty)
        await module.stop()
    }
}

struct PluginViewOptionsTests {
    @Test func `are kept for each plugin`() throws {
        let name = "foo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        func window(_ id: String) -> (PluginViewOptions, NSWindow) {
            let options = PluginViewOptions(.init(plugin: "a", view: id), settings: settings)
            let window = NSWindow()
            options.window = window
            return (options, window)
        }

        let (options, first) = window("a")
        #expect(first.level == .normal && first.appearance == nil)
        options.isPinned = true
        options.switchAppearance(isDark: false, isAppDark: false)
        #expect(first.level == .floating && first.appearance?.name == .darkAqua)

        let (again, second) = window("a")
        #expect(second.level == .floating && second.appearance?.name == .darkAqua)
        again.isPinned = false
        again.switchAppearance(isDark: true, isAppDark: false)
        #expect(second.level == .normal && second.appearance == nil)

        #expect(window("b").1.level == .normal)
        // A page has no influence on what `foo config` offers.
        #expect(settings.registeredNames.isEmpty)
    }

    @Test(arguments: [
        (true, true, Appearance.system), (false, false, .system), (true, false, .dark), (false, true, .light),
    ])
    func `follow the app when both look the same`(isDark: Bool, isAppDark: Bool, expected: Appearance) {
        #expect(PluginViewOptions.appearance(isDark: isDark, isAppDark: isAppDark) == expected)
    }
}

struct PluginBrowserTests {
    private let endpoint = PluginEndpoint(port: 20001, secret: "s3cret")
    private var source: PluginSource {
        .service(endpoint, path: "/")
    }

    @Test(arguments: [
        ("http://localhost:20001/a", PluginNavigation.allow, PluginNavigation.openHere),
        ("about:blank", .allow, .block),
        ("https://example.com/", .openOutside, .openOutside),
        ("http://localhost:20002/", .openOutside, .openOutside),
        ("mailto:a@example.com", .openOutside, .openOutside),
        ("file:///etc/passwd", .block, .block),
        ("shortcuts://run-shortcut?name=a", .block, .block),
    ])
    func `keeps the window for the plugin`(url: String, same: PluginNavigation, new: PluginNavigation) throws {
        let url = try #require(URL(string: url))
        #expect(PluginNavigation.decide(url, from: source, isNewWindow: false) == same)
        #expect(PluginNavigation.decide(url, from: source, isNewWindow: true) == new)
    }

    @Test func `follows links between the files of A plugin`() throws {
        let source = PluginSource.files(PluginFiles(
            root: URL(filePath: "/a"), page: "a.html", plugin: "a", name: "A", permissions: [],
        ))
        func decide(_ url: String) throws -> PluginNavigation {
            try PluginNavigation.decide(#require(URL(string: url)), from: source, isNewWindow: false)
        }
        #expect(try decide("foo-plugin://a/b.html") == .allow)
        #expect(try decide("foo-plugin://b/b.html") == .block)
        #expect(try decide("https://a/") == .openOutside)
    }

    @Test func `sends the secret only to the plugin`() throws {
        let cookie = try #require(PluginBrowser.cookie(for: endpoint))
        #expect(cookie.name == "foo_secret" && cookie.value == "s3cret")
        #expect(cookie.domain == "localhost" && cookie.isHTTPOnly && cookie.sameSitePolicy == .sameSiteStrict)
    }

    /// Another value would lose the data of every page.
    @Test func `finds the data of A plugin again`() {
        #expect(PluginBrowser.storeID(of: "counter") == PluginBrowser.storeID(of: "counter"))
        #expect(PluginBrowser.storeID(of: "counter") != PluginBrowser.storeID(of: "counter2"))
        #expect(PluginBrowser.storeID(of: "counter").uuidString == "90305063-7570-DB1A-55BF-A7E81835DBFA")
    }
}

/// Answers every request with the result of a closure, or never when it is nil.
private final nonisolated class HTTPStub: Sendable {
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
