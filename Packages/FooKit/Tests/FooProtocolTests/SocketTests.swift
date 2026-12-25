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

private struct Count: StreamingCommand {
    typealias Response = String
    typealias Event = Int
    static let name = "count"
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
        try await withServer { data, _ in
            let request = try! WireFormat.decoder().decode(RequestEnvelope<Echo>.self, from: data)
            return try! WireFormat.encoder().encode(ResponseEnvelope(result: request.payload.text.uppercased()))
        } _: { client, _ in
            #expect(client.isReachable)
            let answer = try client.send(Echo(text: "hello 你好"))
            #expect(answer == "HELLO 你好")
        }
    }

    @Test func `passes errors on`() async throws {
        try await withServer { _, _ in
            try! WireFormat.encoder().encode(ResponseEnvelope<String>(error: RemoteError(.cancelled, "No")))
        } _: { client, _ in
            #expect { try client.send(Echo(text: "")) } throws: { ($0 as? RemoteError)?.exitStatus == 3 }
        }
    }

    @Test func `only the user can reach the socket`() async throws {
        try await withServer { data, _ in data } _: { _, url in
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
        let server = SocketServer(url: url) { data, _ in data }
        try server.start()
        defer { server.stop() }
        #expect(SocketClient(url: url).isReachable)
    }

    @Test func `sends events before the response`() async throws {
        try await withServer { _, send in
            for number in 1 ... 3 {
                try? await send(WireFormat.encoder().encode(StreamEnvelope<Int, String>(event: number)))
            }
            return try! WireFormat.encoder().encode(ResponseEnvelope(result: "done"))
        } _: { client, _ in
            var numbers: [Int] = []
            let answer = try client.send(Count()) { numbers.append($0) }
            #expect(answer == "done")
            #expect(numbers == [1, 2, 3])
        }
    }

    @Test func `A stream can fail after some events`() async throws {
        try await withServer { _, send in
            try? await send(WireFormat.encoder().encode(StreamEnvelope<Int, String>(event: 1)))
            return try! WireFormat.encoder().encode(ResponseEnvelope<String>(error: RemoteError(.failed, "No")))
        } _: { client, _ in
            var numbers: [Int] = []
            let answer = Result { try client.send(Count()) { numbers.append($0) } }
            #expect { try answer.get() } throws: { $0 as? RemoteError == RemoteError(.failed, "No") }
            #expect(numbers == [1])
        }
    }

    /// Ctrl-C in the terminal has to end a selection in the app.
    @Test func `cancels the handler when the client leaves`() async throws {
        let wasCancelled = Mutex(false)
        try await withServer { _, _ in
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
