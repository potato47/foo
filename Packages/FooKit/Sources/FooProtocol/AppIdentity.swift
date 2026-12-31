import Foundation

/// Where one installation of Foo keeps its files.
///
/// Debug and Release builds have different bundle identifiers, so each has its
/// own settings, support directory and socket.
public struct AppIdentity: Sendable, Equatable {
    public static let releaseID = "dev.semicoder.foo"

    public let bundleID: String

    public init(bundleID: String) {
        self.bundleID = bundleID
    }

    /// The identity of the running app, or the release identity outside a bundle.
    public static var current: AppIdentity {
        AppIdentity(bundleID: Bundle.main.bundleIdentifier ?? releaseID)
    }

    public var supportDirectory: URL {
        URL.applicationSupportDirectory.appending(path: bundleID, directoryHint: .isDirectory)
    }

    /// Contains the Bun of Foo, in one folder with its version.
    public var runtimeDirectory: URL {
        supportDirectory.appending(path: "Runtime", directoryHint: .isDirectory)
    }

    public var socketURL: URL {
        supportDirectory.appending(path: "foo.sock", directoryHint: .notDirectory)
    }
}
