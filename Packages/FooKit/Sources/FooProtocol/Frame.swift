import Foundation

/// Length-prefixed messages over a file descriptor.
public enum Frame {
    public static let maximumLength = 16 * 1024 * 1024

    public enum Failure: Error, Equatable {
        case closed
        case tooLarge(Int)
        case system(Int32)
    }

    public static func encode(_ body: Data) throws(Failure) -> Data {
        guard body.count <= maximumLength else { throw .tooLarge(body.count) }
        var data = Data(capacity: body.count + 4)
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(body)
        return data
    }

    public static func write(_ body: Data, to descriptor: Int32) throws(Failure) {
        let data = try encode(body)
        var offset = 0
        while offset < data.count {
            let written = data
                .withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + offset, data.count - offset) }
            if written > 0 {
                offset += written
            } else if errno != EINTR {
                throw .system(errno)
            }
        }
    }

    public static func read(from descriptor: Int32) throws(Failure) -> Data {
        let header = try readExactly(4, from: descriptor)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length <= maximumLength else { throw .tooLarge(length) }
        return try readExactly(length, from: descriptor)
    }

    private static func readExactly(_ count: Int, from descriptor: Int32) throws(Failure) -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let received = data.withUnsafeMutableBytes { Darwin.read(
                descriptor,
                $0.baseAddress! + offset,
                count - offset,
            ) }
            if received > 0 {
                offset += received
            } else if received == 0 {
                throw .closed
            } else if errno != EINTR {
                throw .system(errno)
            }
        }
        return data
    }
}
