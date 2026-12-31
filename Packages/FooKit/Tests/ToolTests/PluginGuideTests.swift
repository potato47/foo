@testable import AITool
import CaptureUI
@testable import FooCLIKit
@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import RecordingTool
import RemoteUI
import ScreenshotTool
import Testing

struct PluginGuideTests {
    /// People and agents copy it.
    @Test func `the example is valid`() throws {
        let manifest = try PluginManifest(data: Data(PluginGuide.manifest.utf8))
        #expect(manifest.symbol == "hand.wave")
        #expect(manifest.views.map(\.content) == [.path("/")])
        let service = try #require(manifest.service)
        #expect(service.interfaces.map(\.path).allSatisfy(PluginGuide.server.contains))
        #expect(service.interfaces.first?.arguments == [
            .init(name: "name", type: .string, required: true, description: "Who to greet"),
        ])
        #expect(service.command.allSatisfy(PluginGuide.test.contains))
        #expect(PluginGuide.server.contains(PluginEndpoint.cookieName))
        // The guide says which host gets the cookie.
        #expect(PluginEndpoint(port: 1, secret: "").url("/")?.host() == "localhost")
        let small = try PluginManifest(data: Data(PluginGuide.staticManifest.utf8))
        #expect(small.service == nil && small.views.map(\.placement) == [.menubar] && small.commands.count == 1)
        #expect(PluginGuide.staticPage.contains(#"plugin: "\#(small.id)", view: "\#(small.views[0].id)""#))
        for part in [
            PluginGuide.manifest, PluginGuide.server, PluginGuide.test, PluginGuide.api, PluginGuide.staticManifest,
            PluginGuide.staticPage,
        ] {
            #expect(PluginGuide.text.contains(part))
        }
    }

    /// The types are checked together with the sidecar.
    @Test func `describes every address`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "foo-guide-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: folder.lastPathComponent)))
        let router = RemoteRouter(access: .init(storage: MemoryStorage()), audit: .init(folder: folder))
        let plugins = PluginStore(support: folder, approvals: MemoryStorage(), api: PluginAPI(router: router)) { "" }
        let ai = AIModule(
            settings: settings,
            runtime: .init(release: .init(version: "", url: folder, sha256: "", size: 0, team: nil), folder: folder),
            service: AIService(
                accounts: .init(storage: MemoryStorage()),
                program: .init(executable: { "" }, arguments: [], log: folder), version: "",
            ),
            usage: AIUsage(file: folder.appending(path: "usage.json")),
        )
        let modules: [any FooModule] = [
            ScreenshotModule(), RecordingModule(), LibraryModule { _ in }, PluginsModule(store: plugins, slots: []), ai,
            RemoteUIModule(isBlocked: { false }, willShow: {}),
        ]
        for module in modules {
            module.register(with: router, settings: settings)
        }
        // These are part of the app and not of a package.
        let app = [
            StatusCommand.name, OpenSettingsCommand.name, ShowPanelCommand.name, ConfigGetCommand.name,
            ConfigSetCommand.name,
        ]
        let described = PluginGuide.api.matches(of: /(?m)^ *"\/([a-z\/]+)": \[/)
            .map { String($0.output.1).replacing("/", with: ".") }
        #expect(Set(described) == router.names.union(app))
        #expect(described.count == Set(described).count)
        for module in APIModule.allCases {
            #expect(PluginGuide.api.contains("// \"\(module.rawValue)\""))
            #expect(PluginGuide.text.contains("| `\(module.rawValue)` |"))
        }
    }
}
