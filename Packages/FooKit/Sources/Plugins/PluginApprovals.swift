import FooCore
import FooProtocol

/// What the user has agreed to run, by the id of the plugin. Anything else needs
/// a new question, also when it uses the same id.
///
/// In the keychain, because any program can write to a file: it could turn on a
/// plugin of its own that takes screenshots.
final class PluginApprovals {
    struct Approval: Codable, Equatable {
        let command: [String]
        let folder: String
        let permissions: [String]
        /// Of the files that Foo has copied. Nil for a folder that belongs to
        /// the user, who may change it at any time.
        let digest: String?

        init(_ manifest: PluginManifest, folder: String, digest: String?) {
            command = manifest.command
            permissions = manifest.permissions.map(\.rawValue).sorted()
            self.folder = folder
            self.digest = digest
        }

        /// Whether the user would read the same question again.
        func asksTheSame(as other: Self) -> Bool {
            command == other.command && permissions == other.permissions
        }
    }

    /// Nothing runs before they can be read.
    private let all: PluginSecrets<[String: Approval]>

    init(storage: any SecretStorage) {
        all = PluginSecrets(storage, empty: [:])
    }

    var ids: [String] {
        Array((all.value ?? [:]).keys)
    }

    subscript(_ id: String) -> Approval? {
        all.value?[id]
    }

    func load() {
        all.load()
    }

    func set(_ approval: Approval?, for id: String) throws {
        try all.change { $0[id] = approval }
    }
}

/// Where the plugins come from that Foo has copied, by their id. The others are
/// folders of the user.
///
/// In the keychain, because updates come from the same place: another program
/// could otherwise replace the source of a plugin that the user trusts.
final class PluginOrigins {
    struct Origin: Codable, Equatable {
        /// The id of a `MarketSource`. Nil for a single file, which has no updates.
        let source: String?
        /// An address or a path, for the user.
        let place: String
        let version: PluginVersion?
        let digest: String
    }

    private let all: PluginSecrets<[String: Origin]>

    init(storage: any SecretStorage) {
        all = PluginSecrets(storage, empty: [:])
    }

    var ids: [String] {
        Array((all.value ?? [:]).keys)
    }

    subscript(_ id: String) -> Origin? {
        all.value?[id]
    }

    func load() {
        all.load()
    }

    func set(_ origin: Origin?, for id: String) throws {
        try all.change { $0[id] = origin }
    }
}
