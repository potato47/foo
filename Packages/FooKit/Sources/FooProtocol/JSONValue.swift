import Foundation

/// Any JSON, for values that Foo only passes on.
public enum JSONValue: Codable, Sendable, Equatable, CustomStringConvertible {
    case null
    case boolean(Bool)
    case integer(Int)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = if container.decodeNil() {
            .null
        } else if let value = try? container.decode(Bool.self) {
            .boolean(value)
        } else if let value = try? container.decode(Int.self) {
            .integer(value)
        } else if let value = try? container.decode(Double.self) {
            .number(value)
        } else if let value = try? container.decode(String.self) {
            .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            .array(value)
        } else {
            try .object(container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .boolean(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// Text without quotes, unless nothing would be left. Anything else as JSON.
    public var description: String {
        if case let .string(value) = self, !value.isEmpty { return value }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
