import AppKit
import FooCore
import FooUI
import Observation
import SwiftUI
import WebKit

/// Names a window or an icon of one plugin, also in settings.
struct PluginViewID: Hashable {
    enum Kind: String {
        case window, tray
    }

    let plugin: String
    let kind: Kind
    let id: String

    init(_ plugin: String, _ kind: Kind, _ id: String) {
        self.plugin = plugin
        self.kind = kind
        self.id = id
    }

    /// The parts can contain dots, but no slash.
    var name: String {
        "plugin.\(plugin)/\(kind.rawValue)/\(id)"
    }
}

/// Where a page comes from while the plugin runs.
enum PluginSource: Equatable {
    case server(PluginEndpoint, path: String)
    case files(PluginFiles)

    /// Whether the address belongs to the plugin.
    func contains(_ url: URL) -> Bool {
        switch self {
        case let .server(endpoint, _): endpoint.contains(url)
        case let .files(files): url.scheme == PluginSite.scheme && url.host() == files.plugin
        }
    }
}

/// A page of a plugin, wherever it is shown.
@Observable
final class PluginPage {
    let id: PluginViewID
    var content: PluginContent
    /// Until the page has a title of its own.
    var title: String

    @ObservationIgnored let store: PluginStore
    @ObservationIgnored let browser: PluginBrowser
    @ObservationIgnored let options: PluginViewOptions
    /// Whether the page has to go on although nobody sees it.
    @ObservationIgnored var staysAwake = false
    @ObservationIgnored private var wakeUps: Task<Void, Never>?
    @ObservationIgnored private var hasEnded = false

    init(_ id: PluginViewID, _ content: PluginContent, title: String, of plugin: ActivePlugin, store: PluginStore) {
        self.id = id
        self.content = content
        self.title = title
        self.store = store
        browser = PluginBrowser(plugin.manifest, store: store)
        options = PluginViewOptions(id)
        follow()
        wakeUps = Task { [weak self] in
            while !Task.isCancelled {
                await self?.wakeUp()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Nil while the plugin is off. Another one after it has changed.
    var plugin: ActivePlugin? {
        store.active[id.plugin]
    }

    /// Nil while there is nothing to show.
    var source: PluginSource? {
        guard let plugin else { return nil }
        if case .failed = plugin.service.state { return nil }
        switch content {
        case let .path(path):
            return plugin.service.endpoint.map { .server($0, path: path) }
        case let .file(name):
            let file = plugin.folder.appending(path: name)
            // It does not need the program, so it stays while that starts again.
            return .files(PluginFiles(
                root: file.deletingLastPathComponent(), page: file.lastPathComponent, plugin: plugin.id,
                name: plugin.manifest.name, permissions: plugin.manifest.permissions,
            ))
        }
    }

    /// The window that has the page.
    @ObservationIgnored weak var window: NSWindow? {
        didSet {
            options.window = window
            browser.window = window
        }
    }

    /// For good. What is left of the page must not go on.
    func end() {
        hasEnded = true
        wakeUps?.cancel()
        Task { [browser] in await browser.open(nil) }
    }

    /// Loads the page as soon as there is one, and not only when somebody sees it.
    private func follow() {
        guard !hasEnded else { return }
        let source = withObservationTracking {
            self.source
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        Task { [browser] in await browser.open(source) }
    }

    /// macOS suspends a page that nobody sees, for up to a minute. A call wakes it.
    private func wakeUp() async {
        guard staysAwake, window?.occlusionState.contains(.visible) == false, browser.source != nil else { return }
        _ = try? await browser.page.callJavaScript("return 0")
    }
}

/// The page, or why there is none.
struct PluginPageView: View {
    let page: PluginPage

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
    }

    @ViewBuilder private var content: some View {
        if page.source != nil {
            if let problem = page.browser.problem {
                failure(tr("The page could not be loaded."), problem) {
                    Button(tr("Try Again")) { page.browser.reload() }
                }
            } else {
                WebView(page.browser.page).webViewElementFullscreenBehavior(.enabled)
            }
        } else {
            switch page.plugin?.service.state {
            case .starting, .running:
                ProgressView()
            case let .failed(problem):
                failure(tr("The plugin does not run."), problem) {
                    Button(tr("Restart")) { Task { await page.plugin?.service.restart() } }
                }
            case .stopped, nil:
                ContentUnavailableView(tr("The plugin is turned off."), systemImage: "puzzlepiece.extension")
            }
        }
    }

    private func failure(_ title: String, _ problem: String, @ViewBuilder action: () -> some View) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(verbatim: problem)
        } actions: {
            action()
            if let plugin = page.plugin {
                Button(tr("Show Log")) { plugin.storage.showLog() }
            }
        }
    }
}

extension PluginStorage {
    @MainActor func showLog() {
        // The log appears together with the first program.
        guard FileManager.default.fileExists(atPath: log.path(percentEncoded: false)) else {
            return Toast.showError(tr("The log is empty."))
        }
        NSWorkspace.shared.open(log)
    }
}
