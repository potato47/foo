import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// Views below an icon of their own in the menu bar.
///
/// The page is there as long as the plugin is on. Closing its panel only hides
/// it, so it keeps its state and can go on working.
final class PluginMenuBar: PluginViewSlot {
    private let store: PluginStore
    private let openSettings: () -> Void
    private var icons: [PluginViewID: PluginMenuBarIcon] = [:]

    init(store: PluginStore, openSettings: @escaping () -> Void) {
        self.store = store
        self.openSettings = openSettings
    }

    func hosts(_ view: PluginManifest.View) -> Bool {
        view.placement == .menubar
    }

    func update(_ plugins: [ActivePlugin]) {
        let views = plugins.flatMap { plugin in
            plugin.manifest.views.filter(hosts).map { (PluginViewID(plugin: plugin.id, view: $0.id), $0, plugin) }
        }
        let known = Set(views.map(\.0))
        for (id, icon) in icons where !known.contains(id) {
            icon.remove()
            icons[id] = nil
        }
        for (id, view, plugin) in views {
            if let icon = icons[id] {
                icon.update(view, of: plugin.manifest)
            } else {
                icons[id] = PluginMenuBarIcon(id, view, of: plugin.manifest, store: store, openSettings: openSettings)
            }
        }
    }

    func reload(_ plugin: ActivePlugin) {
        for (id, icon) in icons where id.plugin == plugin.id {
            icon.label = .init()
            icon.browser.reloadFiles()
        }
    }

    /// Never, because the search shows open windows first, and this one always is.
    func isOpen(_: PluginViewID) -> Bool {
        false
    }

    func show(_ view: PluginManifest.View, of plugin: ActivePlugin) {
        icons[PluginViewID(plugin: plugin.id, view: view.id)]?.show()
    }

    /// Changes the icon until the plugin restarts.
    func setLabel(_ label: PluginMenuBarIcon.Label, for id: PluginViewID) {
        icons[id]?.label = label
    }

    /// For tests.
    subscript(id: PluginViewID) -> PluginMenuBarIcon? {
        icons[id]
    }
}

/// One view with its icon and its page.
final class PluginMenuBarIcon {
    /// What the plugin wants to show instead of what its manifest says.
    struct Label: Equatable {
        var title: String?
        var symbol: String?
    }

    let browser: PluginBrowser
    var label = Label() {
        didSet { if label != oldValue { updateButton() } }
    }

    private let id: PluginViewID
    private let store: PluginStore
    private let options: PluginViewOptions
    private let icon: StatusItemPanel
    private let panel = PluginPanel()
    private var view: PluginManifest.View
    private var fullTitle: String
    private var wakeUps: Task<Void, Never>?

    init(
        _ id: PluginViewID, _ view: PluginManifest.View, of manifest: PluginManifest, store: PluginStore,
        openSettings: @escaping () -> Void,
    ) {
        self.id = id
        self.view = view
        self.store = store
        fullTitle = manifest.fullTitle(view.title)
        browser = PluginBrowser(manifest, api: store.api)
        options = PluginViewOptions(id)
        icon = StatusItemPanel(autosaveName: id.name)

        panel.appearsInCaptures = true
        panel.setContent(
            PluginViewContent(id: id, symbol: view.symbol, store: store, browser: browser), size: view.size,
        )
        panel.didCancel = { [weak self] in self?.icon.close() }
        options.window = panel
        browser.window = panel
        // Otherwise nobody would see the question of the page.
        browser.willAsk = { [weak self] in self?.show() }
        icon.content = .init(
            isPersistent: true, staysOpen: { [options] in options.isPinned },
            menu: { [unowned self] in menu(openSettings) },
            panel: { [unowned self] in
                // It may have been smaller on another display.
                panel.setContentSize(self.view.size)
                panel.focusPage()
                return panel
            },
        )
        updateButton()
        follow()
        wakeUps = Task { [weak self] in
            while !Task.isCancelled {
                await self?.wakeUp()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Takes the view away for good.
    func remove() {
        wakeUps?.cancel()
        icon.remove()
        panel.contentView = nil
        Task { [browser] in await browser.open(nil) }
    }

    func update(_ view: PluginManifest.View, of manifest: PluginManifest) {
        fullTitle = manifest.fullTitle(view.title)
        self.view = view
        if !icon.isOpen { panel.setContentSize(view.size) }
        updateButton()
    }

    func show() {
        icon.show()
    }

    // MARK: Page

    /// Loads the page as soon as there is one, and not only when the panel opens.
    private func follow() {
        let source = withObservationTracking {
            store.active[id.plugin]?.source(of: id.view)
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        Task { [browser] in await browser.open(source) }
    }

    /// macOS suspends a page that nobody sees, for up to a minute. A call wakes it.
    private func wakeUp() async {
        guard !icon.isOpen, browser.source != nil else { return }
        _ = try? await browser.page.callJavaScript("return 0")
    }

    // MARK: Icon

    /// What the icon shows now.
    var current: (title: String, symbol: String) {
        (label.title ?? "", label.symbol ?? view.symbol)
    }

    private func updateButton() {
        guard let button = icon.item.button else { return }
        let (title, symbol) = current
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        // Digits of the same width, so that a timer does not move the other icons.
        button.attributedTitle = NSAttributedString(string: title.isEmpty ? "" : " \(title)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        ])
        panel.title = fullTitle
        button.toolTip = fullTitle
        button.setAccessibilityTitle(fullTitle)
        button.setAccessibilityValue(title.isEmpty ? nil : title)
    }

    private func menu(_ openSettings: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        let reload = NSMenuItem.action(tr("Reload"), symbol: "arrow.clockwise") { [browser] in browser.reload() }
        reload.isEnabled = browser.source != nil
        menu.autoenablesItems = false
        menu.addItem(reload)
        let pin = NSMenuItem.action(tr("Keep Open"), symbol: "pin") { [options] in options.isPinned.toggle() }
        pin.state = options.isPinned ? .on : .off
        menu.addItem(pin)
        let isDark = panel.effectiveAppearance.isDark
        menu.addItem(.action(
            isDark ? tr("Switch to Light") : tr("Switch to Dark"), symbol: isDark ? "sun.max" : "moon",
        ) { [options] in options.switchAppearance(isDark: isDark) })
        menu.addItem(.separator())
        menu.addItem(.action(tr("Plugin Settings…"), symbol: "gearshape", handler: openSettings))
        return menu
    }
}

/// The panel below an icon. It is made once, because its page has to be in a
/// window to go on working.
private final class PluginPanel: FloatingPanel {
    var didCancel: () -> Void = {}

    init() {
        // Above windows, and below the questions of Foo, menus and input methods.
        super.init(level: .floating, acceptsKeyboard: true)
        hasShadow = true
    }

    func setContent(_ content: some View, size: CGSize) {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let host = FirstClickHostingView(rootView: content
            .background(.background)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.separator) }
            .fooTheme())
        // The manifest decides the size, and not the page.
        host.sizingOptions = []
        contentView = host
        setContentSize(size)
        host.layoutSubtreeIfNeeded()
    }

    /// The page can be used with the keyboard at once.
    func focusPage() {
        guard firstResponder === self else { return }
        func page(in view: NSView) -> NSView? {
            view is WKWebView ? view : view.subviews.lazy.compactMap { page(in: $0) }.first
        }
        if let page = contentView.flatMap(page) { makeFirstResponder(page) }
    }

    /// Escape, but only when neither the page nor an input method wants it.
    override func cancelOperation(_: Any?) {
        didCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { didCancel() } else { super.keyDown(with: event) }
    }
}
