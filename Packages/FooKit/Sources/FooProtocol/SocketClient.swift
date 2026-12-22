import Foundation

/// Sends one request and waits for its answer.
public struct SocketClient: Sendable {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func send<Command: RemoteCommand>(_ command: Command) throws -> Command.Response {
        let descriptor = try connect()
        defer { close(descriptor) }
        do {
            try Frame.write(WireFormat.encoder().encode(RequestEnvelope(command)), to: descriptor)
            let data = try Frame.read(from: descriptor)
            return try WireFormat.decoder().decode(ResponseEnvelope<Command.Response>.self, from: data).get()
        } catch let failure as Frame.Failure {
            throw RemoteError(.unavailable, "Foo closed the connection (\(failure)).")
        }
    }

    /// Whether an app is listening.
    public var isReachable: Bool {
        guard let descriptor = try? connect() else { return false }
        close(descriptor)
        return true
    }

    private func connect() throws -> Int32 {
        let descriptor = try UnixSocket.make()
        guard try UnixSocket.withAddress(of: url, { Darwin.connect(descriptor, $0, $1) }) == 0 else {
            let error = POSIXError.current
            close(descriptor)
            throw RemoteError(.unavailable, "Foo cannot be reached (\(error.localizedDescription)).")
        }
        return descriptor
    }
}
