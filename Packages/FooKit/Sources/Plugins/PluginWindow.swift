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
        view.menubar == nil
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
            let window = NSWindow(
                contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false,
            )
            let page = NSView.filled(with: PluginWindowPage(id: id, view: view, store: store, browser: browser))
            window.title = view.title
            window.setPluginContent(
                PluginWindowContent(page, id: id, title: view.title, store: store, browser: browser, options: options),
                size: view.size,
            )
            window.center()
            window.setFrameAutosaveName(id.name)
            window.appearsInCaptures = true
            browser.window = window
            options.window = window
            windows[id] = Reference(window: window, browser: browser)
            return window
        }
    }
}

private struct PluginWindowPage: View {
    let id: PluginViewID
    let view: PluginManifest.View
    let store: PluginStore
    let browser: PluginBrowser

    var body: some View {
        let source = store.active[id.plugin]?.source(of: id.view)
        PluginViewContent(id: id, symbol: view.symbol, store: store, browser: browser)
            // A service that starts again has another secret.
            .task(id: source) { await browser.open(source) }
            .background(.background)
    }
}
