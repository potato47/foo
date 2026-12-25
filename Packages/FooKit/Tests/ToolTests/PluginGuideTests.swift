@testable import FooCLIKit
import FooProtocol
import Foundation
@testable import Plugins
import Testing

struct PluginGuideTests {
    /// People and agents copy it.
    @Test func `the example is valid`() throws {
        let manifest = try PluginManifest(data: Data(PluginGuide.manifest.utf8))
        #expect(manifest.symbol == "hand.wave")
        #expect(manifest.page?.path == "/")
        #expect(manifest.interfaces.map(\.path).allSatisfy(PluginGuide.server.contains))
        #expect(manifest.interfaces.first?.arguments == [
            .init(name: "name", type: .string, required: true, description: "Who to greet"),
        ])
        #expect(manifest.command.allSatisfy(PluginGuide.test.contains))
        #expect(PluginGuide.server.contains(PluginEndpoint.cookieName))
        // The guide says which host gets the cookie.
        #expect(PluginEndpoint(port: 1, secret: "").url("/")?.host() == "localhost")
        for part in [PluginGuide.manifest, PluginGuide.server, PluginGuide.test] {
            #expect(PluginGuide.text.contains(part))
        }
    }
}
