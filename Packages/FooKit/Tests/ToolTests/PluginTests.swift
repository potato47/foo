import AppKit
import Darwin
@testable import FooCore
import FooProtocol
import Foundation
import Network
@testable import Plugins
import Testing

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
        let file: [String: Any] = ["id": "a", "name": "A", "command": ["./run"]]
        return try PluginManifest(data: JSONSerialization.data(withJSONObject: file.merging(changes) { $1 }))
    }

    @Test func `fills in what is left out`() throws {
        let small = try manifest()
        #expect(small.page == nil && small.interfaces.isEmpty && small.version == nil)
        #expect(small.symbol == "puzzlepiece.extension")
        #expect(try manifest(["page": [String: Any]()]).page == .init(path: "/", size: CGSize(width: 900, height: 640)))
        #expect(try manifest(["symbol": "number"]).symbol == "number")
        #expect(try manifest(["symbol": "no such symbol"]).symbol == "puzzlepiece.extension")
        #expect(try manifest(["page": ["width": 1, "height": 1e9]]).page?.size == CGSize(width: 240, height: 4000))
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
        #expect(throws: FooError.self) { try manifest(["page": ["path": path]]) }
        #expect(throws: FooError.self) { try manifest(["interfaces": [["name": "a", "path": path]]]) }
    }

    @Test func `rejects other mistakes`() {
        #expect(throws: FooError.self) { try manifest(["name": " "]) }
        #expect(throws: FooError.self) { try manifest(["command": [String]()]) }
        #expect(throws: FooError.self) { try manifest(["command": "node server.js"]) }
        #expect(throws: FooError.self) { try manifest(["command": ["a\0b"]]) }
        #expect(throws: FooError.self) { try manifest(["interfaces": [["name": "a b", "path": "/"]]]) }
        let twice = ["name": "a", "path": "/"]
        #expect(throws: FooError.self) { try manifest(["interfaces": [twice, twice]]) }
        #expect(throws: FooError.self) { try PluginManifest(data: Data("{".utf8)) }
    }

    @Test func `reads the arguments of an interface`() throws {
        func arguments(_ arguments: Any?) throws -> [PluginInfo.Argument]? {
            var interface: [String: Any] = ["name": "a", "path": "/"]
            interface["arguments"] = arguments
            return try #require(try manifest(["interfaces": [interface]]).interfaces.first).arguments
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

    @Test func `talks over its standard input and output`() async throws {
        let process = try SidecarProcess(.init(
            executable: "/bin/sh", arguments: ["-c", "echo log >&2; read line; echo \"got $line\"; cat >/dev/null"],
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
        func path(_ script: String) async throws -> String {
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: shell)
            chmod(shell.path(percentEncoded: false), 0o755)
            return await PluginEnvironment.shellPath(
                shell: shell.path(percentEncoded: false), timeout: .milliseconds(500),
            )
        }
        #expect(try await path("echo Welcome; echo /a:/b") == "/a:/b")
        #expect(try await path("echo /a; exit 1") == PluginEnvironment.defaultPath)
        #expect(try await path("sleep 20") == PluginEnvironment.defaultPath)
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

    private func store(_ timing: PluginService.Timing? = nil) -> PluginStore {
        PluginStore(support: support.url, timing: timing ?? self.timing) { "/usr/bin:/bin" }
    }

    private func write(_ folder: String, id: String? = nil, name: String = "Test", _ script: String) throws {
        let url = support.url.appending(path: "Plugins/\(folder)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file: [String: Any] = ["id": id ?? folder, "name": name, "command": ["sh", "-c", script], "page": [:]]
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
        let file = ["id": "missing", "name": "A", "command": ["no-such-program"]] as [String: Any]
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

    @Test func `gives A token only to plugins that the user has agreed to`() async throws {
        let access = AccessControl(storage: PluginsModuleTests.MemoryStorage())
        let folder = support.url.appending(path: "Plugins/a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ permissions: [String]?) throws {
            var file: [String: Any] = [
                "id": "a",
                "name": "A",
                "command": ["sh", "-c", "echo ${FOO_TOKEN-none}; \(listen)"],
            ]
            file["permissions"] = permissions
            try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "plugin.json"))
        }
        let store = PluginStore(support: support.url, timing: timing, access: access) { "/usr/bin:/bin" }
        func tokens() -> [String] {
            support.text("PluginLogs/a.log").split(separator: "\n").map(String.init).filter { !$0.hasPrefix("start") }
        }

        try write(nil)
        store.reload()
        let first = try enable("a", in: store)
        try await wait { isRunning(first) }
        #expect(tokens() == ["none"])

        // The user has not agreed to this.
        try write(["ai"])
        store.reload()
        #expect(store.services.isEmpty && store.changed == ["a"])
        let service = try enable("a", in: store)
        try await wait { isRunning(service) }
        let token = try #require(tokens().last)
        #expect(access.scopes(of: access.caller(withToken: token)) == [.ai])
        await store.stop()
        #expect(access.caller(withToken: token) == .invalid)

        try write(["capture"])
        store.reload()
        #expect(store.installed.first?.problem?.contains("capture") == true)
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
        #expect(new !== old && store.enabled.first?.name == "Renamed")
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
    fileprivate final class MemoryStorage: SecretStorage {
        var data: Data?
        func load() throws -> Data? {
            data
        }

        func save(_ data: Data) throws {
            self.data = data
        }
    }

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

    private final class Opened {
        var plugins: [String] = []
    }

    init() throws {
        support = try TemporaryFolder()
        for id in ["a", "b", "quiet"] {
            let folder = support.url.appending(path: "Plugins/\(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var file: [String: Any] = ["id": id, "name": id.uppercased(), "command": ["perl", "-e", echo]]
            if id == "quiet" { file["page"] = [:] } else { file["interfaces"] = [["name": "add", "path": "/add"]] }
            try JSONSerialization.data(withJSONObject: file).write(to: folder.appending(path: "plugin.json"))
        }
        store = PluginStore(support: support.url, timing: .init(poll: .milliseconds(10)), access: access) {
            "/usr/bin:/bin"
        }
        audit = AuditLog(folder: support.url.appending(path: "Audit"))
        router = RemoteRouter(access: access, audit: audit)
        module = PluginsModule(store: store) { [opened] manifest, _ in opened.plugins.append(manifest.id) }
        module.register(with: router, settings: .shared)
        store.installed.forEach { store.setEnabled(true, $0) }
    }

    private func send<Command: RemoteCommand>(_ command: Command, token: String?) async throws -> Command.Response {
        let request = try WireFormat.encoder().encode(RequestEnvelope(command, token: token))
        return try await WireFormat.decoder()
            .decode(ResponseEnvelope<Command.Response>.self, from: router.respond(to: request)).get()
    }

    @Test func `each plugin is allowed on its own`() async throws {
        let one = try access.addToken(name: "one", scopes: [.plugin("a")]).text
        let everythingBuiltIn = try access.addToken(name: "all", scopes: Set(CommandScope.builtIn)).text
        #expect(try await send(PluginListCommand(), token: one).map(\.id) == ["a"])
        #expect(try await send(PluginListCommand(), token: everythingBuiltIn).isEmpty)
        #expect(try await send(PluginListCommand(), token: nil).isEmpty)

        func call(_ plugin: String, _ interface: String = "add") -> PluginCallCommand {
            PluginCallCommand(plugin: plugin, interface: interface, arguments: #"{"by":"private"}"#, timeout: 20)
        }
        #expect(try await send(call("a"), token: one).text == #"yes {"by":"private"}"#)
        for (command, token) in [(call("b"), one), (call("a"), everythingBuiltIn), (call("a"), nil)] {
            await #expect { try await send(command, token: token) }
                throws: { ($0 as? RemoteError)?.code == .notAllowed }
        }
        for wrong in [
            call("a", "remove"),
            PluginCallCommand(plugin: "a", interface: "add", arguments: "{", timeout: 1),
        ] {
            await #expect { try await send(wrong, token: one) }
                throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        }
        audit.load()
        let calls = audit.entries.filter { $0.command == "plugin.call" }
        #expect(calls.count == 6 && calls.first?.detail == "a add")
        #expect(try !String(decoding: WireFormat.encoder().encode(calls), as: UTF8.self).contains("private"))

        // The right of the token stays, but there is nothing left to call.
        try store.setEnabled(false, #require(store.installed.first))
        await #expect { try await send(call("a"), token: one) }
            throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        await module.stop()
    }

    @Test func `helps to write A plugin, but does not turn it on`() async throws {
        let author = try access.addToken(name: "author", scopes: [.plugins]).text
        let project = try TemporaryFolder()
        func write(_ script: String) throws {
            let file: [String: Any] = ["id": "new", "name": "New", "command": ["sh", "run.sh"]]
            try JSONSerialization.data(withJSONObject: file).write(to: project.url.appending(path: "plugin.json"))
            try Data(script.utf8).write(to: project.url.appending(path: "run.sh"))
        }
        func fails(_ command: some RemoteCommand, _ code: RemoteError.Code, _ token: String?) async {
            await #expect { try await send(command, token: token) } throws: { ($0 as? RemoteError)?.code == code }
        }
        let install = PluginInstallCommand(path: project.url.path(percentEncoded: false))
        let restart = PluginRestartCommand(plugin: "new")
        try write("echo first; exec /usr/bin/nc -lk 127.0.0.1 $PORT")
        await fails(install, .notAllowed, nil)
        #expect(try await send(install, token: author).state == .off)
        await fails(restart, .invalidRequest, author)
        await fails(PluginLogCommand(plugin: "new", lines: 1), .invalidRequest, author)
        #expect(store.services["new"] == nil)

        // What only the user can do.
        try store.setEnabled(true, #require(store.installed.first { $0.id == "new" }))
        #expect(try await send(restart, token: author).state == .running)
        try write("echo second; echo third; exit 3")
        await #expect { try await send(restart, token: author) }
            throws: { ($0 as? RemoteError)?.message.contains("3") == true }
        #expect(try await send(PluginLogCommand(plugin: "new", lines: 2), token: author).text == "second\nthird")

        try Data("{".utf8).write(to: project.url.appending(path: "plugin.json"))
        let states = try await send(PluginStatusCommand(), token: author)
        let new = try #require(states.first { $0.id == "new" })
        #expect(new.state == .invalid && new.problem != nil)
        await fails(install, .invalidRequest, author)
        await module.stop()
    }

    @Test func `opens only the page of A plugin that is allowed`() async throws {
        let token = try access.addToken(name: "open", scopes: [.plugin("a"), .plugin("quiet")]).text
        func fails(_ plugin: String, _ token: String?, _ code: RemoteError.Code) async {
            await #expect { try await send(PluginOpenCommand(plugin: plugin), token: token) }
                throws: { ($0 as? RemoteError)?.code == code }
        }
        await fails("quiet", nil, .notAllowed)
        await fails("b", token, .notAllowed)
        await fails("a", token, .invalidRequest)
        #expect(opened.plugins.isEmpty)
        _ = try await send(PluginOpenCommand(plugin: "quiet"), token: token)
        #expect(opened.plugins == ["quiet"])

        try store.setEnabled(false, #require(store.installed.first { $0.id == "quiet" }))
        await fails("quiet", token, .invalidRequest)
        #expect(opened.plugins == ["quiet"])
        await module.stop()
    }

    @Test func `offers A command only for plugins with A page`() async throws {
        #expect(module.commands.map(\.id) == ["plugin.quiet"])
        #expect(module.available.map(\.id) == ["a", "b", "quiet"])
        #expect(module.available.map(\.hasPage) == [false, false, true])
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: settings)
        module.commandsDidChange = { registry.commandsDidChange() }
        #expect(registry.command("plugin.quiet") != nil)
        store.installed.forEach { store.setEnabled(false, $0) }
        #expect(registry.commands.isEmpty)
        await module.stop()
    }
}

struct PluginWindowOptionsTests {
    @Test func `are kept for each plugin`() throws {
        let name = "foo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        func window(_ id: String) -> (PluginWindowOptions, NSWindow) {
            let options = PluginWindowOptions(id, settings: settings)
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
        #expect(PluginWindowOptions.appearance(isDark: isDark, isAppDark: isAppDark) == expected)
    }
}

struct PluginBrowserTests {
    private let endpoint = PluginEndpoint(port: 20001, secret: "s3cret")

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
        #expect(PluginNavigation.decide(url, from: endpoint, isNewWindow: false) == same)
        #expect(PluginNavigation.decide(url, from: endpoint, isNewWindow: true) == new)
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
