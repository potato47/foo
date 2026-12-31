import Foundation

public extension DecodingError {
    /// For people who write JSON for Foo by hand. `notJSON` says what is wrong
    /// when there is no member to name. `skipping` leaves out what they have not
    /// written themselves.
    @MainActor func explanation(notJSON: String, skipping: Int = 0) -> String {
        func name(_ path: [any CodingKey]) -> String {
            path.dropFirst(skipping).map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        return switch self {
        case let .keyNotFound(key, context): tr("“\(name(context.codingPath + [key]))” is missing.")
        case let .valueNotFound(_, context) where context.codingPath.count > skipping,
             let .typeMismatch(_, context) where context.codingPath.count > skipping:
            tr("“\(name(context.codingPath))” has the wrong type.")
        case let .dataCorrupted(context) where context.codingPath.count > skipping:
            tr("“\(name(context.codingPath))” has a value that is not allowed.")
        default: notJSON
        }
    }
}
