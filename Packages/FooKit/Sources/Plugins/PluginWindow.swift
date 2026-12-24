import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// The window with the page of a plugin.
enum PluginWindow {
    static func isOpen(_ manifest: PluginManifest) -> Bool {
        WindowCoordinator.shared.isOpen(id: windowID(manifest))
    }

    private static func windowID(_ manifest: PluginManifest) -> String {
        "plugin.\(manifest.id)"
    }

    static func show(_ manifest: PluginManifest, in store: PluginStore) {
        WindowCoordinator.shared.show(id: windowID(manifest)) {
            let browser = PluginBrowser(manifest), options = PluginWindowOptions(manifest.id)
            // The page starts below the title bar, as it would in a browser.
            let window = NSWindow.hosting(
                PluginWindowView(manifest: manifest, store: store, browser: browser, options: options),
                title: manifest.name,
                size: manifest.page?.size ?? CGSize(width: 900, height: 640),
                style: [.titled, .closable, .miniaturizable, .resizable],
            )
            window.toolbarStyle = .unifiedCompact
            window.minSize = CGSize(width: 240, height: 160)
            window.setFrameAutosaveName("Plugin \(manifest.id)")
            window.appearsInCaptures = true
            browser.window = window
            options.window = window
            return window
        }
    }
}

private struct PluginWindowView: View {
    let manifest: PluginManifest
    let store: PluginStore
    let browser: PluginBrowser
    let options: PluginWindowOptions
    @Environment(\.colorScheme) private var colorScheme

    /// Another one after the plugin has changed.
    private var service: PluginService? {
        store.services[manifest.id]
    }

    private var endpoint: PluginEndpoint? {
        if case let .running(endpoint) = service?.state { endpoint } else { nil }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A service that starts again has another secret.
            .task(id: endpoint) { if let endpoint { await browser.open(endpoint) } }
            .navigationTitle(browser.page.title.isEmpty ? manifest.name : browser.page.title)
            .toolbar {
                Button(tr("Reload"), systemImage: "arrow.clockwise", action: reload)
                    .help(tr("Reload"))
                    .keyboardShortcut("r")
                    .disabled(endpoint == nil)
                appearanceButton
                Toggle(tr("Keep on Top"), systemImage: options.isPinned ? "pin.fill" : "pin", isOn: isPinned)
                    .help(tr("Keep on Top"))
            }
    }

    private var isPinned: Binding<Bool> {
        Binding { options.isPinned } set: { options.isPinned = $0 }
    }

    private var appearanceButton: some View {
        let isDark = colorScheme == .dark
        let title = isDark ? tr("Switch to Light") : tr("Switch to Dark")
        return Button(title, systemImage: isDark ? "sun.max" : "moon") { options.switchAppearance(isDark: isDark) }
            .help(title)
    }

    @ViewBuilder private var content: some View {
        switch service?.state {
        case .running:
            if let problem = browser.problem {
                failure(tr("The page could not be loaded."), problem) {
                    Button(tr("Try Again"), action: reload)
                }
            } else {
                WebView(browser.page).webViewElementFullscreenBehavior(.enabled)
            }
        case .starting:
            ProgressView()
        case let .failed(problem):
            failure(tr("The plugin does not run."), problem) {
                Button(tr("Restart")) { Task { await service?.restart() } }
            }
        case .stopped, nil:
            ContentUnavailableView(tr("The plugin is turned off."), systemImage: manifest.symbol)
        }
    }

    private func failure(_ title: String, _ problem: String, @ViewBuilder action: () -> some View) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(verbatim: problem)
        } actions: {
            action()
            if let service {
                Button(tr("Show Log")) { service.showLog() }
            }
        }
    }

    private func reload() {
        guard let endpoint else { return }
        if browser.problem == nil { browser.reload() } else { Task { await browser.open(endpoint) } }
    }
}

extension PluginService {
    func showLog() {
        NSWorkspace.shared.open(log)
    }
}
