import AITool
import AppKit
import Bun
import CaptureUI
import FooCore
import FooProtocol
import FooUI
import Launcher
import Plugins
import PreviewTool
import RecordingTool
import RemoteUI
import ScreenshotTool
import SpeechTool
import Updates

/// Creates the tools and connects them to the menu bar, the settings window
/// and the command line.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate {
        NSApp.delegate as! AppDelegate
    }

    private(set) var registry: CommandRegistry!
    let screenshots = ScreenshotModule()
    private(set) var recordings: RecordingModule!
    private(set) var plugins: PluginsModule!
    private(set) var preview: PreviewModule!
    /// Files to open that arrive before the modules exist.
    private var waitingFiles: [URL] = []

    private let router = RemoteRouter()
    private var statusItem: StatusItemController!

    func applicationDidFinishLaunching(_: Notification) {
        Theme.start()
        recordings = RecordingModule()
        // To add a tool, add its module here.
        let library = LibraryModule { [screenshots, recordings] item in
            switch item.kind {
            case .screenshot: screenshots.open(item)
            case .recording: recordings!.open(item)
            }
        }
        preview = PreviewModule(tools: .init(
            annotate: { [screenshots] in screenshots.annotate($0) },
            copyText: { [screenshots] in try await screenshots.copyText(in: $0) },
            trim: { [recordings] in recordings!.trim($0) },
        ))
        let shell = ShellModule { [unowned self] in statusItem.toggle() }
        let launcher = LauncherModule {
            var actions = [LauncherModule.Action(id: "app.settings", title: tr("Settings…"), symbol: "gearshape") {
                SettingsWindow.show()
            }]
            if Updater.isEnabled {
                actions.append(.init(id: "app.update", title: tr("Check for Updates…"), symbol: "arrow.down.circle") {
                    Updater.shared.checkForUpdates()
                })
            }
            return actions
        }
        let bun = BunModule()
        plugins = PluginsModule(api: PluginAPI(router: router), bun: bun.runtime) { [unowned self] in
            statusItem.close()
            SettingsWindow.show(page: "plugins")
        }
        let remoteUI = RemoteUIModule(
            isBlocked: { SelectionOverlay.isActive },
            willShow: { [unowned self] in statusItem.close() },
        )
        registry = CommandRegistry(modules: [
            screenshots, recordings, preview, SpeechModule(), plugins, AIModule(bun: bun.runtime), bun, library,
            launcher, remoteUI, shell,
        ])
        launcher.registry = registry
        plugins.commandsDidChange = { [registry] in registry!.commandsDidChange() }
        statusItem = StatusItemController(registry: registry) { [unowned self] in openFiles($0) }
        registry.willRun = { [statusItem] id, keepsPanel in
            if id != LauncherModule.showCommand { launcher.close() }
            if id != ShellModule.panelCommand, !keepsPanel { statusItem!.close() }
        }
        registry.didFail = { Self.present($0) }
        registry.updateHotKeys()

        MainMenu.install()
        startCommandLine()
        Updater.shared.start()
        plugins.startChecking()

        if !SettingsStore.shared[.didOnboard] { Onboarding.show() }
        openFiles(waitingFiles)
    }

    /// “Open With” in the Finder, and files on the icon in the Dock.
    func application(_: NSApplication, open urls: [URL]) {
        if preview == nil { waitingFiles += urls } else { openFiles(urls) }
    }

    private func openFiles(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        Task {
            do { try await preview.open(files) } catch { Self.present(error) }
        }
    }

    /// macOS hides menu bar icons that do not fit, so opening the app again has
    /// to show the panel.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { statusItem.show() }
        return true
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        router.setListening(false)
        Task {
            // A running recording is finished before the app quits, and plugins end.
            for module in registry.modules {
                await module.stop()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    static func present(_ error: any Error) {
        if let permission = (error as? FooError)?.permission {
            Toast.showError(error.localizedDescription, action: (tr("Open System Settings"), permission.openSettings))
        } else {
            Toast.showError(error.localizedDescription)
        }
    }

    // MARK: Command line

    private func startCommandLine() {
        let settings = SettingsStore.shared
        settings.register(.language)
        settings.register(.appearance)
        settings.register(.playsSounds)
        settings.register(.panelCommands)
        // Not `allowsCommandLine`, so that nobody but the user can open the command line.

        router.handle(StatusCommand.self) { [unowned self] _, caller in
            PermissionCenter.shared.refresh()
            let granted = PermissionCenter.shared.granted
            return .init(
                version: AppInfo.version,
                processID: ProcessInfo.processInfo.processIdentifier,
                permissions: Dictionary(uniqueKeysWithValues: Permission.allCases.map { (
                    $0.rawValue,
                    granted.contains($0),
                ) }),
                recording: recordings.status,
                modules: AccessControl.shared.modules(for: caller).sorted(),
            )
        }
        router.handle(OpenSettingsCommand.self) { [unowned self] command in
            let pages = SettingsWindow.pages(in: registry)
            if let page = command.page, !pages.contains(page) {
                throw FooError.invalid(tr("The pages are \(pages.joined(separator: ", "))."))
            }
            SettingsWindow.show(page: command.page)
            return Acknowledgement()
        }
        router.handle(ShowPanelCommand.self) { [unowned self] _ in
            statusItem.show()
            return Acknowledgement()
        }
        router.handle(ConfigGetCommand.self) { command in
            try (command.key.map { [$0] } ?? settings.registeredNames).map { try Self.entry($0, in: settings) }
        }
        router.handle(ConfigSetCommand.self) { command in
            _ = try Self.entry(command.key, in: settings)
            guard settings.set(command.value, forName: command.key) else {
                throw FooError.invalid(tr("“\(command.value ?? "")” is not a valid value for “\(command.key)”."))
            }
            return try Self.entry(command.key, in: settings)
        }
        for module in registry.modules {
            module.register(with: router, settings: settings)
        }

        router.setListening(settings[.allowsCommandLine])
        settings.observe(.allowsCommandLine) { [router] in router.setListening($0) }
    }

    private static func entry(_ name: String, in settings: SettingsStore) throws -> SettingEntry {
        guard let entry = settings.entry(named: name) else {
            throw FooError.invalid(tr("There is no setting named “\(name)”."))
        }
        return SettingEntry(key: name, value: entry.value, defaultValue: entry.defaultValue, allowed: entry.allowed)
    }
}

enum AppInfo {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Foo"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    static let website = URL(string: "https://semicoder.dev")!
}
