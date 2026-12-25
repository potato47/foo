import Foundation

/// Sends one request and waits for its answer.
public struct SocketClient: Sendable {
    private let url: URL
    private let caller: CallerInfo?

    public init(url: URL, caller: CallerInfo? = nil) {
        self.url = url
        self.caller = caller
    }

    /// Waits as long as it takes when `timeout` is nil.
    public func send<Command: RemoteCommand>(
        _ command: Command, timeout: Duration? = nil,
    ) throws -> Command.Response {
        try withConnection(command, timeout: timeout) { descriptor in
            try Self.response(to: command, from: descriptor) { _ in }
        }
    }

    /// Runs `onEvent` with the JSON of everything that comes before the response.
    public func send<Command: StreamingCommand>(
        _ command: Command, onEvent: (Data) throws -> Void,
    ) throws -> Command.Response {
        try withConnection(command, timeout: nil) { descriptor in
            try Self.response(to: command, from: descriptor, onEvent: onEvent)
        }
    }

    private static func response<Command: RemoteCommand>(
        to _: Command, from descriptor: Int32, onEvent: (Data) throws -> Void,
    ) throws -> Command.Response {
        while true {
            switch try Reply(frame: Frame.read(from: descriptor)) {
            case let .event(json): try onEvent(json)
            case let .result(json): return try WireFormat.decoder().decode(Command.Response.self, from: json)
            case let .failure(error): throw error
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
            try Frame.write(RequestHeader.request(command, caller: caller), to: descriptor)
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
