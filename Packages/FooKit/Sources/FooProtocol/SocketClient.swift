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
        try withConnection(command, timeout: timeout) { descriptor in
            let data = try Frame.read(from: descriptor)
            return try WireFormat.decoder().decode(ResponseEnvelope<Command.Response>.self, from: data).get()
        }
    }

    /// Runs `onEvent` for everything that comes before the response.
    public func send<Command: StreamingCommand>(
        _ command: Command, onEvent: (Command.Event) throws -> Void,
    ) throws -> Command.Response {
        try withConnection(command, timeout: nil) { descriptor in
            while true {
                let message = try WireFormat.decoder().decode(
                    StreamEnvelope<Command.Event, Command.Response>.self, from: Frame.read(from: descriptor),
                )
                if let response = try message.get() { return response }
                if let event = message.event { try onEvent(event) }
            }
        }
    }

    private func withConnection<Result>(
        _ command: some RemoteCommand, timeout: Duration?, _ body: (Int32) throws -> Result,
    ) throws -> Result {
        let descriptor = try connect()
        defer { close(descriptor) }
        if let timeout { UnixSocket.setTimeout(timeout, of: descriptor) }
        do {
            let request = RequestEnvelope(command, token: token, caller: caller)
            try Frame.write(WireFormat.encoder().encode(request), to: descriptor)
            return try body(descriptor)
        } catch let Frame.Failure.tooLarge(size) {
            throw RemoteError(.invalidRequest, "The request or its answer is too large (\(size) bytes).")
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
