import Darwin
@testable import FooProtocol
import Foundation
import Testing

struct FrameTests {
    private func roundTrip(_ body: Data) throws -> Data {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { ends.forEach { close($0) } }
        // A large body does not fit in the socket buffer, so read in parallel.
        let writer = ends[0]
        DispatchQueue.global().async { try? Frame.write(body, to: writer) }
        return try Frame.read(from: ends[1])
    }

    @Test(arguments: [0, 1, 300, 1_000_000]) func `keeps the body`(count: Int) throws {
        let body = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0) })
        let result = try roundTrip(body)
        #expect(result == body)
    }

    @Test func `rejects an impossible length`() {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { ends.forEach { close($0) } }
        let header: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF]
        #expect(write(ends[0], header, 4) == 4)
        #expect(throws: Frame.Failure.self) { try Frame.read(from: ends[1]) }
    }

    @Test func `reports A closed connection`() {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { close(ends[1]) }
        #expect(write(ends[0], [0, 0, 0, 9, 1] as [UInt8], 5) == 5)
        close(ends[0])
        #expect(throws: Frame.Failure.self) { try Frame.read(from: ends[1]) }
    }
}
