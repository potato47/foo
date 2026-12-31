import FooProtocol
import Foundation
import OSLog

/// A plugin while its program runs, and what the user has agreed to.
public nonisolated struct PluginCaller: Equatable, Sendable {
    let id: String
    public let name: String
    let modules: Set<APIModule>
}

/// The commands of Foo as an HTTP API for plugins.
///
/// `tool.screenshot.capture` is `POST /v1/tool/screenshot/capture`, with JSON in
/// both directions. It listens only while a program of a plugin runs that needs
/// it. The tokens exist only in memory, so they end at the latest with Foo.
public final class PluginAPI {
    /// What the program of a plugin needs to call Foo.
    public nonisolated struct Access: Equatable, Sendable {
        /// The address before the name of a command, such as `http://127.0.0.1:50000/v1`.
        public let url: String
        public let token: String
    }

    /// What a page needs that Foo shows itself. Its requests do not come through
    /// the port, and the port does not accept its token.
    public nonisolated struct PageAccess: Sendable {
        let caller: PluginCaller
        public let token: String
    }

    private let router: RemoteRouter
    private var callers: [String: PluginCaller] = [:]
    private var server: Task<HTTPServer, any Error>?
    private let logger = Logger(category: "api")

    public init(router: RemoteRouter) {
        self.router = router
    }

    // MARK: Plugins

    /// For one run of a plugin.
    public func grant(_ modules: Set<APIModule>, toPlugin id: String, name: String) async throws -> Access {
        let token = Self.makeToken()
        // Before anything waits, so that nobody stops the server in the meantime.
        callers[token] = PluginCaller(id: id, name: name, modules: modules)
        do {
            let server = server ?? Task { try await start() }
            self.server = server
            return try await Access(url: "http://127.0.0.1:\(server.value.port)/v1", token: token)
        } catch {
            logger.error("Cannot listen: \(error.localizedDescription, privacy: .public)")
            callers[token] = nil
            server = nil
            throw FooError.failed(tr("Foo cannot open a port for plugins."))
        }
    }

    public func withdraw(_ token: String) {
        callers[token] = nil
        guard callers.isEmpty, let server else { return }
        self.server = nil
        Task { try? await server.value.stop() }
    }

    /// Ends together with the page.
    public func pageAccess(for modules: Set<APIModule>, ofPlugin id: String, name: String) -> PageAccess {
        PageAccess(caller: PluginCaller(id: id, name: name, modules: modules), token: Self.makeToken())
    }

    private static func makeToken() -> String {
        // The system generator is suitable for secrets. This is as good as 32 random bytes.
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return "foo_" + String((0 ..< 43).map { _ in characters.randomElement()! })
    }

    // MARK: Requests

    private func start() async throws -> HTTPServer {
        try await HTTPServer(
            refuse: { [weak self] status in await self?.refusal(status) ?? Self.closed },
            check: { [weak self] head in await self?.check(head) },
            handler: { [weak self] head, body, emit in await self?.respond(to: head, body, emit) ?? Self.closed },
        )
    }

    /// Before the body is read, so that nobody else can make Foo read it.
    private func check(_ head: HTTPServer.Head) -> HTTPServer.Response? {
        // Browsers send it with every request like this. No website has any business here.
        if head.headers["origin"] != nil { return refusal(403) }
        if caller(of: head) == nil { return refusal(401) }
        return head.method == "POST" ? nil : refusal(405)
    }

    private func caller(of head: HTTPServer.Head) -> PluginCaller? {
        let parts = (head.headers["authorization"] ?? "").split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return callers[String(parts[1])]
    }

    private func respond(
        to head: HTTPServer.Head, _ body: Data, _ emit: @escaping HTTPServer.Emit,
    ) async -> HTTPServer.Response {
        // The plugin may have ended while the body was read.
        guard let caller = caller(of: head) else { return refusal(401) }
        guard head.path.hasPrefix("/v1/") else { return refusal(404) }
        return await respond(to: String(head.path.dropFirst(3)), body, from: caller, emit)
    }

    /// The same for a page. `path` begins after the version, such as `/ui/input`.
    public func respond(
        to path: String, method: String, authorization: String?, _ body: Data, with access: PageAccess,
        emit: @escaping @Sendable (Data) async throws -> Void,
    ) async -> (status: Int, body: Data) {
        let response = if let refusal = check(method, authorization, body, access) {
            refusal
        } else {
            await respond(to: path, body, from: access.caller, emit)
        }
        return (response.status, response.body)
    }

    /// Something of the plugin itself that only its page may use. `run` answers with JSON.
    public func respond(
        method: String, authorization: String?, _ body: Data, with access: PageAccess, run: () async throws -> Data,
    ) async -> (status: Int, body: Data) {
        if let refusal = check(method, authorization, body, access) { return (refusal.status, refusal.body) }
        do {
            return try await (200, run())
        } catch {
            let error = RemoteError(answering: error)
            return (error.code.httpStatus, ErrorBody(error).data)
        }
    }

    private func check(
        _ method: String, _ authorization: String?, _ body: Data, _ access: PageAccess,
    ) -> HTTPServer.Response? {
        // Another website in a frame of the page.
        if authorization != "Bearer \(access.token)" { return refusal(401) }
        if method != "POST" { return refusal(405) }
        return body.count > HTTPServer.maximumBodyLength ? refusal(413) : nil
    }

    /// A request of the program itself, over its own channel. `name` is the one of
    /// the command, such as `ui.input`.
    public func respond(
        to name: String, _ body: Data, for modules: Set<APIModule>, ofPlugin id: String, name plugin: String,
        emit: @escaping @Sendable (Data) async throws -> Void,
    ) async throws -> Data {
        guard router.handles(name) else {
            throw FooError.invalid(tr("Foo has no “\(name)”. See “foo plugin guide”."))
        }
        let caller = PluginCaller(id: id, name: plugin, modules: modules)
        switch await router.respond(to: name, body, from: .plugin(caller), emit: emit) {
        case let .result(json), let .event(json): return json
        case let .failure(error): throw error
        }
    }

    private func respond(
        to path: String, _ body: Data, from caller: PluginCaller, _ emit: @escaping HTTPServer.Emit,
    ) async -> HTTPServer.Response {
        guard let name = Self.command(at: path), router.handles(name) else { return refusal(404) }
        let command = body.isEmpty ? Data("{}".utf8) : body
        return switch await router.respond(to: name, command, from: .plugin(caller), emit: emit) {
        case let .result(json), let .event(json): .init(status: 200, body: json)
        case let .failure(error): .init(status: error.code.httpStatus, body: ErrorBody(error).data)
        }
    }

    private static func command(at path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains(".") else { return nil }
        return String(path.dropFirst()).replacing("/", with: ".")
    }

    /// Mistakes that do not reach a command.
    private func refusal(_ status: Int) -> HTTPServer.Response {
        let (code, message): (RemoteError.Code, String) = switch status {
        case 401: (.notAllowed, tr("“Authorization” must be “Bearer” and the token that Foo has given to the plugin."))
        case 403: (.notAllowed, tr("Websites cannot call Foo. Call it from the program of the plugin."))
        case 404: (.invalidRequest, tr("There is no such address. See “foo plugin guide”."))
        case 405: (.invalidRequest, tr("Every address needs POST."))
        case 411: (.invalidRequest, tr("The request needs “Content-Length”."))
        case 413, 431: (.invalidRequest, tr("The request is too large."))
        default: (.invalidRequest, tr("The request could not be read."))
        }
        return .init(status: status, body: ErrorBody(RemoteError(code, message)).data)
    }

    /// While Foo quits.
    private nonisolated static var closed: HTTPServer.Response {
        .init(status: 503, body: ErrorBody(RemoteError(.unavailable, "Foo is closing.")).data)
    }
}

private nonisolated extension RemoteError.Code {
    var httpStatus: Int {
        switch self {
        case .invalidRequest: 400
        case .notAllowed, .permissionDenied: 403
        case .cancelled: 409
        case .failed: 500
        case .unavailable: 503
        }
    }
}
