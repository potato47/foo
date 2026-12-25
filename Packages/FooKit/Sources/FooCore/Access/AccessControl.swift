import FooProtocol
import Foundation
import Observation
import OSLog

/// Who sends a request.
public nonisolated enum RemoteCaller: Equatable, Sendable {
    /// Any program that the user runs. What it says about itself is only a hint.
    case commandLine(CallerInfo?)
    /// The program of a plugin, with what the user has agreed to.
    case plugin(PluginCaller)
}

/// Decides what callers may use.
///
/// For the command line there is one switch for each module. All programs are
/// treated the same, because those that can run `foo` could also read each
/// other's secrets.
///
/// Plugins have rights of their own. Their switches do not depend on this one.
///
/// Only the settings window changes it. A command for this would let every
/// caller give itself more rights.
@Observable
public final class AccessControl {
    /// In the keychain, because every program can change the settings of Foo.
    public static let shared = AccessControl(storage: KeychainItem(
        service: "\(AppIdentity.current.bundleID).access", account: "modules", label: "Foo Command Line Access",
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

    public func modules(for caller: RemoteCaller) -> Set<APIModule> {
        switch caller {
        case .commandLine: problem == nil ? policy.modules : []
        case let .plugin(plugin): plugin.modules
        }
    }

    /// Throws unless the caller may use the module.
    func check(_ module: APIModule, for caller: RemoteCaller) throws {
        switch caller {
        case .commandLine:
            if problem != nil { load() }
            guard problem == nil else {
                throw FooError.notAllowed(tr(
                    "Foo cannot read who may use the command line. See Foo › Settings › Command Line.",
                ))
            }
            guard policy.modules.contains(module) else {
                throw FooError.notAllowed(tr(
                    "“\(module.commandLine)” is not open to the command line. Only the user can turn it on, in Foo › Settings › Command Line.",
                ))
            }
        case let .plugin(plugin):
            guard plugin.modules.contains(module) else {
                throw FooError.notAllowed(tr(
                    "The plugin “\(plugin.name)” does not name “\(module.rawValue)” in “permissions” of its plugin.json.",
                ))
            }
        }
    }

    // MARK: Changes

    public func set(_ module: APIModule, isAllowed: Bool) throws {
        // Saving would replace something that nobody has seen.
        if let problem { throw FooError.failed(problem) }
        var changed = policy
        changed.set(module, isAllowed: isAllowed)
        try save(changed)
    }

    /// Starts again with the defaults, when the policy cannot be read.
    public func reset() throws {
        try save(AccessPolicy())
        problem = nil
    }

    private func save(_ changed: AccessPolicy) throws {
        try storage.save(WireFormat.encoder().encode(changed))
        policy = changed
    }
}
