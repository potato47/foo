import FooProtocol
import Foundation

/// Who may do what from the command line.
public nonisolated struct AccessPolicy: Codable, Equatable, Sendable {
    public struct Token: Codable, Identifiable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        /// What the program puts into FOO_TOKEN. The settings can show it at any time.
        public let text: String
        public let created: Date
        fileprivate var allowed: Set<String>

        public var scopes: Set<CommandScope> {
            get { Set(allowed.compactMap(CommandScope.init)) }
            set { allowed.replaceScopes(with: newValue) }
        }
    }

    public internal(set) var tokens: [Token] = []
    /// What callers without a token may do.
    private var allowedWithoutToken: Set = [CommandScope.ui.rawValue]

    public var scopesWithoutToken: Set<CommandScope> {
        get { Set(allowedWithoutToken.compactMap(CommandScope.init)) }
        set { allowedWithoutToken.replaceScopes(with: newValue) }
    }

    func token(for text: String) -> Token? {
        tokens.first { $0.text == text }
    }

    mutating func addToken(name: String, scopes: Set<CommandScope>, now: Date) -> Token {
        let allowed = Set(scopes.map(\.rawValue))
        let token = Token(id: UUID(), name: name, text: Self.makeToken(), created: now, allowed: allowed)
        tokens.append(token)
        return token
    }

    static func makeToken() -> String {
        // The system generator is suitable for secrets. This is as good as 32 random bytes.
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return "foo_" + String((0 ..< 43).map { _ in characters.randomElement()! })
    }
}

private nonisolated extension Set<String> {
    /// Keeps the names that only a newer version of Foo knows.
    mutating func replaceScopes(with scopes: Set<CommandScope>) {
        self = filter { CommandScope(rawValue: $0) == nil }.union(scopes.map(\.rawValue))
    }
}
