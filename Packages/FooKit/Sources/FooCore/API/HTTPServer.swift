import Foundation
import Network
import OSLog

/// As much of HTTP/1.1 as programs on this Mac need to call Foo.
///
/// It listens only on 127.0.0.1, and answers one request per connection. A
/// request is cancelled when its sender closes the connection.
final nonisolated class HTTPServer: Sendable {
    /// A request before its body has been read.
    struct Head: Equatable {
        let method: String
        let path: String
        /// With lowercase names.
        let headers: [String: String]

        /// Nil if this is not HTTP.
        init?(_ data: Data) {
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            var lines = text.components(separatedBy: "\r\n")
            let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
            guard start.count == 3, start[2].hasPrefix("HTTP/1."), start[1].hasPrefix("/") else { return nil }
            var headers: [String: String] = [:]
            for line in lines {
                let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                let name = parts[0].lowercased()
                // Two values for one name could mean different things to different programs.
                guard parts.count == 2, name.wholeMatch(of: /[a-z0-9!#$%&'*+.^_`|~\-]+/) != nil,
                      headers[name] == nil || name != "content-length" && name != "authorization"
                else { return nil }
                headers[name] = parts[1].trimmingCharacters(in: .whitespaces)
            }
            method = String(start[0])
            path = String(start[1])
            self.headers = headers
        }
    }

    struct Response: Equatable {
        let status: Int
        /// JSON.
        let body: Data
    }

    /// Sends one line of a longer answer. Throws when the client is gone.
    typealias Emit = @Sendable (Data) async throws -> Void
    /// Refuses a request before its body is read.
    typealias Check = @Sendable (Head) async -> Response?
    /// Once something has been emitted, only a failure is still sent.
    typealias Handler = @Sendable (Head, Data, @escaping Emit) async -> Response
    /// Explains why a request cannot be read.
    typealias Refuse = @Sendable (_ status: Int) async -> Response

    static let maximumHeadLength = 16 * 1024
    static let maximumBodyLength = 16 * 1024 * 1024

    let port: UInt16
    private let listener: NWListener

    init(
        timeout: Duration = .seconds(30), refuse: @escaping Refuse, check: @escaping Check,
        handler: @escaping Handler,
    ) async throws {
        let options = NWProtocolTCP.Options()
        // Short lines of a longer answer must not wait for each other.
        options.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: options)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            let exchange = HTTPExchange(connection, timeout: timeout)
            Task { await exchange.run(refuse, check, handler) }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // It is called again when the listener is cancelled.
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume()
                case let .failed(error), let .waiting(error):
                    listener?.stateUpdateHandler = nil
                    listener?.cancel()
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: DispatchQueue(label: "dev.semicoder.foo.api"))
        }
        self.listener = listener
        port = listener.port?.rawValue ?? 0
    }

    func stop() {
        listener.cancel()
    }
}

/// One connection with one request.
private final nonisolated class HTTPExchange: Sendable {
    private enum Problem: Error {
        case refused(status: Int)
        case closed
    }

    private let connection: NWConnection
    private let timeout: Duration

    init(_ connection: NWConnection, timeout: Duration) {
        self.connection = connection
        self.timeout = timeout
    }

    func run(
        _ refuse: HTTPServer.Refuse, _ check: HTTPServer.Check, _ handler: @escaping HTTPServer.Handler,
    ) async {
        connection.start(queue: DispatchQueue(label: "dev.semicoder.foo.api.connection"))
        defer { connection.cancel() }
        // Somebody who only connects must not keep the connection.
        let timer = Task { [connection, timeout] in
            try await Task.sleep(for: timeout)
            connection.cancel()
        }
        do {
            let (head, start) = try await readHead()
            if let refusal = await check(head) {
                try await finish(with: refusal)
            } else {
                let body = try await readBody(of: head, start)
                timer.cancel()
                try await answer(head, body, handler)
            }
        } catch let Problem.refused(status) {
            try? await finish(with: refuse(status))
        } catch {}
        timer.cancel()
    }

    // MARK: Request

    private func readHead() async throws -> (HTTPServer.Head, rest: Data) {
        var data = Data()
        while true {
            if let end = data.range(of: Data("\r\n\r\n".utf8)) {
                guard end.lowerBound <= HTTPServer.maximumHeadLength else { throw Problem.refused(status: 431) }
                guard let head = HTTPServer.Head(data[..<end.lowerBound]) else { throw Problem.refused(status: 400) }
                return (head, Data(data[end.upperBound...]))
            }
            guard data.count <= HTTPServer.maximumHeadLength else { throw Problem.refused(status: 431) }
            try await data.append(receive())
        }
    }

    private func readBody(of head: HTTPServer.Head, _ start: Data) async throws -> Data {
        guard head.headers["transfer-encoding"] == nil else { throw Problem.refused(status: 411) }
        let text = head.headers["content-length"] ?? "0"
        guard text.wholeMatch(of: /[0-9]+/) != nil else { throw Problem.refused(status: 400) }
        // A number that is too large for Int is also too large here.
        guard let length = Int(text), length <= HTTPServer.maximumBodyLength else { throw Problem.refused(status: 413) }
        if head.headers["expect"]?.lowercased() == "100-continue" {
            try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
        }
        var body = start
        while body.count < length {
            try await body.append(receive())
        }
        return Data(body.prefix(length))
    }

    // MARK: Answer

    private func answer(_ head: HTTPServer.Head, _ body: Data, _ handler: @escaping HTTPServer.Handler) async throws {
        let lines = Lines(self)
        let task = Task { await handler(head, body) { try await lines.send($0) } }
        // Nothing more is expected, so this returns when the client is gone.
        let watcher = Task {
            while await (try? receive()) != nil {}
            task.cancel()
        }
        defer { watcher.cancel() }
        let response = await task.value
        guard await lines.hasBegun else { return try await finish(with: response) }
        if response.status != 200 { try await lines.send(response.body) }
        try await send(Data("0\r\n\r\n".utf8), isLast: true)
        await drain()
    }

    /// An answer that is sent line by line, in chunks.
    private actor Lines {
        private let exchange: HTTPExchange
        private(set) var hasBegun = false

        init(_ exchange: HTTPExchange) {
            self.exchange = exchange
        }

        func send(_ line: Data) async throws {
            var data = Data()
            if !hasBegun {
                hasBegun = true
                data = HTTPExchange.head(200, ["Content-Type: application/x-ndjson", "Transfer-Encoding: chunked"])
            }
            data += Data("\(String(line.count + 1, radix: 16))\r\n".utf8) + line + Data("\n\r\n".utf8)
            try await exchange.send(data)
        }
    }

    private func finish(with response: HTTPServer.Response) async throws {
        var headers = ["Content-Type: application/json", "Content-Length: \(response.body.count)"]
        if response.status == 405 { headers.append("Allow: POST") }
        try await send(Self.head(response.status, headers) + response.body, isLast: true)
        await drain()
    }

    /// Closing while the client still sends would reset the connection, and the
    /// answer could be lost.
    private func drain() async {
        let timer = Task { [connection] in
            try await Task.sleep(for: .seconds(1))
            connection.cancel()
        }
        while await (try? receive()) != nil {}
        timer.cancel()
    }

    private static func head(_ status: Int, _ headers: [String]) -> Data {
        // Clients do not need the words after the number.
        let lines = ["HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")"] + headers
            + ["Cache-Control: no-store", "Connection: close"]
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    // MARK: Connection

    /// Throws at the end.
    private func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, _, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? Problem.closed)
                }
            }
        }
    }

    /// `isLast` also ends the direction to the client. Returns once the data is on its way, so that a slow client slows
    /// down the sender.
    private func send(_ data: Data, isLast: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: data, contentContext: .defaultStream, isComplete: isLast,
                completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                },
            )
        }
    }
}
