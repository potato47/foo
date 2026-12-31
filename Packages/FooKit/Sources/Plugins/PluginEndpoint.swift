import Foundation

/// Where the server of a plugin can be reached.
nonisolated struct PluginEndpoint: Equatable {
    static let cookieName = "foo_secret"

    let port: UInt16
    /// Every request of Foo carries it in a cookie, so that the server can
    /// refuse other programs and websites.
    let secret: String

    /// The server may listen on either loopback address, so this is a name.
    func url(_ path: String) -> URL? {
        URL(string: "http://localhost:\(port)\(path)")
    }

    func contains(_ url: URL) -> Bool {
        url.scheme == "http" && url.host() == "localhost" && url.port == Int(port)
    }
}
