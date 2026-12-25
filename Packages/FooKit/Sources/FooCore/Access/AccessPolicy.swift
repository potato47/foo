import FooProtocol
import Foundation

/// What the user has opened to the command line.
public nonisolated struct AccessPolicy: Codable, Equatable, Sendable {
    /// Names, so that the ones that only a newer version of Foo knows are kept.
    private var allowed = Set(APIModule.defaults.map(\.rawValue))

    public init() {}

    public var modules: Set<APIModule> {
        Set(allowed.compactMap(APIModule.init))
    }

    public mutating func set(_ module: APIModule, isAllowed: Bool) {
        if isAllowed {
            allowed.insert(module.rawValue)
        } else {
            allowed.remove(module.rawValue)
        }
    }
}
