import FooProtocol
import Foundation
import OSLog

/// Runs the requests of other programs, however they arrive.
///
/// This is the only place that decides whether a request is allowed, and it
/// records every one.
public final class RemoteRouter {
    /// Passes on the JSON of one event. Throws when the caller is gone.
    public typealias Emit = @Sendable (Data) async throws -> Void

    /// A command that has been read, but not checked.
    private struct Call {
        let detail: String?
        let targetPlugin: String?
        let run: (RemoteCaller, @escaping Emit) async throws -> Data
    }

    private struct Handler {
        let module: APIModule
        let isAlwaysAllowed: Bool
        let isRecorded: Bool
        let read: (Data) throws -> Call
    }

    private var handlers: [String: Handler] = [:]
    private var server: SocketServer?
    private let access: AccessControl
    private let audit: AuditLog
    private let logger = Logger(category: "remote")

    public init(access: AccessControl = .shared, audit: AuditLog = .shared) {
        self.access = access
        self.audit = audit
    }

    // MARK: Commands

    public func handle<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command) async throws -> Command.Response,
    ) {
        add(Command.self) { command, _, _ in try await body(command) }
    }

    /// For the few commands that depend on who sends them.
    public func handle<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command, RemoteCaller) async throws -> Command.Response,
    ) {
        add(Command.self) { command, caller, _ in try await body(command, caller) }
    }

    /// For commands that send something before their response.
    public func handle<Command: StreamingCommand>(
        _: Command.Type,
        _ body: @escaping (Command, @escaping Emit) async throws -> Command.Response,
    ) {
        add(Command.self) { command, _, emit in try await body(command, emit) }
    }

    private func add<Command: RemoteCommand>(
        _: Command.Type,
        _ body: @escaping (Command, RemoteCaller, @escaping Emit) async throws -> Command.Response,
    ) {
        handlers[Command.name] = Handler(
            module: Command.module, isAlwaysAllowed: Command.isAlwaysAllowed,
            isRecorded: Command.isRecorded,
        ) { data in
            let command = try Command(json: data)
            return Call(detail: command.auditDetail, targetPlugin: command.targetPlugin) { caller, emit in
                try await WireFormat.encoder().encode(body(command, caller, emit))
            }
        }
    }

    var names: Set<String> {
        Set(handlers.keys)
    }

    func handles(_ name: String) -> Bool {
        handlers[name] != nil
    }

    // MARK: Requests

    /// The command is JSON. Returns the only message that is not an event.
    public func respond(
        to name: String, _ command: Data, from caller: RemoteCaller, emit: @escaping Emit = { _ in },
    ) async -> Reply {
        logger.info("Request \(name, privacy: .public)")
        let date = Date.now, start = ContinuousClock.now
        var detail: String?, reply: Reply, failure: RemoteError?
        do {
            guard let handler = handlers[name] else {
                throw FooError.invalid(tr("This version of Foo does not support “\(name)”."))
            }
            let call = Result { try handler.read(command) }
            detail = try? call.get().detail
            // A caller learns nothing about its mistakes before it is allowed.
            let target = try? call.get().targetPlugin
            if !handler.isAlwaysAllowed, !Self.isOwn(target, caller) { try access.check(handler.module, for: caller) }
            reply = try await .result(call.get().run(caller, emit))
        } catch {
            let error = (error as? DecodingError).map {
                RemoteError(.invalidRequest, $0.explanation(notJSON: tr("The request is not valid JSON.")))
            } ?? RemoteError(error)
            (reply, failure) = (.failure(error), error)
        }
        if handlers[name]?.isRecorded != false || failure != nil {
            let (info, plugin): (CallerInfo?, String?) = switch caller {
            case let .commandLine(info): (info, nil)
            case let .plugin(plugin): (nil, plugin.name)
            }
            audit.record(AuditEntry(
                id: UUID(), date: date, command: name, detail: detail, caller: info, plugin: plugin,
                error: failure?.code, duration: start.duration(to: .now) / .seconds(1),
            ))
        }
        return reply
    }

    /// A plugin needs no permission for what belongs to itself.
    private static func isOwn(_ plugin: String?, _ caller: RemoteCaller) -> Bool {
        guard let plugin, case let .plugin(caller) = caller else { return false }
        return plugin == caller.id
    }

    /// Opens or closes the socket.
    public func setListening(_ isListening: Bool, identity: AppIdentity = .current) {
        server?.stop()
        server = nil
        guard isListening else { return }
        let server = SocketServer(url: identity.socketURL) { [weak self] request, send in
            await self?.respond(toSocket: request, send: send) ?? Data()
        }
        do {
            try server.start()
            self.server = server
        } catch {
            logger.error("Cannot listen: \(error.localizedDescription, privacy: .public)")
        }
    }

    func respond(toSocket request: Data, send: @escaping SocketServer.Send = { _ in }) async -> Data {
        guard let (header, command) = try? RequestHeader.split(request) else {
            return Reply.failure(RemoteError(.invalidRequest, tr("The request could not be read."))).frame
        }
        guard header.version == WireFormat.version else {
            return Reply.failure(RemoteError(
                .invalidRequest, tr("This version of Foo does not support “\(header.command)”."),
            )).frame
        }
        return await respond(to: header.command, command, from: .commandLine(header.caller)) { event in
            try await send(Reply.event(event).frame)
        }.frame
    }
}
