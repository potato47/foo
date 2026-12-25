import FooProtocol
import Foundation
import Observation
import OSLog

/// Decides what the callers of the command line tool may do.
///
/// Only the settings window changes it. A command for this would let every
/// caller give itself more rights.
@Observable
public final class AccessControl {
    /// What a request says about its sender.
    public enum Caller: Equatable {
        case withoutToken
        case token(AccessPolicy.Token)
        /// The token is unknown or has been revoked.
        case invalid
    }

    public static let shared = AccessControl(storage: KeychainItem(
        service: "\(AppIdentity.current.bundleID).access", account: "command-line", label: "Foo Command Line Access",
    ))

    public private(set) var policy = AccessPolicy()
    /// Why the policy cannot be read. Until then, nobody may do anything.
    public private(set) var problem: String?

    @ObservationIgnored private let storage: any SecretStorage
    @ObservationIgnored private let logger = Logger(category: "access")

    public init(storage: any SecretStorage) {
        self.storage = storage
        load()
    }

    /// Reads the policy again, for example after the keychain was locked.
    public func load() {
        do {
            policy = try storage.load().map { try WireFormat.decoder().decode(AccessPolicy.self, from: $0) }
                ?? AccessPolicy()
            problem = nil
        } catch {
            logger.error("Cannot read the policy: \(error.localizedDescription, privacy: .public)")
            problem = error.localizedDescription
        }
    }

    // MARK: Requests

    public func caller(withToken text: String?) -> Caller {
        if problem != nil { load() }
        guard let text, !text.isEmpty else { return .withoutToken }
        // Never treated like a caller without a token, which may do more.
        return policy.token(for: text).map(Caller.token) ?? .invalid
    }

    public func scopes(of caller: Caller) -> Set<CommandScope> {
        guard problem == nil else { return [] }
        return switch caller {
        case .withoutToken: policy.scopesWithoutToken
        case let .token(token): token.scopes
        case .invalid: []
        }
    }

    /// Throws unless the caller may do this.
    func check(_ scope: CommandScope?, for caller: Caller) throws {
        guard problem == nil else {
            throw FooError.notAllowed(tr(
                "Foo cannot read who may use the command line. See Foo › Settings › Command Line.",
            ))
        }
        if caller == .invalid {
            throw FooError.notAllowed(tr("The token in FOO_TOKEN is not valid. It may have been revoked."))
        }
        guard let scope, !scopes(of: caller).contains(scope) else { return }
        if case let .token(token) = caller {
            throw FooError.notAllowed(tr(
                "The token “\(token.name)” does not allow “\(scope.rawValue)”. Change it in Foo › Settings › Command Line.",
            ))
        }
        throw FooError.notAllowed(tr(
            "“\(scope.rawValue)” needs a token in FOO_TOKEN. Create one in Foo › Settings › Command Line.",
        ))
    }

    // MARK: Changes

    public func setScopesWithoutToken(_ scopes: Set<CommandScope>) throws {
        try change { $0.scopesWithoutToken = scopes }
    }

    public func addToken(name: String, scopes: Set<CommandScope>) throws -> AccessPolicy.Token {
        try change { $0.addToken(name: name, scopes: scopes, now: .now) }
    }

    public func updateToken(_ id: UUID, name: String, scopes: Set<CommandScope>) throws {
        try change { policy in
            guard let index = policy.tokens.firstIndex(where: { $0.id == id }) else { return }
            policy.tokens[index].name = name
            policy.tokens[index].scopes = scopes
        }
    }

    public func revokeToken(_ id: UUID) throws {
        try change { policy in policy.tokens.removeAll { $0.id == id } }
    }

    /// Starts again without tokens, when the policy cannot be read.
    public func reset() throws {
        try save(AccessPolicy())
        problem = nil
    }

    private func change<Result>(_ body: (inout AccessPolicy) -> Result) throws -> Result {
        // Saving would replace tokens that nobody has seen.
        if let problem { throw FooError.failed(problem) }
        var changed = policy
        let result = body(&changed)
        try save(changed)
        return result
    }

    private func save(_ changed: AccessPolicy) throws {
        try storage.save(WireFormat.encoder().encode(changed))
        policy = changed
    }
}
