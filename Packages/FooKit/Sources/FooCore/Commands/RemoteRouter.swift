import FooProtocol
import Foundation
import OSLog

/// Runs the requests of the command line tool.
///
/// This is the only place that decides whether a request is allowed, and it
/// records every one.
public final class RemoteRouter {
    /// The sender of a request and what it may do.
    public struct Access {
        public let tokenName: String?
        public let scopes: Set<CommandScope>
    }

    private struct Outcome {
        let response: Data
        var error: RemoteError.Code?
        var detail: String?
    }

    private typealias Handler = (Data, AccessControl.Caller, @escaping SocketServer.Send) async -> Outcome

    private var handlers: [String: Handler] = [:]
    private var server: SocketServer?
    private let access: AccessControl
    private let audit: AuditLog
    private let logger = Logger(category: "remote")

    public init(access: AccessControl = .shared, audit: AuditLog = .shared) {
        self.access = access
        self.audit = audit
    }

    public func handle<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command) async throws -> Command.Response,
    ) {
        handle(Command.self) { command, _ in try await body(command) }
    }

    /// For the few commands that depend on who sends them.
    public func handle<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command, Access) async throws -> Command.Response,
    ) {
        add(Command.self) { command, access, _ in try await body(command, access) }
    }

    /// For commands that send something before their response.
    public func handle<Command: StreamingCommand>(
        _: Command.Type,
        _ body: @escaping (Command, @escaping @Sendable (Command.Event) async throws -> Void) async throws
            -> Command.Response,
    ) {
        add(Command.self) { command, _, send in
            try await body(command) { event in
                try await send(WireFormat.encoder().encode(StreamEnvelope<_, Command.Response>(event: event)))
            }
        }
    }

    private func add<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command, Access, @escaping SocketServer.Send) async throws -> Command.Response,
    ) {
        handlers[Command.name] = { [access] data, caller, send in
            var detail: String?
            do {
                let command = try WireFormat.decoder().decode(RequestEnvelope<Command>.self, from: data).payload
                detail = command.auditDetail
                try access.check(command.scope, for: caller)
                let tokenName: String? = switch caller {
                case let .token(token): token.name
                case let .plugin(grant): grant.name
                case .withoutToken, .invalid: nil
                }
                let rights = Access(tokenName: tokenName, scopes: access.scopes(of: caller))
                let response = try await body(command, rights, send)
                return Outcome(response: Self.encode(ResponseEnvelope(result: response)), detail: detail)
            } catch let error as DecodingError {
                return Self.failure(RemoteError(.invalidRequest, String(describing: error)), detail)
            } catch {
                return Self.failure(RemoteError(error), detail)
            }
        }
    }

    public func respond(to data: Data, send: @escaping SocketServer.Send = { _ in }) async -> Data {
        guard let header = try? WireFormat.decoder().decode(RequestHeader.self, from: data) else {
            return Self.failure(RemoteError(.invalidRequest, tr("The request could not be read."))).response
        }
        logger.info("Request \(header.command, privacy: .public)")
        let date = Date.now, start = ContinuousClock.now
        let caller = access.caller(withToken: header.token)
        let outcome = await run(header, data, caller, send)
        // Sent for every page of help, and it changes nothing.
        if header.command != StatusCommand.name || outcome.error != nil {
            record(header, caller, outcome, date: date, duration: start.duration(to: .now))
        }
        return outcome.response
    }

    private func run(
        _ header: RequestHeader, _ data: Data, _ caller: AccessControl.Caller, _ send: @escaping SocketServer.Send,
    ) async -> Outcome {
        guard header.version == WireFormat.version, let handler = handlers[header.command] else {
            return Self.failure(RemoteError(
                .invalidRequest, tr("This version of Foo does not support “\(header.command)”."),
            ))
        }
        return await handler(data, caller, send)
    }

    private func record(
        _ header: RequestHeader, _ caller: AccessControl.Caller, _ outcome: Outcome, date: Date, duration: Duration,
    ) {
        let credential: AuditEntry.Credential, id: UUID?, name: String?
        switch caller {
        case .withoutToken: (credential, id, name) = (.none, nil, nil)
        case let .token(token): (credential, id, name) = (.token, token.id, token.name)
        case let .plugin(grant): (credential, id, name) = (.plugin, nil, grant.name)
        case .invalid: (credential, id, name) = (.invalid, nil, nil)
        }
        audit.record(AuditEntry(
            id: UUID(), date: date, command: header.command, detail: outcome.detail,
            credential: credential, tokenID: id, tokenName: name, caller: header.caller,
            error: outcome.error, duration: duration / .seconds(1),
        ))
    }

    /// Opens or closes the socket.
    public func setListening(_ isListening: Bool, identity: AppIdentity = .current) {
        server?.stop()
        server = nil
        guard isListening else { return }
        let server = SocketServer(url: identity.socketURL) { [weak self] data, send in
            await self?.respond(to: data, send: send) ?? Data()
        }
        do {
            try server.start()
            self.server = server
        } catch {
            logger.error("Cannot listen: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func failure(_ error: RemoteError, _ detail: String? = nil) -> Outcome {
        Outcome(response: encode(ResponseEnvelope<Acknowledgement>(error: error)), error: error.code, detail: detail)
    }

    private static func encode(_ response: ResponseEnvelope<some Codable & Sendable>) -> Data {
        // Responses contain only plain values, so encoding cannot fail.
        try! WireFormat.encoder().encode(response)
    }
}
