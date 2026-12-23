@testable import FooProtocol
import Foundation
import Synchronization
import Testing

private struct Echo: RemoteCommand {
    typealias Response = String
    static let name = "echo"
    let text: String
    var scope: CommandScope? {
        nil
    }
}

struct SocketTests {
    /// Socket paths have a limit of about a hundred characters.
    private func makeURL() -> URL {
        URL(filePath: "/tmp/foo-test-\(UUID().uuidString.prefix(8))/foo.sock")
    }

    private func withServer(
        _ handler: @escaping SocketServer.Handler, _ body: (SocketClient, URL) async throws -> Void,
    ) async throws {
        let url = makeURL()
        let server = SocketServer(url: url, handler: handler)
        try server.start()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        try await body(SocketClient(url: url), url)
    }

    @Test func `answers requests`() async throws {
        try await withServer { data in
            let request = try! WireFormat.decoder().decode(RequestEnvelope<Echo>.self, from: data)
            return try! WireFormat.encoder().encode(ResponseEnvelope(result: request.payload.text.uppercased()))
        } _: { client, _ in
            #expect(client.isReachable)
            let answer = try client.send(Echo(text: "hello 你好"))
            #expect(answer == "HELLO 你好")
        }
    }

    @Test func `passes errors on`() async throws {
        try await withServer { _ in
            try! WireFormat.encoder().encode(ResponseEnvelope<String>(error: RemoteError(.cancelled, "No")))
        } _: { client, _ in
            #expect { try client.send(Echo(text: "")) } throws: { ($0 as? RemoteError)?.exitStatus == 3 }
        }
    }

    @Test func `only the user can reach the socket`() async throws {
        try await withServer { $0 } _: { _, url in
            let folder = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
            #expect(folder[.posixPermissions] as? Int == 0o700)
        }
    }

    @Test func `reports A missing server`() {
        let client = SocketClient(url: makeURL())
        #expect(!client.isReachable)
        #expect { try client.send(Echo(text: "")) } throws: { ($0 as? RemoteError)?.exitStatus == 5 }
    }

    @Test func `replaces A stale socket file`() throws {
        let url = makeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let server = SocketServer(url: url) { $0 }
        try server.start()
        defer { server.stop() }
        #expect(SocketClient(url: url).isReachable)
    }

    /// Ctrl-C in the terminal has to end a selection in the app.
    @Test func `cancels the handler when the client leaves`() async throws {
        let wasCancelled = Mutex(false)
        try await withServer { _ in
            try? await Task.sleep(for: .seconds(20))
            wasCancelled.withLock { $0 = Task.isCancelled }
            return Data()
        } _: { _, url in
            let descriptor = try UnixSocketProbe.connect(to: url)
            try Frame.write(Data("{}".utf8), to: descriptor)
            try await Task.sleep(for: .milliseconds(100))
            close(descriptor)
            for _ in 0 ..< 50 where !(wasCancelled.withLock { $0 }) {
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        let result = wasCancelled.withLock { $0 }
        #expect(result)
    }
}

private enum UnixSocketProbe {
    static func connect(to url: URL) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: url.path.utf8) }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(status == 0)
        return descriptor
    }
}
