@testable import FooCore
import FooProtocol
import Foundation
import Synchronization
import Testing

private struct Count: StreamingCommand, Codable {
    typealias Response = Acknowledgement
    static let module = APIModule.ai
    static let action = "count"
    let events: Int
    let fails: Bool
}

private struct Wait: RemoteCommand, Codable {
    typealias Response = Acknowledgement
    static let module = APIModule.ai
    static let action = "wait"
}

@MainActor
struct PluginAPITests {
    private final class Events {
        var isWaiting = false
        var wasCancelled = false
    }

    private let audit = AuditLog(folder: FileManager.default.temporaryDirectory
        .appending(path: "foo-api-\(UUID().uuidString)"))
    private let router: RemoteRouter
    private let api: PluginAPI
    private let events = Events()

    init() {
        router = RemoteRouter(access: AccessControl(storage: MemoryStorage()), audit: audit)
        router.handle(InputCommand.self) { command in
            if command.question.message == "cancel" { throw FooError.cancelled }
            return .init(text: "\(command.question.message)!")
        }
        router.handle(ShowPanelCommand.self) { _ in Acknowledgement() }
        router.handle(HistoryCommand<ScreenshotAPI>.self) { _ in [] }
        router.handle(Count.self) { command, emit in
            for number in 0 ..< command.events {
                try await emit(Data(#"{"number":\#(number)}"#.utf8))
            }
            if command.fails { throw FooError.failed("No") }
            return Acknowledgement()
        }
        router.handle(Wait.self) { [events] _ in
            events.isWaiting = true
            try? await Task.sleep(for: .seconds(20))
            events.wasCancelled = Task.isCancelled
            return Acknowledgement()
        }
        api = PluginAPI(router: router)
    }

    private func call(_ name: String, _ body: String = "{}", for modules: Set<APIModule> = [.ui, .ai]) async throws
        -> String {
        let lines = Mutex<[String]>([])
        let answer = try await api.respond(
            to: name, Data(body.utf8), for: modules, ofPlugin: "a", name: "A",
        ) { line in lines.withLock { $0.append(String(decoding: line, as: UTF8.self)) } }
        return (lines.withLock(\.self) + [String(decoding: answer, as: UTF8.self)]).joined(separator: "\n")
    }

    /// The status and the text that a page gets.
    private func fetch(
        _ access: PluginAPI.PageAccess, _ path: String, _ body: String = "", method: String = "POST",
        authorization: String? = nil,
    ) async -> (status: Int, text: String) {
        let answer = await api.respond(
            to: path, method: method, authorization: authorization ?? "Bearer \(access.token)", Data(body.utf8),
            with: access,
        ) { _ in }
        return (answer.status, String(decoding: answer.body, as: UTF8.self))
    }

    private func clean() {
        audit.clear()
        try? FileManager.default.removeItem(at: audit.folder)
    }

    @Test func `answers A program and records the plugin`() async throws {
        defer { clean() }
        audit.load()
        #expect(try await call("ui.input", #"{"message":"你好"}"#) == #"{"text":"你好!"}"#)
        #expect(audit.entries.map(\.command) == ["ui.input"] && audit.entries.map(\.plugin) == ["A"])
        for (name, body, code) in [
            ("ui.input", #"{"message":"cancel"}"#, RemoteError.Code.cancelled), ("ui.input", "{}", .invalidRequest),
            ("nothing", "{}", .invalidRequest), ("app.panel", "{}", .notAllowed),
        ] {
            await #expect { try await call(name, body) } throws: { RemoteError($0).code == code }
        }
        #expect(try await call("app.panel", for: [.app]) == "{}")
    }

    @Test func `sends the events before the answer`() async throws {
        defer { clean() }
        #expect(try await call("ai.count", #"{"events":2,"fails":false}"#) == #"""
        {"number":0}
        {"number":1}
        {}
        """#)
        await #expect { try await call("ai.count", #"{"events":1,"fails":true}"#) }
            throws: { $0.localizedDescription == "No" }
    }

    @Test func `cancels the command when the plugin gives up`() async throws {
        defer { clean() }
        let task = Task { try await call("ai.wait") }
        for _ in 0 ..< 500 where !events.isWaiting {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(events.isWaiting)
        task.cancel()
        _ = await task.result
        #expect(events.wasCancelled)
    }

    @Test func `failures have A status for A page`() async {
        defer { clean() }
        let access = api.pageAccess(for: [.ui], ofPlugin: "a", name: "A")
        let cancelled = await fetch(access, "/ui/input", #"{"message":"cancel"}"#)
        #expect(cancelled.status == 409 && cancelled.text.contains(#"{"error":{"code":"cancelled","message":"#))
        for (path, body, status) in [
            ("/ui/input", "{", 400), ("/ui/input", "{}", 400), ("/ui/input", "", 400), ("/app/panel", "", 403),
            ("/nothing", "", 404), ("/ui.input", "{}", 404), ("ui/input", "{}", 404), ("", "", 404),
            ("/ui/input", String(repeating: "x", count: 17 * 1024 * 1024), 413),
        ] {
            let answer = await fetch(access, path, body)
            #expect(answer.status == status, "\(path) \(body.prefix(10))")
            #expect(answer.text.hasPrefix(#"{"error":{"code":""#))
        }
        #expect(await fetch(access, "/ui/input", method: "GET").status == 405)
    }

    @Test func `only the token of the page counts`() async {
        defer { clean() }
        let access = api.pageAccess(for: [.app], ofPlugin: "a", name: "A")
        let other = api.pageAccess(for: [.app], ofPlugin: "a", name: "A")
        #expect(await fetch(access, "/app/panel").status == 200)
        for header in ["", "Bearer", access.token, "Basic \(access.token)", "Bearer \(other.token)"] {
            #expect(await fetch(access, "/app/panel", authorization: header).status == 401)
        }
    }
}
