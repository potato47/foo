import FooCore
import FooProtocol
import Foundation
import Observation

/// A server with an API like that of OpenAI, for example Ollama on this Mac.
struct AIEndpoint: Codable, Equatable, Identifiable {
    struct Model: Codable, Equatable {
        /// In US dollars for a million tokens.
        struct Price: Codable, Equatable {
            let input: Double
            let output: Double
            /// Nil if it costs the same as the rest of the input.
            var cacheRead: Double?
        }

        // The server does not tell any of this, so it is nil if the user has not said it.
        let id: String
        var name: String?
        let readsImages: Bool
        /// The values of the option `reasoning`. Nil for a model that never thinks.
        var reasoning: [String]?
        var contextWindow: Int?
        var maxTokens: Int?
        var price: Price?
    }

    /// The first part of the names of its models.
    let id: String
    let name: String
    let baseURL: String
    let key: String?
    let models: [Model]
}

/// The accounts of the user for AI models.
///
/// Everything is in the keychain, also the addresses of servers. Who could
/// change an address would get the key.
///
/// Only the settings window changes them. A command for this would let any
/// caller do the same.
@Observable
final class AIAccounts {
    private struct Content: Codable {
        /// By provider, in the format of pi-ai.
        var credentials: [String: JSONValue] = [:]
        var endpoints: [AIEndpoint] = []
    }

    /// What the sidecar may know about a credential without reading it.
    struct Info: Encodable {
        let providerId: String
        let type: String
    }

    /// Why the accounts cannot be read.
    private(set) var problem: String?
    private var content = Content()
    @ObservationIgnored private let storage: any SecretStorage

    init(storage: any SecretStorage) {
        self.storage = storage
        load()
    }

    /// Reads the accounts again, for example after the keychain was locked.
    func load() {
        do {
            content = try storage.load().map { try JSONDecoder().decode(Content.self, from: $0) } ?? Content()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The providers with a credential.
    var providers: [String] {
        content.credentials.keys.sorted()
    }

    var endpoints: [AIEndpoint] {
        content.endpoints
    }

    // MARK: Sidecar

    /// A server hides a provider with the same identifier, so that it never gets
    /// the key of the other one.
    func credential(for provider: String) -> JSONValue {
        if let endpoint = endpoints.first(where: { $0.id == provider }) {
            return endpoint.key.map { .object(["type": .string("api_key"), "key": .string($0)]) } ?? .null
        }
        return content.credentials[provider] ?? .null
    }

    var infos: [Info] {
        Set(content.credentials.keys).union(endpoints.filter { $0.key != nil }.map(\.id)).sorted()
            .map { Info(providerId: $0, type: "api_key") }
    }

    /// Nil removes it.
    func setCredential(_ credential: JSONValue?, for provider: String) throws {
        try change { $0.credentials[provider] = credential }
    }

    // MARK: Servers

    /// Adds a server or replaces the one with the same identifier.
    func save(_ endpoint: AIEndpoint) throws {
        try change { content in
            if let index = content.endpoints.firstIndex(where: { $0.id == endpoint.id }) {
                content.endpoints[index] = endpoint
            } else {
                content.endpoints.append(endpoint)
            }
        }
    }

    func removeEndpoint(_ id: String) throws {
        try change { content in content.endpoints.removeAll { $0.id == id } }
    }

    /// An identifier for a new server that nothing else uses.
    func makeID(for name: String, avoiding others: Set<String>) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(
            .stripDiacritics,
            reverse: false,
        )
        let words = (latin ?? name).lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let base = words.isEmpty ? "server" : words.joined(separator: "-")
        let used = others.union(endpoints.map(\.id))
        return ([base] + (2...).lazy.prefix(1000).map { "\(base)-\($0)" }).first { !used.contains($0) } ?? base
    }

    private func change(_ body: (inout Content) -> Void) throws {
        // Saving would replace accounts that could not be read.
        if problem != nil { load() }
        if let problem { throw FooError.failed(problem) }
        var changed = content
        body(&changed)
        try storage.save(JSONEncoder().encode(changed))
        content = changed
    }
}
