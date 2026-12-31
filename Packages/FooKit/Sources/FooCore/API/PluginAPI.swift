import FooProtocol
import Foundation

/// A plugin while its program runs, and what the user has agreed to.
public nonisolated struct PluginCaller: Equatable, Sendable {
    let id: String
    public let name: String
    let modules: Set<APIModule>
}

/// The commands of Foo for plugins. `RemoteRouter` decides what each may use.
///
/// A program asks over its own channel. A page asks with requests that only
/// WebKit and Foo see, where `tool.screenshot.capture` is
/// `POST /tool/screenshot/capture`. Nothing listens on a port.
public final class PluginAPI {
    /// What a page needs to call Foo.
    public nonisolated struct PageAccess: Sendable {
        let caller: PluginCaller
        public let token: String
    }

    /// Of a page.
    public typealias Answer = (status: Int, body: Data)

    /// Enough for a conversation with some images.
    private static let maximumBodyLength = 16 * 1024 * 1024

    private let router: RemoteRouter

    public init(router: RemoteRouter) {
        self.router = router
    }

    // MARK: Programs

    /// `name` is the one of the command, such as `ui.input`.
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

    // MARK: Pages

    /// Ends together with the page.
    public func pageAccess(for modules: Set<APIModule>, ofPlugin id: String, name: String) -> PageAccess {
        // The system generator is suitable for secrets. This is as good as 32 random bytes.
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return PageAccess(
            caller: PluginCaller(id: id, name: name, modules: modules),
            token: "foo_" + String((0 ..< 43).map { _ in characters.randomElement()! }),
        )
    }

    /// `path` is the name of a command with slashes, such as `/ui/input`.
    public func respond(
        to path: String, method: String, authorization: String?, _ body: Data, with access: PageAccess,
        emit: @escaping @Sendable (Data) async throws -> Void,
    ) async -> Answer {
        if let refusal = check(method, authorization, body, access) { return refusal }
        let name = String(path.dropFirst()).replacing("/", with: ".")
        guard path.hasPrefix("/"), !path.contains("."), router.handles(name) else { return refusal(404) }
        let command = body.isEmpty ? Data("{}".utf8) : body
        return switch await router.respond(to: name, command, from: .plugin(access.caller), emit: emit) {
        case let .result(json), let .event(json): (200, json)
        case let .failure(error): Self.answer(error)
        }
    }

    /// Something of the plugin itself that only its page may use. `run` answers with JSON.
    public func respond(
        method: String, authorization: String?, _ body: Data, with access: PageAccess, run: () async throws -> Data,
    ) async -> Answer {
        if let refusal = check(method, authorization, body, access) { return refusal }
        do {
            return try await (200, run())
        } catch {
            return Self.answer(RemoteError(answering: error))
        }
    }

    private func check(_ method: String, _ authorization: String?, _ body: Data, _ access: PageAccess) -> Answer? {
        // Another website in a frame of the page.
        if authorization != "Bearer \(access.token)" { return refusal(401) }
        if method != "POST" { return refusal(405) }
        return body.count > Self.maximumBodyLength ? refusal(413) : nil
    }

    /// Mistakes that do not reach a command.
    private func refusal(_ status: Int) -> Answer {
        let (code, message): (RemoteError.Code, String) = switch status {
        case 401: (.notAllowed, tr("Only the page itself can call Foo, with “window.foo”."))
        case 405: (.invalidRequest, tr("Every address needs POST."))
        case 413: (.invalidRequest, tr("The request is too large."))
        default: (.invalidRequest, tr("There is no such address. See “foo plugin guide”."))
        }
        return (status, ErrorBody(RemoteError(code, message)).data)
    }

    private static func answer(_ error: RemoteError) -> Answer {
        (error.code.httpStatus, ErrorBody(error).data)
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
