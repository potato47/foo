import Darwin
import FooCore
import FooProtocol
import Foundation

/// Requests to the sidecar and back, one JSON object per line. The format is
/// described in `sidecar/src/connection.ts`.
final class AIConnection {
    /// Answers a request of the sidecar. The parameters are JSON.
    typealias Handler = (_ method: String, _ parameters: Data) throws -> any Encodable

    private struct Request<Parameters: Encodable>: Encodable {
        let id: Int
        let method: String
        let params: Parameters
    }

    private struct Cancellation: Encodable {
        let cancel: Int
    }

    /// The part of a line that can be read before its content is known.
    private struct Header: Decodable {
        struct Failure: Decodable {
            let code: RemoteError.Code
            let message: String
            let reason: RemoteError.Reason?
        }

        let id: Int
        let method: String?
        /// JSON inside of a string, because Foo only passes it on.
        let event: String?
        let error: Failure?
    }

    private struct Parameters<Value: Decodable>: Decodable {
        let params: Value
    }

    private struct Result<Value: Decodable>: Decodable {
        let result: Value
    }

    private struct Answer<Value: Encodable>: Encodable {
        let id: Int
        let result: Value
    }

    private struct Refusal: Encodable {
        struct Failure: Encodable {
            let code = RemoteError.Code.failed
            let message: String
        }

        let id: Int
        let error: Failure
    }

    private enum Reply {
        case event(String)
        case result(Data)
    }

    private let input: FileHandle
    private let handler: Handler
    /// Writing blocks while the sidecar is busy.
    private let queue = DispatchQueue(label: "dev.semicoder.foo.ai.write")
    private var pending: [Int: AsyncThrowingStream<Reply, any Error>.Continuation] = [:]
    private var lastID = 0
    private var isClosed = false

    init(_ channel: SidecarProcess.Channel, handler: @escaping Handler) {
        input = channel.input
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
    func request<Response: Decodable>(
        _ method: String, _ parameters: some Encodable, onEvent: (String) async throws -> Void = { _ in },
    ) async throws -> Response {
        guard !isClosed else { throw Self.ended }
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
    func close() {
        guard !isClosed else { return }
        isClosed = true
        for continuation in pending.values {
            continuation.finish(throwing: Self.ended)
        }
        pending = [:]
        queue.async { [input] in try? input.close() }
    }

    private static var ended: FooError {
        .failed(tr("The program for AI models has ended. See its log in Foo › Settings › AI."))
    }

    private func receive(_ line: Data) {
        guard let header = try? JSONDecoder().decode(Header.self, from: line) else { return }
        if let method = header.method {
            do {
                try answer(header.id, handler(method, line))
            } catch {
                send(Refusal(id: header.id, error: .init(message: error.localizedDescription)))
            }
        } else if let event = header.event {
            pending[header.id]?.yield(.event(event))
        } else if let continuation = pending.removeValue(forKey: header.id) {
            if let error = header.error {
                continuation.finish(throwing: RemoteError(error.code, error.message, reason: error.reason))
            } else {
                continuation.yield(.result(line))
                continuation.finish()
            }
        }
    }

    /// For handlers.
    static func parameters<Value: Decodable>(_: Value.Type, in line: Data) throws -> Value {
        try JSONDecoder().decode(Parameters<Value>.self, from: line).params
    }

    private func answer(_ id: Int, _ result: some Encodable) {
        send(Answer(id: id, result: result))
    }

    private func send(_ message: some Encodable) {
        // Messages contain only plain values, so encoding cannot fail.
        let line = try! JSONEncoder().encode(message) + Data("\n".utf8)
        queue.async { [input] in try? input.write(contentsOf: line) }
    }

    /// Reading blocks, so it gets a thread of its own.
    private nonisolated static func lines(of output: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            let thread = Thread {
                // A line with a long answer arrives in many pieces.
                var line = Data()
                var buffer = [UInt8](repeating: 0, count: 65536)
                while true {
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
            thread.name = "dev.semicoder.foo.ai.read"
            thread.start()
        }
    }
}
