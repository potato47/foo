import FooProtocol
import Foundation
import OSLog

/// Runs the requests of the command line tool.
public final class RemoteRouter {
    private var handlers: [String: (Data) async -> Data] = [:]
    private var server: SocketServer?
    private let logger = Logger(category: "remote")

    public init() {}

    public func handle<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command) async throws -> Command.Response,
    ) {
        handlers[Command.name] = { data in
            let response: ResponseEnvelope<Command.Response>
            do {
                let request = try WireFormat.decoder().decode(RequestEnvelope<Command>.self, from: data)
                response = try await ResponseEnvelope(result: body(request.payload))
            } catch let error as DecodingError {
                response = ResponseEnvelope(error: RemoteError(.invalidRequest, String(describing: error)))
            } catch {
                response = ResponseEnvelope(error: RemoteError(error))
            }
            return Self.encode(response)
        }
    }

    public func respond(to data: Data) async -> Data {
        guard let header = try? WireFormat.decoder().decode(RequestHeader.self, from: data) else {
            return Self.failure(.invalidRequest, tr("The request could not be read."))
        }
        guard header.version == WireFormat.version, let handler = handlers[header.command] else {
            return Self.failure(.invalidRequest, tr("This version of Foo does not support “\(header.command)”."))
        }
        logger.info("Request \(header.command, privacy: .public)")
        return await handler(data)
    }

    /// Opens or closes the socket.
    public func setListening(_ isListening: Bool, identity: AppIdentity = .current) {
        server?.stop()
        server = nil
        guard isListening else { return }
        let server = SocketServer(url: identity.socketURL) { [weak self] data in
            await self?.respond(to: data) ?? Data()
        }
        do {
            try server.start()
            self.server = server
        } catch {
            logger.error("Cannot listen: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func failure(_ code: RemoteError.Code, _ message: String) -> Data {
        encode(ResponseEnvelope<Acknowledgement>(error: RemoteError(code, message)))
    }

    private static func encode(_ response: ResponseEnvelope<some Codable & Sendable>) -> Data {
        // Responses contain only plain values, so encoding cannot fail.
        try! WireFormat.encoder().encode(response)
    }
}
