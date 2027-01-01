@testable import FooCore
import FooProtocol
import Foundation
import Testing

struct AccessControlTests {
    private let storage = MemoryStorage()

    private func open(_ access: AccessControl) -> [APIModule] {
        APIModule.allCases.filter { (try? access.check($0, for: .commandLine(nil))) != nil }
    }

    @Test func `sensitive modules are closed at first`() {
        let access = AccessControl(storage: storage)
        #expect(open(access) == [.preview, .speech, .ui, .plugin, .app])
        #expect(access.modules(for: .commandLine(nil)) == APIModule.defaults)
    }

    @Test func `remembers each switch`() throws {
        let access = AccessControl(storage: storage)
        try access.set(.screenshot, isAllowed: true)
        try access.set(.app, isAllowed: false)
        #expect(open(access) == [.screenshot, .preview, .speech, .ui, .plugin])
        #expect(open(AccessControl(storage: storage)) == [.screenshot, .preview, .speech, .ui, .plugin])
    }

    @Test func `keeps modules of A newer version`() throws {
        storage.data = Data(#"{"allowed":["ui","tool.teleport"]}"#.utf8)
        let access = AccessControl(storage: storage)
        #expect(open(access) == [.ui])
        try access.set(.ui, isAllowed: false)
        try access.set(.recording, isAllowed: true)
        let stored = try String(decoding: #require(storage.data), as: UTF8.self)
        #expect(stored.contains("tool.teleport") && stored.contains("tool.recording") && !stored.contains("\"ui\""))
    }

    @Test func `nobody may do anything while the policy is unreadable`() throws {
        try AccessControl(storage: storage).set(.screenshot, isAllowed: true)
        storage.failure = .failed("locked")
        let access = AccessControl(storage: storage)
        #expect(access.problem == "locked")
        #expect(open(access).isEmpty && access.modules(for: .commandLine(nil)).isEmpty)
        // Saving now would lose what the user has chosen.
        #expect(throws: FooError.self) { try access.set(.ui, isAllowed: false) }
        // It works again as soon as the keychain does.
        storage.failure = nil
        #expect(open(access).contains(.screenshot))
        #expect(access.problem == nil)
    }

    /// The switches are for programs that nobody has asked about.
    @Test func `plugins have rights of their own`() {
        storage.failure = .failed("locked")
        let access = AccessControl(storage: storage)
        let plugin = RemoteCaller.plugin(.init(id: "a", name: "A", modules: [.screenshot]))
        #expect(access.modules(for: plugin) == [.screenshot])
        #expect(throws: Never.self) { try access.check(.screenshot, for: plugin) }
        #expect { try access.check(.ui, for: plugin) } throws: { ($0 as? FooError)?.code == .notAllowed }
    }

    @Test func `can start again`() throws {
        storage.data = Data("nonsense".utf8)
        let access = AccessControl(storage: storage)
        #expect(open(access).isEmpty)
        try access.reset()
        #expect(open(access) == [.preview, .speech, .ui, .plugin, .app])
    }
}

struct RemoteRouterTests {
    private let access = AccessControl(storage: MemoryStorage())
    private let folder = FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)")

    @Test func `runs only what is open`() async throws {
        let audit = AuditLog(folder: folder)
        defer { audit.clear(); try? FileManager.default.removeItem(at: folder) }
        audit.load()
        let router = RemoteRouter(access: access, audit: audit)
        var pinned: [String] = [], callers: [RemoteCaller] = []
        router.handle(PinCommand.self) { command in
            pinned.append(command.path)
            return Acknowledgement()
        }
        router.handle(ShowPanelCommand.self) { _, caller in
            callers.append(caller)
            return Acknowledgement()
        }
        let caller = RemoteCaller.commandLine(.init(name: "tests", executable: "/x/tests", processID: 1))
        await #expect { try await router.send(PinCommand(path: "/a.png"), from: caller) }
            throws: { ($0 as? RemoteError)?.code == .notAllowed }
        #expect(pinned.isEmpty)
        try access.set(.screenshot, isAllowed: true)
        _ = try await router.send(PinCommand(path: "/b.png"), from: caller)
        _ = try await router.send(ShowPanelCommand(), from: caller)
        #expect(pinned == ["/b.png"] && callers == [caller])

        #expect(audit.entries.map(\.command) == ["tool.screenshot.pin", "tool.screenshot.pin", "app.panel"])
        #expect(audit.entries.map(\.error) == [.notAllowed, nil, nil])
        #expect(audit.entries.first?.detail == "/a.png")
        #expect(audit.entries.first?.caller?.name == "tests")
    }

    @Test func `status works when everything is closed`() async throws {
        for module in APIModule.allCases {
            try access.set(module, isAllowed: false)
        }
        let audit = AuditLog(folder: folder), router = RemoteRouter(access: access, audit: audit)
        audit.load()
        router.handle(StatusCommand.self) { [access] _, caller in
            .init(
                version: "1", processID: 1, permissions: [:], recording: .init(state: .idle, duration: 0),
                modules: access.modules(for: caller).sorted(),
            )
        }
        #expect(try await router.send(StatusCommand()).modules.isEmpty)
        #expect(audit.entries.isEmpty)
    }

    @Test func `refuses what it does not understand`() async throws {
        let audit = AuditLog(folder: folder), router = RemoteRouter(access: access, audit: audit)
        defer { try? FileManager.default.removeItem(at: folder) }
        router.handle(OpenSettingsCommand.self) { _ in Acknowledgement() }
        router.handle(PinCommand.self) { _ in Acknowledgement() }
        func code(_ request: String) async throws -> RemoteError.Code? {
            guard case let .failure(error) = try await Reply(frame: router.respond(toSocket: Data(request.utf8)))
            else { return nil }
            return error.code
        }
        #expect(try await code(#"{"command":"app.settings","version":2}"# + "\n{}") == nil)
        #expect(try await code(#"{"command":"app.settings","version":1}"# + "\n{}") == .invalidRequest)
        #expect(try await code(#"{"command":"app.nothing","version":2}"# + "\n{}") == .invalidRequest)
        #expect(try await code(#"{"command":"app.settings","version":2}"#) == .invalidRequest)
        #expect(try await code("nonsense") == .invalidRequest)
        // It says nothing about the mistake before the module is open.
        #expect(try await code(#"{"command":"tool.screenshot.pin","version":2}"# + "\n{}") == .notAllowed)
    }

    @Test func `never records questions and answers`() async throws {
        let audit = AuditLog(folder: folder)
        defer { audit.clear(); try? FileManager.default.removeItem(at: folder) }
        let router = RemoteRouter(access: access, audit: audit)
        router.handle(InputCommand.self) { _ in .init(text: "the answer") }
        let answer = try await router.send(InputCommand(question: Question("the question")))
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
            id: UUID(), date: date, command: command, detail: nil, caller: nil, plugin: nil, error: nil, duration: 0.5,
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
