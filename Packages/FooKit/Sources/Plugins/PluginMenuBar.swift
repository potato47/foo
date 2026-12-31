import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// The icons that plugins have created.
final class PluginMenuBar {
    private let store: PluginStore
    private let openSettings: () -> Void
    private var icons: [PluginViewID: PluginIcon] = [:]

    init(store: PluginStore, openSettings: @escaping () -> Void) {
        self.store = store
        self.openSettings = openSettings
    }

    subscript(id: PluginViewID) -> PluginIcon? {
        icons[id]
    }

    subscript(plugin: String, id: String) -> PluginIcon? {
        icons[PluginViewID(plugin, .tray, id)]
    }

    /// Follows what the plugins have registered.
    func update() {
        var known: Set<PluginViewID> = []
        for plugin in store.enabled {
            for tray in plugin.service.offers.trays.items {
                let id = PluginViewID(plugin.id, .tray, tray.id)
                known.insert(id)
                if let icon = icons[id] {
                    icon.update(tray, of: plugin)
                } else {
                    icons[id] = PluginIcon(id, tray, of: plugin, store: store, openSettings: openSettings)
                }
            }
        }
        for (id, icon) in icons where !known.contains(id) {
            icon.remove()
            icons[id] = nil
        }
    }

    /// The author has changed the files.
    func reload(_ plugin: ActivePlugin) {
        pages(of: plugin).forEach { $0.browser.reloadFiles() }
    }

    func pages(of plugin: ActivePlugin) -> [PluginPage] {
        icons.filter { $0.key.plugin == plugin.id }.compactMap(\.value.view?.page)
    }

    func stop() {
        icons.values.forEach { $0.remove() }
        icons = [:]
    }
}

/// One icon in the menu bar.
///
/// Foo opens the view itself, so that it also works while the program starts
/// again.
final class PluginIcon {
    let id: PluginViewID
    private(set) var view: PluginIconView?
    private let store: PluginStore
    private let icon: StatusItemPanel
    private let openSettings: () -> Void
    private var tray: PluginTray
    private var plugin: PluginManifest

    init(
        _ id: PluginViewID, _ tray: PluginTray, of plugin: ActivePlugin, store: PluginStore,
        openSettings: @escaping () -> Void,
    ) {
        self.id = id
        self.tray = tray
        self.plugin = plugin.manifest
        self.store = store
        self.openSettings = openSettings
        icon = StatusItemPanel(autosaveName: id.name)
        icon.content = .init(menu: { [weak self] in await self?.menu() ?? NSMenu() })
        update(tray, of: plugin)
    }

    func update(_ tray: PluginTray, of plugin: ActivePlugin) {
        self.tray = tray
        self.plugin = plugin.manifest
        updateButton()
        if let declaration = tray.view {
            if let view {
                view.update(declaration, title: plugin.manifest.name)
            } else {
                view = PluginIconView(id, declaration, of: plugin, icon: icon, store: store)
            }
        } else {
            view?.remove()
            view = nil
            icon.action = tray.hasClick ? { [weak self] in self?.tell("tray.click", ["id": tray.id]) } : nil
        }
    }

    /// Runs something in the program, for the user.
    private func tell(_ method: String, _ parameters: some Encodable) {
        guard let plugin = store.active[id.plugin] else { return }
        Task {
            do {
                let _: JSONValue = try await plugin.service.request(method, parameters)
            } catch {
                plugin.showError(error, in: plugin.manifest.name)
            }
        }
    }

    /// For good.
    func remove() {
        view?.remove()
        view = nil
        icon.remove()
    }

    func frameBelow(_ size: CGSize) -> CGRect? {
        icon.frameBelowIcon(size)
    }

    // MARK: Icon

    /// What the icon shows.
    var current: (title: String, symbol: String) {
        (tray.title ?? "", NSImage.existingSymbol(tray.symbol) ?? plugin.symbol)
    }

    private func updateButton() {
        guard let button = icon.item.button else { return }
        let (title, symbol) = current
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        // Digits of the same width, so that a timer does not move the other icons.
        button.attributedTitle = NSAttributedString(string: title.isEmpty ? "" : " \(title)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        ])
        button.toolTip = plugin.name
        button.setAccessibilityTitle(plugin.name)
        button.setAccessibilityValue(title.isEmpty ? nil : title)
    }

    /// The items of the plugin come first. When it does not answer, there are at
    /// least those of Foo.
    func menu() async -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if tray.hasMenu, let service = store.active[id.plugin]?.service {
            let answer: PluginMenu? = try? await service.request(
                "tray.menu", ["id": tray.id], until: .now + .seconds(1),
            )
            if let items = answer?.items, !items.isEmpty {
                items.map(item).forEach(menu.addItem)
                menu.addItem(.separator())
            }
        }
        if let view {
            view.items.forEach(menu.addItem)
            menu.addItem(.separator())
        }
        menu.addItem(.action(tr("Plugin Settings…"), symbol: "gearshape", handler: openSettings))
        return menu
    }

    private struct Click: Encodable {
        let id: String
        let item: Int
    }

    private func item(_ item: PluginMenu.Item) -> NSMenuItem {
        let title = item.label ?? ""
        switch item.kind {
        case .separator: return .separator()
        case .header: return .sectionHeader(title: title)
        case .item: break
        }
        let result = NSMenuItem.action(title, symbol: NSImage.existingSymbol(item.symbol)) { [weak self] in
            guard let self, let click = item.click else { return }
            tell("menu.click", Click(id: tray.id, item: click))
        }
        result.subtitle = item.detail
        result.state = item.checked == true ? .on : .off
        // One that does nothing is only a text.
        result.isEnabled = item.enabled ?? (item.click != nil || item.submenu != nil)
        if let items = item.submenu {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            items.map(self.item).forEach(submenu.addItem)
            result.submenu = submenu
        }
        return result
    }
}

/// The view of an icon, in a panel or in a window.
///
/// Its page is there as long as the icon. Closing either only hides it, so it
/// keeps its state and goes on working.
final class PluginIconView {
    let page: PluginPage
    private let icon: StatusItemPanel
    /// There can be only one for a page, so it moves between the panel and the window.
    private let content: NSView
    private let panel = PluginPanel()
    private lazy var window = makeWindow()
    private var isWindowPlaced = false
    /// The one that has the page.
    private(set) var host: NSWindow
    private var declaration: PluginTray.View

    init(
        _ id: PluginViewID, _ declaration: PluginTray.View, of plugin: ActivePlugin, icon: StatusItemPanel,
        store: PluginStore,
    ) {
        self.declaration = declaration
        self.icon = icon
        page = PluginPage(id, declaration.content, title: plugin.manifest.name, of: plugin, store: store)
        content = .filled(with: PluginPageView(page: page))
        host = panel
        panel.setContentSize(declaration.size)
        panel.show(content)
        panel.title = page.title
        panel.didCancel = { [weak self] in self?.icon.close() }
        page.window = panel
        page.staysAwake = true
        // Otherwise nobody would see the question of the page.
        page.browser.willAsk = { [weak self] in self?.show() }
        icon.content = .init(
            isPersistent: true, staysOpen: { [page] in page.options.isPinned },
            menu: icon.content?.menu ?? { NSMenu() },
            panel: { [unowned self] in
                // It may have been smaller on another display.
                panel.setContentSize(self.declaration.size)
                panel.focusPage()
                return panel
            },
        )
        moveToHost()
    }

    func remove() {
        icon.close()
        icon.action = nil
        icon.content = icon.content.map { .init(menu: $0.menu) }
        host.orderOut(nil)
        content.removeFromSuperview()
        page.end()
    }

    func update(_ declaration: PluginTray.View, title: String) {
        guard declaration != self.declaration || title != page.title else { return }
        self.declaration = declaration
        page.content = declaration.content
        page.title = title
        panel.title = title
        if !icon.isOpen { panel.setContentSize(declaration.size) }
        moveToHost()
    }

    func show() {
        if isDetached { showWindow() } else { icon.show() }
    }

    func hide() {
        if isDetached { window.orderOut(nil) } else { icon.close() }
    }

    // MARK: Panel or window

    /// Changing it is up to the user.
    var isDetached: Bool {
        get { page.options.isDetached(default: declaration.isDetached) }
        set {
            page.options.setDetached(newValue)
            moveToHost()
        }
    }

    private func makeWindow() -> PluginFloatingWindow {
        let window = PluginFloatingWindow()
        window.setPage(content, page, size: declaration.size)
        return window
    }

    private func moveToHost() {
        // A question of the page would be left behind.
        guard host.attachedSheet == nil else { return }
        let next = isDetached ? window : panel
        guard next !== host else { return }
        icon.close()
        host.orderOut(nil)
        if isDetached {
            window.contentView?.addSubview(content)
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            icon.action = { [unowned self] in
                if window.isInFront { window.orderOut(nil) } else { showWindow() }
            }
        } else {
            panel.show(content)
            icon.action = nil
        }
        host = next
        page.window = next
    }

    /// Opens it where it was, and below the icon for the first time.
    private func showWindow() {
        if !isWindowPlaced {
            isWindowPlaced = true
            if !window.setFrameUsingName(page.id.name), let frame = icon.frameBelowIcon(window.frame.size) {
                window.setFrame(frame, display: true)
            }
            window.setFrameAutosaveName(page.id.name)
        }
        window.makeKeyAndOrderFront(nil)
        // Foo is not the active app.
        window.orderFrontRegardless()
        window.focusPage()
    }

    // MARK: Menu

    /// What the user can do with the view, besides the items of the plugin.
    var items: [NSMenuItem] {
        let reload = NSMenuItem.action(tr("Reload"), symbol: "arrow.clockwise") { [page] in page.browser.reload() }
        reload.isEnabled = page.browser.source != nil
        let isWindow = isDetached
        let pin = NSMenuItem.action(isWindow ? tr("Keep on Top") : tr("Keep Open"), symbol: "pin") { [page] in
            page.options.isPinned.toggle()
        }
        pin.state = page.options.isPinned ? .on : .off
        let isDark = host.effectiveAppearance.isDark
        let appearance = NSMenuItem.action(
            isDark ? tr("Switch to Light") : tr("Switch to Dark"), symbol: isDark ? "sun.max" : "moon",
        ) { [page] in page.options.switchAppearance(isDark: isDark) }
        let change = NSMenuItem.action(tr("Show in a Window"), symbol: "macwindow") { [weak self] in
            self?.isDetached = !isWindow
            // The menu closes the panel once more when it is gone.
            Task { self?.show() }
        }
        change.state = isWindow ? .on : .off
        change.isEnabled = host.attachedSheet == nil
        return [reload, pin, appearance, change]
    }
}

/// The panel below an icon.
private final class PluginPanel: FloatingPanel {
    private final class Frame: NSView {
        override var wantsUpdateLayer: Bool {
            true
        }

        override func updateLayer() {
            layer?.drawPluginEdge()
        }
    }

    var didCancel: () -> Void = {}

    init() {
        // Above windows, and below the questions of Foo, menus and input methods.
        super.init(level: .floating, acceptsKeyboard: true)
        hasShadow = true
        appearsInCaptures = true
        let frame = Frame()
        frame.wantsLayer = true
        contentView = frame
    }

    func show(_ page: NSView) {
        guard let contentView else { return }
        page.frame = contentView.bounds
        page.autoresizingMask = [.width, .height]
        contentView.addSubview(page)
        page.layoutSubtreeIfNeeded()
    }

    /// Escape, but only when neither the page nor an input method wants it.
    override func cancelOperation(_: Any?) {
        didCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { didCancel() } else { super.keyDown(with: event) }
    }
}
