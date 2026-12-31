import Darwin
import FooProtocol
import Foundation

/// Requests to a sidecar and back, one JSON object per line. The format is
/// described in `sidecar/src/connection.ts`.
public final class SidecarConnection {
    /// Sends something before the answer. Throws when the sidecar is gone.
    public typealias Emit = @Sendable (_ event: String) async throws -> Void
    /// Answers a request of the sidecar with JSON. `parameters` reads what came with it.
    public typealias Handler = (_ method: String, _ line: Data, _ emit: @escaping Emit) async throws -> Data

    private nonisolated struct Request<Parameters: Encodable>: Encodable {
        let id: Int
        let method: String
        let params: Parameters
    }

    private nonisolated struct Event: Encodable {
        let id: Int
        let event: String
    }

    private nonisolated struct Cancellation: Encodable {
        let cancel: Int
    }

    /// The part of a line that can be read before its content is known.
    private nonisolated struct Header: Decodable {
        struct Failure: Decodable {
            let code: RemoteError.Code
            let message: String
            let reason: RemoteError.Reason?
        }

        let id: Int?
        let method: String?
        /// JSON inside of a string, because Foo only passes it on.
        let event: String?
        let error: Failure?
        let cancel: Int?
    }

    private nonisolated struct Parameters<Value: Decodable>: Decodable {
        let params: Value
    }

    private nonisolated struct Result<Value: Decodable>: Decodable {
        let result: Value
    }

    private nonisolated struct Refusal: Encodable {
        let id: Int
        let error: RemoteError
    }

    private nonisolated enum Reply {
        case event(String)
        case result(Data)
    }

    /// Longer lines end the connection, so that a mistake cannot use up the memory.
    nonisolated static let maximumLineLength = 64 * 1024 * 1024

    private let input: FileHandle
    private let handler: Handler
    /// Why requests fail once the sidecar is gone.
    private let ended: FooError
    /// Writing blocks while the sidecar is busy.
    private let queue = DispatchQueue(label: "dev.semicoder.foo.sidecar.write")
    private var pending: [Int: AsyncThrowingStream<Reply, any Error>.Continuation] = [:]
    /// The requests of the sidecar that have no answer yet.
    private var running: [Int: Task<Void, Never>] = [:]
    private var lastID = 0
    private var isClosed = false

    public init(_ channel: SidecarProcess.Channel, ended: FooError, handler: @escaping Handler) {
        input = channel.input
        self.ended = ended
        self.handler = handler
        let lines = Self.lines(of: channel.output)
        Task { [weak self] in
            for await line in lines {
                self?.receive(line)
            }
            self?.close()
        }
    }

    /// `onEvent` runs for one event after the other. When it throws, the request ends.
    public func request<Response: Decodable>(
        _ method: String, _ parameters: some Encodable, onEvent: (String) async throws -> Void = { _ in },
    ) async throws -> Response {
        guard !isClosed else { throw ended }
        lastID += 1
        let id = lastID
        let (replies, continuation) = AsyncThrowingStream.makeStream(of: Reply.self)
        pending[id] = continuation
        send(Request(id: id, method: method, params: parameters))
        do {
            // Ends without an error when the task is cancelled.
            for try await reply in replies {
                switch reply {
                case let .event(event): try await onEvent(event)
                case let .result(line): return try JSONDecoder().decode(Result<Response>.self, from: line).result
                }
            }
            throw CancellationError()
        } catch {
            if pending.removeValue(forKey: id) != nil { send(Cancellation(cancel: id)) }
            throw error
        }
    }

    /// The sidecar ends when its input does.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        for continuation in pending.values {
            continuation.finish(throwing: ended)
        }
        pending = [:]
        running.values.forEach { $0.cancel() }
        queue.async { [input] in try? input.close() }
    }

    // MARK: Lines

    private func receive(_ line: Data) {
        guard !isClosed, let header = try? JSONDecoder().decode(Header.self, from: line) else { return }
        if let id = header.cancel {
            running[id]?.cancel()
        } else if let id = header.id, let method = header.method {
            answer(id, method, line)
        } else if let id = header.id, let event = header.event {
            pending[id]?.yield(.event(event))
        } else if let id = header.id, let continuation = pending.removeValue(forKey: id) {
            if let error = header.error {
                continuation.finish(throwing: RemoteError(error.code, error.message, reason: error.reason))
            } else {
                continuation.yield(.result(line))
                continuation.finish()
            }
        }
    }

    private func answer(_ id: Int, _ method: String, _ line: Data) {
        // At once, so that requests take effect in their order.
        var hasEnded = false
        let task = Task.immediate {
            defer {
                hasEnded = true
                running[id] = nil
            }
            do {
                let result = try await handler(method, line) { [weak self] event in
                    try Task.checkCancellation()
                    guard let self else { throw CancellationError() }
                    await send(Event(id: id, event: event))
                }
                write(Data(#"{"id":\#(id),"result":"#.utf8) + result + Data("}".utf8))
            } catch {
                send(Refusal(id: id, error: RemoteError(error)))
            }
        }
        if !hasEnded { running[id] = task }
    }

    /// For handlers.
    public static func parameters<Value: Decodable>(_: Value.Type, in line: Data) throws -> Value {
        do {
            return try JSONDecoder().decode(Parameters<Value>.self, from: line).params
        } catch let error as DecodingError {
            // The sidecar does not know that they are in “params”.
            throw FooError.invalid(error.explanation(notJSON: tr("The request is not valid JSON."), skipping: 1))
        }
    }

    /// For handlers.
    public nonisolated static func json(_ value: some Encodable) throws -> Data {
        try WireFormat.encoder().encode(value)
    }

    private func send(_ message: some Encodable) {
        // Messages contain only plain values, so encoding cannot fail.
        write(try! JSONEncoder().encode(message))
    }

    private func write(_ json: Data) {
        guard !isClosed else { return }
        queue.async { [input] in try? input.write(contentsOf: json + Data("\n".utf8)) }
    }

    /// Reading blocks, so it gets a thread of its own.
    private nonisolated static func lines(of output: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            let thread = Thread {
                // A line with a long answer arrives in many pieces.
                var line = Data()
                var buffer = [UInt8](repeating: 0, count: 65536)
                while line.count <= maximumLineLength {
                    // The methods of FileHandle wait until the buffer is full.
                    let count = Darwin.read(output.fileDescriptor, &buffer, buffer.count)
                    if count == -1, errno == EINTR { continue }
                    guard count > 0 else { break }
                    var rest = buffer[..<count]
                    while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                        line.append(contentsOf: rest[..<end])
                        continuation.yield(line)
                        line = Data()
                        rest = rest[(end + 1)...]
                    }
                    line.append(contentsOf: rest)
                }
                continuation.finish()
            }
            thread.name = "dev.semicoder.foo.sidecar.read"
            thread.start()
        }
    }
}
