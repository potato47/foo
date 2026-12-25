import Foundation
import Synchronization

/// Listens on a Unix socket and answers one request per connection.
///
/// A handler may send any number of messages before the one that it returns.
///
/// If the client disconnects before the answer is ready, for example because
/// Ctrl-C was pressed, the task that handles the request is cancelled.
public final class SocketServer: Sendable {
    /// Returns once the message is on its way, so that a client that reads slowly
    /// also slows down the handler. Throws when the client is gone.
    public typealias Send = @Sendable (Data) async throws -> Void
    public typealias Handler = @Sendable (Data, @escaping Send) async -> Data

    private let url: URL
    private let verifier: PeerVerifier
    private let handler: Handler
    private let acceptQueue = DispatchQueue(label: "dev.semicoder.foo.socket.accept")
    private let source = Mutex<(any DispatchSourceRead)?>(nil)

    public init(url: URL, verifier: PeerVerifier = PeerVerifier(), handler: @escaping Handler) {
        self.url = url
        self.verifier = verifier
        self.handler = handler
    }

    public func start() throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path(percentEncoded: false),
        )
        unlink(url.path(percentEncoded: false))

        let listener = try UnixSocket.make()
        do {
            guard try UnixSocket.withAddress(of: url, { bind(listener, $0, $1) }) == 0 else { throw POSIXError.current }
            guard listen(listener, 8) == 0 else { throw POSIXError.current }
        } catch {
            close(listener)
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: acceptQueue)
        source.setEventHandler { [self] in
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            var enabled: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            guard verifier.accepts(connection) else {
                close(connection)
                return
            }
            serve(connection)
        }
        source.setCancelHandler { close(listener) }
        source.activate()
        self.source.withLock { current in
            current?.cancel()
            current = source
        }
    }

    public func stop() {
        source.withLock { current in
            guard let active = current else { return }
            active.cancel()
            current = nil
            unlink(url.path(percentEncoded: false))
        }
    }

    private func serve(_ connection: Int32) {
        // Blocking reads get a thread of their own instead of one from the
        // cooperative pool.
        let thread = Thread { [handler] in
            guard let request = try? Frame.read(from: connection) else {
                close(connection)
                return
            }
            let finished = DispatchSemaphore(value: 0)
            // Writing blocks as well.
            let queue = DispatchQueue(label: "dev.semicoder.foo.socket.write")
            let send: Send = { message in
                try await withCheckedThrowingContinuation { continuation in
                    queue.async { continuation.resume(with: Result { try Frame.write(message, to: connection) }) }
                }
            }
            let task = Task {
                let response = await handler(request, send)
                try? await send(response)
                // Wakes the read below.
                shutdown(connection, SHUT_RDWR)
                finished.signal()
            }
            // The client sends nothing more, so this returns when either side
            // closes the connection.
            var byte: UInt8 = 0
            _ = read(connection, &byte, 1)
            task.cancel()
            finished.wait()
            close(connection)
        }
        thread.name = "dev.semicoder.foo.socket.connection"
        thread.start()
    }
}
