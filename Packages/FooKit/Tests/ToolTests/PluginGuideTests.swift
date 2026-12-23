@testable import FooCLIKit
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
        #expect(manifest.command.allSatisfy(PluginGuide.test.contains))
        #expect(PluginGuide.server.contains(PluginEndpoint.cookieName))
        for part in [PluginGuide.manifest, PluginGuide.server, PluginGuide.test] {
            #expect(PluginGuide.text.contains(part))
        }
    }
}
