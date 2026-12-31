import FooCore
import FooProtocol
import Foundation
import OSLog

/// What the user has agreed to run, by the id of the plugin. Anything else needs
/// a new question, also when it uses the same id.
///
/// In the keychain, because any program can write to a file: it could turn on a
/// plugin of its own that takes screenshots.
final class PluginApprovals {
    struct Approval: Codable, Equatable {
        let programs: [[String]]
        let folder: String
        let permissions: [String]

        init(_ manifest: PluginManifest, folder: String) {
            programs = manifest.programs
            permissions = manifest.permissions.map(\.rawValue).sorted()
            self.folder = folder
        }
    }

    private let storage: any SecretStorage
    /// Nil until they can be read. Nothing runs before.
    private var all: [String: Approval]?
    private let logger = Logger(category: "plugins")

    init(storage: any SecretStorage) {
        self.storage = storage
    }

    var ids: [String] {
        Array((all ?? [:]).keys)
    }

    subscript(_ id: String) -> Approval? {
        all?[id]
    }

    /// Does nothing if they have been read before.
    func load() {
        guard all == nil else { return }
        do {
            all = try storage.load().map { try WireFormat.decoder().decode([String: Approval].self, from: $0) } ?? [:]
        } catch {
            logger.error("Cannot read the approvals: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Replaces approvals that cannot be read. The user then has to agree again.
    func set(_ approval: Approval?, for id: String) throws {
        load()
        var changed = all ?? [:]
        changed[id] = approval
        try storage.save(WireFormat.encoder().encode(changed))
        all = changed
    }
}
