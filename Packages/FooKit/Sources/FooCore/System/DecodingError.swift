import Foundation

public extension DecodingError {
    /// For people who write JSON for Foo by hand. `notJSON` says what is wrong
    /// when there is no member to name.
    @MainActor func explanation(notJSON: String) -> String {
        func name(_ path: [any CodingKey]) -> String {
            path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        return switch self {
        case let .keyNotFound(key, context): tr("“\(name(context.codingPath + [key]))” is missing.")
        case let .valueNotFound(_, context) where !context.codingPath.isEmpty,
             let .typeMismatch(_, context) where !context.codingPath.isEmpty:
            tr("“\(name(context.codingPath))” has the wrong type.")
        case let .dataCorrupted(context) where !context.codingPath.isEmpty:
            tr("“\(name(context.codingPath))” has a value that is not allowed.")
        default: notJSON
        }
    }
}
