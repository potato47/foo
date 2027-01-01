@testable import AITool
@testable import Bun
import CaptureUI
@testable import FooCLIKit
@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import PreviewTool
import RecordingTool
import RemoteUI
import ScreenshotTool
import SpeechTool
import Testing

struct PluginGuideTests {
    /// People and agents copy it. `sdk/test/guide.test.ts` runs its program.
    @Test func `the example is valid`() throws {
        let manifest = try PluginManifest(data: Data(PluginGuide.manifest.utf8))
        #expect(manifest.symbol == "note.text" && manifest.permissions == [.ui])
        for part in [PluginGuide.manifest, PluginGuide.program, PluginGuide.page] {
            #expect(PluginGuide.text.contains(part))
        }
        #expect(PluginGuide.text.contains(PluginEndpoint.cookieName))
    }

    /// The names of the functions of Foo in `foo.d.ts`, such as `ui.input`.
    private func functions(in types: String) throws -> [String] {
        let start = try #require(types.range(of: "interface Commands {\n"))
        let end = try #require(types[start.upperBound...].range(of: "\n  }\n"))
        var path: [String] = [], names: [String] = []
        for line in types[start.upperBound ..< end.lowerBound].split(separator: "\n") {
            if let match = line.wholeMatch(of: /\s+(\w+): \{/) {
                path.append(String(match.1))
            } else if let match = line.prefixMatch(of: /\s+(\w+): (Method<|\()/) {
                names.append((path + [String(match.1)]).joined(separator: "."))
            } else if line.wholeMatch(of: /\s+\};/) != nil {
                path.removeLast()
            }
        }
        return names
    }

    @Test func `the types describe every function of Foo`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "foo-guide-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: folder.lastPathComponent)))
        let router = RemoteRouter(access: .init(storage: MemoryStorage()), audit: .init(folder: folder))
        let bun = BunRuntime.missing(in: folder)
        let plugins = PluginStore(
            support: folder, approvals: MemoryStorage(), origins: MemoryStorage(), api: PluginAPI(router: router),
            bun: bun,
        ) { "" }
        let ai = AIModule(
            settings: settings,
            bun: bun,
            service: AIService(
                accounts: .init(storage: MemoryStorage()),
                program: .init(executable: { "" }, arguments: [], log: folder), version: "",
            ),
            usage: AIUsage(file: folder.appending(path: "usage.json")),
        )
        let modules: [any FooModule] = [
            ScreenshotModule(), RecordingModule(),
            PreviewModule(tools: .init(annotate: { _ in }, copyText: { _ in }, trim: { _ in })), LibraryModule { _ in },
            SpeechModule(), PluginsModule(store: plugins), ai,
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
        let types = try String(contentsOf: PluginBench.sdk.appending(path: "foo/index.d.ts"), encoding: .utf8)
        let described = try functions(in: types)
        #expect(Set(described) == router.names.union(app))
        #expect(described.count == Set(described).count)
        for module in APIModule.allCases {
            #expect(types.contains("ermission \"\(module.rawValue)\""))
            #expect(PluginGuide.text.contains("| `\(module.rawValue)` |"))
        }
    }
}
