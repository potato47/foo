import Foundation

/// Sends one request and waits for its answer.
public struct SocketClient: Sendable {
    private let url: URL
    private let token: String?
    private let caller: CallerInfo?

    public init(url: URL, token: String? = nil, caller: CallerInfo? = nil) {
        self.url = url
        self.token = token
        self.caller = caller
    }

    /// Waits as long as it takes when `timeout` is nil.
    public func send<Command: RemoteCommand>(
        _ command: Command, timeout: Duration? = nil,
    ) throws -> Command.Response {
        let descriptor = try connect()
        defer { close(descriptor) }
        if let timeout { UnixSocket.setTimeout(timeout, of: descriptor) }
        do {
            let request = RequestEnvelope(command, token: token, caller: caller)
            try Frame.write(WireFormat.encoder().encode(request), to: descriptor)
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
