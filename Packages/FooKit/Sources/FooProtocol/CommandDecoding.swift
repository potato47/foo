import Foundation

extension KeyedDecodingContainer {
    /// Leaving something out is the same as its default.
    func decode<Value: Decodable>(_ key: Key, or defaultValue: Value) throws -> Value {
        try decodeIfPresent(Value.self, forKey: key) ?? defaultValue
    }

    /// Refuses values that the app could not work with, whoever sends them.
    func decode<Value: Decodable>(_ key: Key, where isValid: (Value) -> Bool) throws -> Value? {
        guard let value = try decodeIfPresent(Value.self, forKey: key) else { return nil }
        guard isValid(value) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "It is out of range.")
        }
        return value
    }

    /// Up to one day.
    func decodeTimeout(_ key: Key) throws -> Double? {
        try decode(key) { (seconds: Double) in seconds > 0 && seconds <= 86400 }
    }
}

/// What a tool captures. As JSON, these are members of the command itself:
/// `{"target": "area", "rect": {…}}`. Without `rect` or `window`, the user selects one.
struct TargetFields: Codable {
    enum Kind: String, Codable { case area, window, screen, scroll }
    enum CodingKeys: String, CodingKey { case kind = "target", rect, window, display }

    var kind: Kind
    var rect: ScreenRect?
    var window: UInt32?
    var display: UInt32?

    init(_ kind: Kind, rect: ScreenRect? = nil, window: UInt32? = nil, display: UInt32? = nil) {
        self.kind = kind
        self.rect = rect
        self.window = window
        self.display = display
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        // A member that has no effect is a mistake, and would let the user select something instead.
        rect = try container.decode(.rect) { [kind] (rect: ScreenRect) in
            [.area, .scroll].contains(kind) && rect.isPossible
        }
        window = try container.decode(.window) { [kind] in $0 > 0 && kind == .window }
        display = try container.decode(.display) { [kind] in $0 > 0 && kind == .screen }
    }
}

private extension ScreenRect {
    /// Much more than any arrangement of displays, but still safe to calculate with.
    var isPossible: Bool {
        width > 0 && height > 0 && [x, y, width, height].allSatisfy { abs($0) <= 1_000_000 }
    }
}
