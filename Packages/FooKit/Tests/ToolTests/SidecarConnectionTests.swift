@testable import FooCore
import FooProtocol
import Foundation
import Testing

/// The other side of a connection, line by line.
@MainActor
private final class Peer {
    private let toFoo = Pipe(), fromFoo = Pipe()
    private var received = Data()

    var channel: SidecarProcess.Channel {
        .init(input: fromFoo.fileHandleForWriting, output: toFoo.fileHandleForReading)
    }

    func send(_ line: String) throws {
        try toFoo.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Nil after five seconds.
    func next() async throws -> String? {
        let handle = fromFoo.fileHandleForReading
        _ = fcntl(handle.fileDescriptor, F_SETFL, O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 4096)
        for _ in 0 ..< 500 {
            if let end = received.firstIndex(of: 10) {
                defer { received = Data(received[(end + 1)...]) }
                return String(decoding: received[..<end], as: UTF8.self)
            }
            let count = read(handle.fileDescriptor, &buffer, buffer.count)
            if count > 0 { received += buffer[..<count] } else { try await Task.sleep(for: .milliseconds(10)) }
        }
        return nil
    }

    func end() throws {
        try toFoo.fileHandleForWriting.close()
    }
}

struct SidecarConnectionTests {
    private nonisolated struct Greeting: Codable, Equatable {
        let name: String
    }

    private let peer = Peer()

    private func connect(_ handler: @escaping SidecarConnection.Handler = { _, _, _ in Data("null".utf8) })
        -> SidecarConnection {
        SidecarConnection(peer.channel, ended: .failed("ended"), handler: handler)
    }

    @Test func `answers requests in their order`() async throws {
        var names: [String] = []
        let connection = connect { method, line, _ in
            guard method == "greet" else { throw FooError.invalid("unknown") }
            try names.append(SidecarConnection.parameters(Greeting.self, in: line).name)
            return try SidecarConnection.json(Greeting(name: "Foo"))
        }
        defer { connection.close() }
        for id in 1 ... 3 {
            try peer.send(#"{"id":\#(id),"method":"greet","params":{"name":"\#(id)"}}"#)
        }
        for id in 1 ... 3 {
            #expect(try await peer.next() == #"{"id":\#(id),"result":{"name":"Foo"}}"#)
        }
        #expect(names == ["1", "2", "3"])
        try peer.send(#"{"id":4,"method":"nonsense"}"#)
        let refusal = try #require(await peer.next())
        #expect(refusal.contains(#""code":"invalidRequest""#) && refusal.contains(#""id":4"#))
    }

    @Test func `sends events and ends A request that the other side cancels`() async throws {
        var wasCancelled = false
        let connection = connect { _, _, emit in
            try await emit("one")
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                wasCancelled = Task.isCancelled
                throw error
            }
            return Data("null".utf8)
        }
        defer { connection.close() }
        try peer.send(#"{"id":7,"method":"wait"}"#)
        let event = try #require(await peer.next())
        #expect(event.contains(#""event":"one""#) && event.contains(#""id":7"#))
        try peer.send(#"{"cancel":7}"#)
        #expect(try await peer.next()?.contains(#""code":"cancelled""#) == true)
        #expect(wasCancelled)
    }

    @Test func `both sides count their own requests`() async throws {
        let connection = connect { _, _, _ in Data("1".utf8) }
        defer { connection.close() }
        let answer = Task { try await connection.request("ask", Greeting(name: "a")) as Greeting }
        #expect(try await peer.next()?.contains(#""method":"ask""#) == true)
        try peer.send(#"{"id":1,"method":"mine"}"#)
        #expect(try await peer.next() == #"{"id":1,"result":1}"#)
        try peer.send(#"{"id":1,"result":{"name":"b"}}"#)
        #expect(try await answer.value == Greeting(name: "b"))
    }

    @Test func `fails what is open when the other side has gone`() async throws {
        let connection = connect()
        let answer = Task { try await connection.request("ask", Greeting(name: "a")) as Greeting }
        _ = try await peer.next()
        try peer.end()
        await #expect(throws: FooError.self) { try await answer.value }
        await #expect(throws: FooError.self) { let _: Greeting = try await connection.request("ask", 1) }
    }
}
