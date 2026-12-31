import FooCore
import FooProtocol
import Foundation
import OSLog

/// Something that Foo keeps where other programs cannot change it.
final class PluginSecrets<Value: Codable> {
    private let storage: any SecretStorage
    /// Nil until it can be read.
    private(set) var value: Value?
    private let empty: Value
    private let logger = Logger(category: "plugins")

    init(_ storage: any SecretStorage, empty: Value) {
        self.storage = storage
        self.empty = empty
    }

    /// Does nothing if it has been read before.
    func load() {
        guard value == nil else { return }
        do {
            value = try storage.load().map { try WireFormat.decoder().decode(Value.self, from: $0) } ?? empty
        } catch {
            logger.error("Cannot read the keychain: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Replaces what cannot be read.
    func change(_ body: (inout Value) -> Void) throws {
        load()
        var changed = value ?? empty
        body(&changed)
        try storage.save(WireFormat.encoder().encode(changed))
        value = changed
    }
}
