import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// The page of a view, or why there is none. It is the same wherever the view is.
struct PluginViewContent: View {
    let id: PluginViewID
    let symbol: String
    let store: PluginStore
    let browser: PluginBrowser

    /// Another one after the plugin has changed.
    private var plugin: ActivePlugin? {
        store.active[id.plugin]
    }

    private var source: PluginSource? {
        plugin.flatMap { $0.source(of: id.view) }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A service that starts again has another secret.
            .task(id: source) { await browser.open(source) }
    }

    @ViewBuilder private var content: some View {
        if source != nil {
            if let problem = browser.problem {
                failure(tr("The page could not be loaded."), problem) {
                    Button(tr("Try Again")) { browser.reload() }
                }
            } else {
                WebView(browser.page).webViewElementFullscreenBehavior(.enabled)
            }
        } else {
            switch plugin?.service?.state {
            case .starting:
                ProgressView()
            case let .failed(problem):
                failure(tr("The plugin does not run."), problem) {
                    Button(tr("Restart")) { Task { await plugin?.service?.restart() } }
                }
            case .running, .stopped, nil:
                ContentUnavailableView(tr("The plugin is turned off."), systemImage: symbol)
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
            if let plugin {
                Button(tr("Show Log")) { plugin.storage.showLog() }
            }
        }
    }
}

/// Where the page of a view comes from.
enum PluginSource: Equatable {
    case service(PluginEndpoint, path: String)
    case files(PluginFiles)

    /// Whether the address belongs to the plugin.
    func contains(_ url: URL) -> Bool {
        switch self {
        case let .service(endpoint, _): endpoint.contains(url)
        case let .files(files): url.scheme == PluginSite.scheme && url.host() == files.plugin
        }
    }
}

extension ActivePlugin {
    /// Nil while the view has nothing to show.
    func source(of view: String) -> PluginSource? {
        switch manifest.views.first(where: { $0.id == view })?.content {
        case let .path(path):
            guard case let .running(endpoint) = service?.state else { return nil }
            return .service(endpoint, path: path)
        case let .file(name):
            let file = folder.appending(path: name)
            return .files(PluginFiles(
                root: file.deletingLastPathComponent(), page: file.lastPathComponent, plugin: id, manifest: manifest,
            ))
        case nil:
            return nil
        }
    }

    /// The first file of a view that does not exist.
    var missingFile: String? {
        manifest.views.lazy.compactMap { view in
            guard case let .file(name) = view.content else { return nil }
            let path = folder.appending(path: name).path(percentEncoded: false)
            return FileManager.default.fileExists(atPath: path) ? nil : name
        }.first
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
