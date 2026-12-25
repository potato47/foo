import Darwin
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

    private func grant(_ modules: Set<APIModule> = [.ui, .ai]) async throws -> PluginAPI.Access {
        try await api.grant(modules, toPlugin: "a", name: "A")
    }

    private func call(
        _ access: PluginAPI.Access, _ path: String, _ body: String = "", method: String = "POST",
        headers: [String: String] = [:],
    ) async throws -> (status: Int, text: String) {
        var request = try URLRequest(url: #require(URL(string: access.url + path)))
        request.httpMethod = method
        if method != "GET" { request.httpBody = Data(body.utf8) }
        request.setValue("Bearer \(access.token)", forHTTPHeaderField: "Authorization")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return try (#require(response as? HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
    }

    /// Sends exactly this and returns everything that comes back.
    @concurrent private nonisolated func raw(_ access: PluginAPI.Access, _ request: String) async throws -> String {
        let descriptor = try Self.connect(access)
        defer { close(descriptor) }
        _ = request.utf8CString.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count - 1) }
        var answer = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            guard count > 0 else { return String(decoding: answer, as: UTF8.self) }
            answer += buffer[..<count]
        }
    }

    private nonisolated static func connect(_ access: PluginAPI.Access, to host: String = "127.0.0.1") throws -> Int32 {
        let port = try UInt16(#require(URL(string: access.url)?.port))
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if status != 0 {
            close(descriptor)
            throw POSIXError(.ECONNREFUSED)
        }
        return descriptor
    }

    private func clean() {
        audit.clear()
        try? FileManager.default.removeItem(at: audit.folder)
    }

    @Test func `answers with JSON and records the plugin`() async throws {
        defer { clean() }
        audit.load()
        let access = try await grant()
        #expect(access.url.hasPrefix("http://127.0.0.1:") && access.url.hasSuffix("/v1"))
        let answer = try await call(access, "/ui/input", #"{"message":"你好"}"#)
        #expect(answer == (200, #"{"text":"你好!"}"#))
        #expect(audit.entries.map(\.command) == ["ui.input"] && audit.entries.map(\.plugin) == ["A"])
        api.withdraw(access.token)
    }

    @Test func `failures have A status and A code`() async throws {
        defer { clean() }
        let access = try await grant()
        let cancelled = try await call(access, "/ui/input", #"{"message":"cancel"}"#)
        #expect(cancelled.status == 409 && cancelled.text.contains(#"{"error":{"code":"cancelled","message":"#))
        for (path, body, status) in [
            ("/ui/input", "{", 400), ("/ui/input", "{}", 400), ("/ui/input", "", 400),
            ("/app/panel", "", 403), ("/tool/screenshot/history", "", 403),
            ("/nothing", "", 404), ("/ui.input", "{}", 404), ("/ui/input?a=b", "{}", 404), ("", "", 404),
        ] {
            let answer = try await call(access, path, body)
            #expect(answer.status == status, "\(path) \(body)")
            #expect(answer.text.hasPrefix(#"{"error":{"code":""#))
        }
        #expect(try await call(access, "/ui/input", method: "GET").status == 405)
        api.withdraw(access.token)
    }

    @Test func `only the token of A running plugin counts`() async throws {
        defer { clean() }
        let first = try await grant([.app]), second = try await grant([.ui])
        #expect(first.token != second.token && first.url == second.url)
        #expect(try await call(first, "/app/panel").status == 200)
        #expect(try await call(second, "/app/panel").status == 403)
        for header in ["", "Bearer", "Bearer foo_wrong", first.token, "Basic \(first.token)"] {
            #expect(try await call(first, "/app/panel", headers: ["Authorization": header]).status == 401)
        }
        api.withdraw(first.token)
        #expect(try await call(first, "/app/panel").status == 401)
        #expect(try await call(second, "/ui/input", #"{"message":"a"}"#).status == 200)
        api.withdraw(second.token)
    }

    @Test func `websites cannot call it`() async throws {
        defer { clean() }
        let access = try await grant([.app])
        for origin in ["https://example.com", "http://localhost:20000", "null"] {
            #expect(try await call(access, "/app/panel", headers: ["Origin": origin]).status == 403)
        }
        let preflight = try await raw(access, "OPTIONS /v1/app/panel HTTP/1.1\r\nOrigin: https://a.b\r\n\r\n")
        #expect(preflight.hasPrefix("HTTP/1.1 403") && !preflight.contains("Access-Control"))
        api.withdraw(access.token)
    }

    @Test func `listens only while A plugin needs it, and only on this Mac`() async throws {
        defer { clean() }
        let access = try await grant()
        let descriptor = try Self.connect(access)
        close(descriptor)
        // Everything in 127.0.0.0/8 reaches a program that listens on all addresses.
        let name = Host.current().addresses.first { $0.contains(".") && !$0.hasPrefix("127.") }
        if let name { #expect(throws: POSIXError.self) { try Self.connect(access, to: name) } }
        api.withdraw(access.token)
        var isOpen = true
        for _ in 0 ..< 100 where isOpen {
            try await Task.sleep(for: .milliseconds(20))
            isOpen = (try? Self.connect(access)).map { close($0) } != nil
        }
        #expect(!isOpen)
        // It starts again for the next one.
        let next = try await grant([.app])
        #expect(try await call(next, "/app/panel").status == 200)
        api.withdraw(next.token)
    }

    @Test func `refuses what it cannot read`() async throws {
        defer { clean() }
        let access = try await grant([.app])
        let start = "POST /v1/app/panel HTTP/1.1\r\nAuthorization: Bearer \(access.token)\r\n"
        for (request, status) in [
            ("nonsense\r\n\r\n", 400), ("GET http://a.b/ HTTP/1.1\r\n\r\n", 400),
            (start + "Content-Length: 2\r\nContent-Length: 3\r\n\r\n{}", 400),
            (start + "Content-Length: -1\r\n\r\n", 400), (start + "Bad Name: 1\r\n\r\n", 400),
            (start + "Transfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n", 411),
            (start + "Content-Length: 99999999\r\n\r\n", 413),
            (start + "Content-Length: 99999999999999999999999\r\n\r\n", 413),
            (start + "X: \(String(repeating: "x", count: 20000))\r\n\r\n", 431),
            // The body does not matter without a token.
            ("POST /v1/app/panel HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n", 401),
            (start + "Content-Length: 2\r\nExpect: 100-continue\r\n\r\n{}", 100), (start + "\r\n", 200),
        ] {
            let answer = try await raw(access, request)
            #expect(answer.hasPrefix("HTTP/1.1 \(status) "), "\(request.prefix(150)): \(answer.prefix(100))")
        }
        #expect(try await call(access, "/app/panel", #"{"a":""# + String(repeating: "x", count: 5_000_000) + #""}"#)
            .status == 200)
        api.withdraw(access.token)
    }

    @Test func `sends events line by line`() async throws {
        defer { clean() }
        let access = try await grant()
        #expect(try await call(access, "/ai/count", #"{"events":2,"fails":false}"#)
            == (200, "{\"number\":0}\n{\"number\":1}\n"))
        // The status has already been sent.
        #expect(try await call(access, "/ai/count", #"{"events":1,"fails":true}"#)
            == (200, "{\"number\":0}\n{\"error\":{\"code\":\"failed\",\"message\":\"No\"}}\n"))
        #expect(try await call(access, "/ai/count", #"{"events":0,"fails":true}"#).status == 500)
        let long = try await call(access, "/ai/count", #"{"events":2000,"fails":false}"#)
        #expect(long.text.split(separator: "\n").count == 2000)
        api.withdraw(access.token)
    }

    @Test func `cancels the command when the plugin gives up`() async throws {
        defer { clean() }
        let access = try await grant()
        let task = Task { try await call(access, "/ai/wait") }
        for _ in 0 ..< 200 where !events.isWaiting {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(events.isWaiting)
        task.cancel()
        for _ in 0 ..< 200 where !events.wasCancelled {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(events.wasCancelled)
        api.withdraw(access.token)
    }

    @Test func `does not wait forever for A request`() async throws {
        let server = try await HTTPServer(
            timeout: .milliseconds(200), refuse: { .init(status: $0, body: Data()) }, check: { _ in nil },
        ) { _, _, _ in .init(status: 200, body: Data()) }
        let access = PluginAPI.Access(url: "http://127.0.0.1:\(server.port)", token: "")
        let start = ContinuousClock.now
        #expect(try await raw(access, "POST / HTTP/1.1\r\n") == "")
        #expect(start.duration(to: .now) < .seconds(5))
        server.stop()
    }
}
