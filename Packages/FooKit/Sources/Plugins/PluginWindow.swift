import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// Views in windows. A window that the user closes is gone, with the state of
/// its page.
final class PluginWindows: PluginViewSlot {
    /// A closed window must not stay in memory.
    private struct Reference {
        weak var window: NSWindow?
        weak var browser: PluginBrowser?
    }

    private let store: PluginStore
    private var windows: [PluginViewID: Reference] = [:]

    init(store: PluginStore) {
        self.store = store
    }

    func hosts(_ view: PluginManifest.View) -> Bool {
        view.placement == .window
    }

    /// The window of a plugin that is turned off stays, and says so.
    func update(_ plugins: [ActivePlugin]) {
        for plugin in plugins {
            let views = Set(plugin.manifest.views.filter(hosts).map(\.id))
            for (id, reference) in windows where id.plugin == plugin.id && !views.contains(id.view) {
                reference.window?.close()
            }
        }
    }

    /// A new start of the service loads its pages again anyway.
    func reload(_ plugin: ActivePlugin) {
        for (id, reference) in windows where id.plugin == plugin.id {
            reference.browser?.reloadFiles()
        }
    }

    func isOpen(_ id: PluginViewID) -> Bool {
        WindowCoordinator.shared.isOpen(id: id.name)
    }

    func show(_ view: PluginManifest.View, of plugin: ActivePlugin) {
        let id = PluginViewID(plugin: plugin.id, view: view.id)
        WindowCoordinator.shared.show(id: id.name) {
            let browser = PluginBrowser(plugin.manifest, api: store.api), options = PluginViewOptions(id)
            // The page starts below the title bar, as it would in a browser.
            let window = NSWindow.hosting(
                PluginWindowView(id: id, view: view, store: store, browser: browser, options: options),
                title: view.title, size: view.size, style: [.titled, .closable, .miniaturizable, .resizable],
            )
            window.toolbarStyle = .unifiedCompact
            window.minSize = CGSize(width: 240, height: 160)
            window.setFrameAutosaveName(id.name)
            window.appearsInCaptures = true
            browser.window = window
            options.window = window
            windows[id] = Reference(window: window, browser: browser)
            return window
        }
    }
}

private struct PluginWindowView: View {
    let id: PluginViewID
    let view: PluginManifest.View
    let store: PluginStore
    let browser: PluginBrowser
    let options: PluginViewOptions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        PluginViewContent(id: id, symbol: view.symbol, store: store, browser: browser)
            // A service that starts again has another secret.
            .task(id: source) { await browser.open(source) }
            .navigationTitle(browser.page.title.isEmpty ? view.title : browser.page.title)
            .toolbar {
                Button(tr("Reload"), systemImage: "arrow.clockwise") { browser.reload() }
                    .help(tr("Reload"))
                    .keyboardShortcut("r")
                    .disabled(browser.source == nil)
                appearanceButton
                Toggle(tr("Keep on Top"), systemImage: options.isPinned ? "pin.fill" : "pin", isOn: isPinned)
                    .help(tr("Keep on Top"))
            }
    }

    private var source: PluginSource? {
        store.active[id.plugin]?.source(of: id.view)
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
}
