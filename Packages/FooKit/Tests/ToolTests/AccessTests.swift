@testable import FooCore
import FooProtocol
import Foundation
import Testing

private final class MemoryStorage: AccessStorage {
    var data: Data?
    var failure: FooError?

    func load() throws -> Data? {
        if let failure { throw failure }
        return data
    }

    func save(_ data: Data) throws {
        self.data = data
        failure = nil
    }
}

struct AccessControlTests {
    private let storage = MemoryStorage()

    private func allows(_ access: AccessControl, _ scope: CommandScope?, _ token: String? = nil) -> Bool {
        (try? access.check(scope, for: access.caller(withToken: token))) != nil
    }

    @Test func `without A token only questions are allowed`() {
        let access = AccessControl(storage: storage)
        for scope in CommandScope.allCases {
            #expect(allows(access, scope) == (scope == .ui))
            // An empty variable is the same as none.
            #expect(allows(access, scope, "") == (scope == .ui))
        }
        #expect(allows(access, nil))
    }

    @Test func `tokens are independent of each other`() throws {
        let access = AccessControl(storage: storage)
        let first = try access.addToken(name: "first", scopes: [.capture]).text
        let second = try access.addToken(name: "second", scopes: [.list, .writeConfig]).text
        #expect(first != second)
        #expect(first.hasPrefix("foo_") && first.count == 47)
        #expect(allows(access, .capture, first) && !allows(access, .list, first))
        #expect(allows(access, .list, second) && !allows(access, .capture, second))
        // A token replaces what is allowed without one.
        #expect(!allows(access, .ui, first))
        try access.setScopesWithoutToken([])
        #expect(!allows(access, .ui))
        #expect(allows(access, .capture, first))
    }

    @Test func `A revoked token is worth less than none`() throws {
        let access = AccessControl(storage: storage)
        let text = try access.addToken(name: "a", scopes: [.ui]).text
        try access.revokeToken(#require(access.policy.tokens.first).id)
        #expect(access.caller(withToken: text) == .invalid)
        #expect(!allows(access, .ui, text) && !allows(access, nil, text))
        #expect(allows(access, .ui))
    }

    @Test func `survives A restart`() throws {
        let access = AccessControl(storage: storage)
        let text = try access.addToken(name: "a", scopes: [.capture]).text
        let id = try #require(access.policy.tokens.first).id
        try access.updateToken(id, name: "b", scopes: [.readConfig])
        let restarted = AccessControl(storage: storage)
        #expect(restarted.policy.tokens.map(\.name) == ["b"])
        // The settings can show it again.
        #expect(restarted.policy.tokens.map(\.text) == [text])
        #expect(allows(restarted, .readConfig, text) && !allows(restarted, .capture, text))
    }

    @Test func `keeps scopes of A newer version`() throws {
        storage.data = Data(#"{"tokens":[],"allowedWithoutToken":["ui","teleport"]}"#.utf8)
        let access = AccessControl(storage: storage)
        #expect(access.policy.scopesWithoutToken == [.ui])
        try access.setScopesWithoutToken([.list])
        let stored = try String(decoding: #require(storage.data), as: UTF8.self)
        #expect(stored.contains("teleport") && stored.contains("list") && !stored.contains("\"ui\""))
    }

    @Test func `nobody may do anything while the policy is unreadable`() throws {
        let text = try AccessControl(storage: storage).addToken(name: "a", scopes: [.capture]).text
        storage.failure = .failed("locked")
        let access = AccessControl(storage: storage)
        #expect(access.problem == "locked")
        #expect(!allows(access, .ui) && !allows(access, nil) && !allows(access, .capture, text))
        #expect(access.scopes(of: .withoutToken) == [])
        // Saving now would lose the token.
        #expect(throws: FooError.self) { try access.setScopesWithoutToken([]) }
        // It works again as soon as the keychain does.
        storage.failure = nil
        #expect(allows(access, .capture, text))
        #expect(access.problem == nil)
    }

    @Test func `can start again`() throws {
        storage.data = Data("nonsense".utf8)
        let access = AccessControl(storage: storage)
        #expect(!allows(access, .ui))
        try access.reset()
        #expect(allows(access, .ui) && !allows(access, .capture))
    }
}

struct RemoteRouterTests {
    private let access = AccessControl(storage: MemoryStorage())
    private let folder = FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)")

    private func send<Command: RemoteCommand>(
        _ command: Command, to router: RemoteRouter, token: String? = nil,
    ) async throws -> Command.Response {
        let caller = CallerInfo(name: "tests", executable: "/x/tests", processID: 1)
        let request = try WireFormat.encoder().encode(RequestEnvelope(command, token: token, caller: caller))
        return try await WireFormat.decoder()
            .decode(ResponseEnvelope<Command.Response>.self, from: router.respond(to: request)).get()
    }

    @Test func `runs only what is allowed`() async throws {
        let audit = AuditLog(folder: folder)
        defer { audit.clear(); try? FileManager.default.removeItem(at: folder) }
        audit.load()
        let router = RemoteRouter(access: access, audit: audit)
        var pinned: [String] = [], names: [String?] = []
        router.handle(PinCommand.self) { command in
            pinned.append(command.path)
            return Acknowledgement()
        }
        router.handle(HistoryCommand.self) { _, access in
            names.append(access.tokenName)
            #expect(access.scopes == [.pin, .history])
            return []
        }
        let token = try access.addToken(name: "Script", scopes: [.pin, .history]).text

        for wrong in [nil, "foo_wrong"] {
            await #expect { try await send(PinCommand(path: "/a.png"), to: router, token: wrong) }
                throws: { ($0 as? RemoteError)?.code == .notAllowed }
        }
        #expect(pinned.isEmpty)
        _ = try await send(PinCommand(path: "/b.png"), to: router, token: token)
        _ = try await send(HistoryCommand(limit: 1), to: router, token: token)
        #expect(pinned == ["/b.png"])
        #expect(names == ["Script"])

        #expect(audit.entries.map(\.command) == ["pin", "pin", "pin", "history"])
        #expect(audit.entries.map(\.credential) == [.none, .invalid, .token, .token])
        #expect(audit.entries.map(\.error) == [.notAllowed, .notAllowed, nil, nil])
        #expect(audit.entries.map(\.tokenName) == [nil, nil, "Script", "Script"])
        #expect(audit.entries.first?.detail == "/a.png")
        #expect(audit.entries.first?.caller?.name == "tests")
        #expect(audit.lastUses.keys.map(\.self) == access.policy.tokens.map(\.id))
    }

    @Test func `never records questions and answers`() async throws {
        let audit = AuditLog(folder: folder)
        defer { audit.clear(); try? FileManager.default.removeItem(at: folder) }
        let router = RemoteRouter(access: access, audit: audit)
        router.handle(InputCommand.self) { _ in .init(text: "the answer") }
        let answer = try await send(InputCommand(question: Question("the question")), to: router)
        #expect(answer.text == "the answer")
        let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("ui.input") && !text.contains("the "))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }
}

struct AuditLogTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)")

    private func entry(_ command: String, daysAgo: Double = 0) -> AuditEntry {
        // Dates are stored in whole seconds.
        let date = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - daysAgo * 86400).rounded(.down))
        return AuditEntry(
            id: UUID(), date: date, command: command, detail: nil, credential: .none, tokenID: nil, tokenName: nil,
            caller: nil, error: nil, duration: 0.5,
        )
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .sorted { $0.path < $1.path }
    }

    @Test func `keeps the order and the limit`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let entries = [entry("a", daysAgo: 2), entry("b", daysAgo: 1), entry("c"), entry("d")]
        let log = AuditLog(folder: folder)
        entries.forEach(log.record)
        #expect(log.entries.isEmpty)
        log.load()
        #expect(log.entries == entries)
        #expect(try files().count == 3)
        let short = AuditLog(folder: folder, limit: 3)
        short.load()
        #expect(short.entries.map(\.command) == ["b", "c", "d"])
        short.record(entry("e"))
        #expect(short.entries.map(\.command) == ["c", "d", "e"])
    }

    @Test func `forgets old days and skips broken lines`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        AuditLog(folder: folder).record(entry("old", daysAgo: 40))
        #expect(try files().count == 1)
        AuditLog(folder: folder).record(entry("new"))
        let file = try #require(files().first)
        #expect(try files().count == 1)
        let line = try String(contentsOf: file, encoding: .utf8)
        try Data(("{\"id\":\n" + line).utf8).write(to: file)
        let log = AuditLog(folder: folder)
        log.load()
        #expect(log.entries.map(\.command) == ["new"])
        log.clear()
        #expect(try files().isEmpty)
        log.record(entry("next"))
        #expect(try files().count == 1)
    }
}
