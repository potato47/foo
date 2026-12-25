@testable import AITool
@testable import FooCore
import FooProtocol
import Foundation
import Testing

private final class MemoryStorage: SecretStorage {
    var data: Data?
    var failure: FooError?

    func load() throws -> Data? {
        if let failure { throw failure }
        return data
    }

    func save(_ data: Data) throws {
        self.data = data
    }
}

/// A folder that is deleted at the end of a test.
private final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "foo-ai-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private let server = AIEndpoint(
    id: "local", name: "Local", baseURL: "http://localhost:1/v1", key: "server key",
    models: [.init(id: "m", readsImages: false)],
)
private let credential = JSONValue.object(["type": .string("api_key"), "key": .string("provider key")])

struct AIAccountsTests {
    private let storage = MemoryStorage()

    @Test func `survives A restart`() throws {
        let accounts = AIAccounts(storage: storage)
        try accounts.setCredential(credential, for: "openai")
        try accounts.save(server)
        let restarted = AIAccounts(storage: storage)
        #expect(restarted.providers == ["openai"] && restarted.endpoints == [server])
        #expect(restarted.credential(for: "openai") == credential)
        #expect(restarted.infos.map(\.providerId) == ["local", "openai"])
        try restarted.setCredential(nil, for: "openai")
        try restarted.removeEndpoint("local")
        #expect(AIAccounts(storage: storage).infos.isEmpty)
    }

    /// Its address belongs to the user, but maybe not to the provider.
    @Test func `A server never gets the key of A provider`() throws {
        let accounts = AIAccounts(storage: storage)
        try accounts.setCredential(credential, for: "openai")
        try accounts.save(AIEndpoint(id: "openai", name: "", baseURL: "http://x", key: nil, models: []))
        #expect(accounts.credential(for: "openai") == .null)
    }

    @Test func `finds identifiers`() throws {
        let accounts = AIAccounts(storage: storage)
        try accounts.save(server)
        #expect(accounts.makeID(for: "LM Studio", avoiding: []) == "lm-studio")
        #expect(accounts.makeID(for: "Local", avoiding: ["local-2"]) == "local-3")
        #expect(accounts.makeID(for: "公司", avoiding: []) == "gong-si")
        #expect(accounts.makeID(for: "🙂", avoiding: []) == "server")
    }

    @Test func `does not replace accounts that it cannot read`() throws {
        storage.data = Data("nonsense".utf8)
        let accounts = AIAccounts(storage: storage)
        #expect(accounts.problem != nil)
        #expect(throws: FooError.self) { try accounts.save(server) }
        #expect(storage.data == Data("nonsense".utf8))
    }
}

struct AIServiceTests {
    /// Speaks the language of the sidecar.
    private static let sidecar = #"""
    $| = 1;
    print STDERR "start\n";
    while (my $line = <STDIN>) {
        if ($line =~ /"cancel":(\d+)/) { print STDERR "cancel\n"; next }
        my ($id) = $line =~ /"id":(\d+)/;
        if ($line =~ /"method":"configure"/) {
            print STDERR "configure ", ($line =~ /server key/ ? "with key" : "without key"), "\n";
        } elsif ($line =~ /"method":"login"/) {
            print qq({"id":1,"method":"credentials.write","params":{"provider":"p","credential":{"type":"api_key","key":"k"}}}\n);
            <STDIN>;
            print qq({"id":2,"method":"credentials.read","params":{"provider":"local"}}\n);
            print STDERR "read ", (<STDIN> =~ /server key/ ? "key" : "nothing"), "\n";
        } elsif ($line =~ /crash/) {
            exit 3;
        } elsif ($line =~ /wrong/) {
            print qq({"id":$id,"error":{"code":"invalidRequest","message":"Wrong"}}\n);
            next;
        } elsif ($line =~ /"method":"stream"/) {
            print qq({"id":$id,"event":"one"}\n);
            if ($line =~ /hang/) { print STDERR "hang\n"; next }
            print qq({"id":$id,"event":"{\\"two\\":2}"}\n);
        }
        print qq({"id":$id,"result":null}\n);
    }
    """#

    private let folder: TemporaryFolder
    private let accounts = AIAccounts(storage: MemoryStorage())
    private let service: AIService

    init() throws {
        folder = try TemporaryFolder()
        service = Self.makeService(accounts, folder, idleTime: .seconds(60))
        try accounts.save(server)
    }

    private static func makeService(
        _ accounts: AIAccounts, _ folder: TemporaryFolder, idleTime: Duration,
    ) -> AIService {
        AIService(accounts: accounts, program: .init(
            executable: { "/usr/bin/perl" }, arguments: ["-e", sidecar], log: folder.url.appending(path: "AI/log"),
        ), version: "1", idleTime: idleTime)
    }

    private var log: [Substring] {
        ((try? String(contentsOf: service.log, encoding: .utf8)) ?? "").split(separator: "\n")
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0 ..< 1000 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private func stream(_ request: String) async throws -> [String] {
        var events: [String] = []
        try await service.stream(request, defaultModel: nil) { events.append($0) }
        return events
    }

    @Test func `starts once and passes events on`() async throws {
        async let first = stream("a"), second = stream("b")
        #expect(try await first == ["one", #"{"two":2}"#])
        #expect(try await second.count == 2)
        // The sidecar asks for keys only when it needs them.
        #expect(log == ["start", "configure without key"])
        await service.stop()
        #expect(!service.isRunning)
    }

    @Test func `gives the sidecar access to the accounts`() async throws {
        try await service.signIn(to: "p", with: ["k"])
        #expect(accounts.providers == ["p"])
        #expect(log.last == "read key")
        await service.stop()
    }

    @Test func `passes errors on and starts again after A crash`() async throws {
        await #expect { try await stream("wrong") } throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        await #expect(throws: FooError.self) { try await stream("crash") }
        try await wait { !service.isRunning }
        #expect(try await stream("a").count == 2)
        #expect(log.count { $0 == "start" } == 2)
        await service.stop()
    }

    @Test func `cancels A request`() async throws {
        let task = Task { try await stream("hang") }
        try await wait { log.last == "hang" }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        try await wait { log.last == "cancel" }
        // For example because the caller has closed its output.
        await #expect(throws: FooError.self) {
            try await service.stream("hang", defaultModel: nil) { _ in throw FooError.failed("gone") }
        }
        try await wait { log.count { $0 == "cancel" } == 2 }
        await service.stop()
    }

    @Test func `ends when nobody needs it`() async throws {
        let service = Self.makeService(accounts, folder, idleTime: .milliseconds(50))
        try await service.stream("a", defaultModel: nil) { _ in }
        #expect(service.isRunning)
        try await wait { !service.isRunning }
    }

    @Test func `uses the proxy of the system, but no key from the environment`() {
        #expect(Set(AIService.environment(proxies: [:]).keys) == ["HOME", "TMPDIR", "LANG", "PATH", "DO_NOT_TRACK"])
        let environment = AIService.environment(proxies: [
            "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 8080, "HTTPEnable": 0, "HTTPProxy": "x",
            "HTTPPort": 1, "ExceptionsList": ["*.local", "example.com"],
        ])
        #expect(environment["HTTPS_PROXY"] == "http://10.0.0.1:8080" && environment["HTTP_PROXY"] == nil)
        #expect(environment["NO_PROXY"] == "localhost,127.0.0.1,::1,.local,example.com")
    }

    @Test func `is only for callers with the right, while it is turned on`() async throws {
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-ai-\(UUID().uuidString)")))
        let access = AccessControl(storage: MemoryStorage())
        let audit = AuditLog(folder: folder.url.appending(path: "Audit"))
        let router = RemoteRouter(access: access, audit: audit)
        let runtime = BunRuntime(
            release: .init(version: "1", url: URL(filePath: "/no/such/file"), sha256: "", size: 1, team: nil),
            folder: folder.url.appending(path: "Runtime"),
        )
        let module = AIModule(settings: settings, runtime: runtime, service: service)
        module.register(with: router, settings: settings)
        let token = access.grant([.ai], toPlugin: "Asker")

        func send(_ token: String?, timeout: Double? = nil, _ text: String = "secret") async throws {
            let command = AIStreamCommand(request: #"{"model":"a/b","context":"\#(text)"}"#, timeout: timeout)
            let request = try WireFormat.encoder().encode(RequestEnvelope(command, token: token))
            _ = try await WireFormat.decoder()
                .decode(ResponseEnvelope<Acknowledgement>.self, from: router.respond(to: request)).get()
        }
        await #expect { try await send(nil) } throws: { ($0 as? RemoteError)?.code == .notAllowed }
        await #expect { try await send(token) } throws: { ($0 as? RemoteError)?.code == .failed }
        #expect(!service.isRunning)
        settings[.usesAI] = true
        try await send(token)
        await #expect { try await send(token, timeout: 0.2, "hang") } throws: { ($0 as? RemoteError)?.code == .failed }
        access.withdraw(token)
        await #expect { try await send(token) } throws: { ($0 as? RemoteError)?.code == .notAllowed }

        audit.load()
        #expect(audit.entries.map(\.credential) == [.none, .plugin, .plugin, .plugin, .invalid])
        #expect(audit.entries[2].tokenName == "Asker" && audit.entries[2].detail == "a/b")
        #expect(try !String(decoding: WireFormat.encoder().encode(audit.entries), as: UTF8.self).contains("secret"))
        // `foo config` must not be able to turn it on.
        #expect(settings.registeredNames == ["ai.model"])
        await module.stop()
    }
}

struct BunRuntimeTests {
    private let folder: TemporaryFolder
    private let archive: URL

    init() async throws {
        folder = try TemporaryFolder()
        archive = folder.url.appending(path: "bun.zip")
        let source = folder.url.appending(path: "bun-test")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let program = source.appending(path: "bun")
        try Data("#!/bin/sh\n".utf8).write(to: program)
        chmod(program.path(percentEncoded: false), 0o755)
        let process = try SidecarProcess(.init(
            executable: "/usr/bin/ditto", arguments: ["-ck", "--keepParent", source.path, archive.path],
            folder: folder.url, output: folder.url.appending(path: "log"),
        ))
        try #require(await process.waitForExit() == .status(0))
    }

    private func runtime(_ version: String, sha256: String? = nil, team: String? = nil) async throws -> BunRuntime {
        let hash = try await BunRuntime.hash(of: archive)
        return BunRuntime(
            release: .init(version: version, url: archive, sha256: sha256 ?? hash, size: 1, team: team),
            folder: folder.url.appending(path: "Runtime"),
        )
    }

    private var installed: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "Runtime").path).sorted()
        }
    }

    @Test func `keeps only the version that it needs`() async throws {
        let first = try await runtime("1")
        #expect(first.state == .missing)
        async let one = first.executable(), two = first.executable()
        let paths = try await [one, two]
        #expect(paths[0] == paths[1] && FileManager.default.isExecutableFile(atPath: paths[0]))
        #expect(first.state == .ready)
        let again = try await runtime("1")
        #expect(again.state == .ready)

        let second = try await runtime("2")
        #expect(second.state == .missing)
        _ = try await second.executable()
        #expect(try installed == ["bun-2"])
    }

    @Test func `refuses another file`() async throws {
        let runtime = try await runtime("1", sha256: String(repeating: "0", count: 64))
        await #expect(throws: FooError.self) { try await runtime.executable() }
        guard case .failed = runtime.state else { return #expect(Bool(false)) }
        #expect(try installed.isEmpty)
    }

    /// Any program of the user can write to the folder.
    @Test func `refuses A program of somebody else`() async throws {
        await #expect(throws: FooError.self) { try await runtime("1", team: "7FRXF46ZSN").executable() }
        #expect(try installed.isEmpty)
    }
}
