import Foundation

/// The version of a plugin or of Foo, such as `1.2.0` or `1.2.0-beta.1`. The
/// order is that of semver.org.
nonisolated struct PluginVersion: Hashable, Comparable, Codable, CustomStringConvertible {
    let numbers: [Int]
    /// The parts after the hyphen. Empty for a final version.
    let preview: [String]

    init?(_ text: String) {
        guard let match = text
            .wholeMatch(of: /(\d{1,9})\.(\d{1,9})\.(\d{1,9})(?:-([0-9A-Za-z\-]+(?:\.[0-9A-Za-z\-]+)*))?/),
            let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3) else { return nil }
        numbers = [major, minor, patch]
        preview = match.4.map { $0.split(separator: ".").map(String.init) } ?? []
        // Otherwise, 1.0.0 and 1.00.0 would be two names of one version.
        guard description == text else { return nil }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer(), text = try container.decode(String.self)
        guard let version = Self(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "“\(text)” is not a version.")
        }
        self = version
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    /// The version of this app. Tests run in another one.
    static let foo = Self(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        ?? PluginCompatibility.oldest

    var description: String {
        numbers.map(String.init).joined(separator: ".") + (preview.isEmpty ? "" : "-" + preview.joined(separator: "."))
    }

    var isPreview: Bool {
        !preview.isEmpty
    }

    static func < (left: Self, right: Self) -> Bool {
        if left.numbers != right.numbers { return left.numbers.lexicographicallyPrecedes(right.numbers) }
        // A final version comes after its previews.
        if left.preview.isEmpty || right.preview.isEmpty { return !left.preview.isEmpty && right.preview.isEmpty }
        for (one, other) in zip(left.preview, right.preview) where one != other {
            return switch (Int(one), Int(other)) {
            case let (one?, other?): one < other
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): one < other
            }
        }
        return left.preview.count < right.preview.count
    }

    /// Whether something made for `other` also works with this version, as with
    /// `^` in npm: a new major version may change everything, and before 1.0 a
    /// new minor version as well.
    func satisfies(_ other: Self) -> Bool {
        self >= other && numbers[0] == other.numbers[0] && (numbers[0] > 0 || numbers[1] == other.numbers[1])
    }
}
