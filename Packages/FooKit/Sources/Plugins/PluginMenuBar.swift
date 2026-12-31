import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI
import WebKit

/// Views with an icon of their own in the menu bar. It shows them in a panel or
/// in a window.
///
/// The page is there as long as the plugin is on. Closing either only hides it,
/// so it keeps its state and can go on working.
final class PluginMenuBar: PluginViewSlot {
    private let store: PluginStore
    private let openSettings: () -> Void
    private var icons: [PluginViewID: PluginMenuBarIcon] = [:]

    init(store: PluginStore, openSettings: @escaping () -> Void) {
        self.store = store
        self.openSettings = openSettings
    }

    func hosts(_ view: PluginManifest.View) -> Bool {
        view.menubar != nil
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
    /// There can be only one for a page, so it moves between the panel and the window.
    private let page: NSView
    private let panel = PluginPanel()
    private lazy var window = PluginIconWindow(
        page,
        id: id,
        view: view,
        store: store,
        browser: browser,
        options: options,
    )
    /// The one that has the page.
    private(set) var host: NSWindow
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

        page = .filled(
            with: PluginViewContent(id: id, symbol: view.symbol, store: store, browser: browser)
                .background(.background),
        )
        host = panel
        panel.setContentSize(view.size)
        panel.show(page)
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
        moveToHost()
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
        host.orderOut(nil)
        page.removeFromSuperview()
        Task { [browser] in await browser.open(nil) }
    }

    func update(_ view: PluginManifest.View, of manifest: PluginManifest) {
        fullTitle = manifest.fullTitle(view.title)
        self.view = view
        if !icon.isOpen { panel.setContentSize(view.size) }
        updateButton()
        moveToHost()
    }

    func show() {
        if form == .window { window.show(below: icon) } else { icon.show() }
    }

    // MARK: Panel or window

    private var standardForm: PluginInfo.View.MenuBar {
        view.menubar ?? .panel
    }

    /// Changing it is up to the user.
    var form: PluginInfo.View.MenuBar {
        get { options.menubar(default: standardForm) }
        set {
            options.setMenubar(newValue, default: standardForm)
            moveToHost()
        }
    }

    private func moveToHost() {
        // A question of the page would be left behind.
        guard host.attachedSheet == nil else { return }
        let next = form == .window ? window : panel
        guard next !== host else { return }
        icon.close()
        host.orderOut(nil)
        if form == .window {
            window.show(page)
            icon.action = { [unowned self] in window.toggle(below: icon) }
        } else {
            panel.show(page)
            icon.action = nil
        }
        host = next
        options.window = next
        browser.window = next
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
        guard !host.occlusionState.contains(.visible), browser.source != nil else { return }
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
        let isWindow = form == .window
        let pin = NSMenuItem.action(isWindow ? tr("Keep on Top") : tr("Keep Open"), symbol: "pin") { [options] in
            options.isPinned.toggle()
        }
        pin.state = options.isPinned ? .on : .off
        menu.addItem(pin)
        let isDark = host.effectiveAppearance.isDark
        menu.addItem(.action(
            isDark ? tr("Switch to Light") : tr("Switch to Dark"), symbol: isDark ? "sun.max" : "moon",
        ) { [options] in options.switchAppearance(isDark: isDark) })
        let change = NSMenuItem.action(tr("Show in a Window"), symbol: "macwindow") { [weak self] in
            self?.form = isWindow ? .panel : .window
            // The menu closes the panel once more when it is gone.
            Task { self?.show() }
        }
        change.state = isWindow ? .on : .off
        change.isEnabled = host.attachedSheet == nil
        menu.addItem(change)
        menu.addItem(.separator())
        menu.addItem(.action(tr("Plugin Settings…"), symbol: "gearshape", handler: openSettings))
        return menu
    }
}

/// The panel below an icon.
private final class PluginPanel: FloatingPanel {
    /// Rounds the page off and draws the edge above it.
    private final class Frame: NSView {
        override var wantsUpdateLayer: Bool {
            true
        }

        override func updateLayer() {
            layer?.cornerRadius = 12
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.cgColor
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

/// The window of an icon. Closing it only hides it.
///
/// The icon brings it back, so it needs none in the Dock, and it does not
/// activate Foo: the app before it has the keyboard again when it closes.
final class PluginIconWindow: NSPanel {
    private let autosaveName: String
    private var isPlaced = false

    init(
        _ page: NSView, id: PluginViewID, view: PluginManifest.View, store: PluginStore, browser: PluginBrowser,
        options: PluginViewOptions,
    ) {
        autosaveName = id.name
        super.init(
            contentRect: .zero,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false,
        )
        isFloatingPanel = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearsInCaptures = true
        title = view.title
        setPluginContent(
            PluginWindowContent(page, id: id, title: view.title, store: store, browser: browser, options: options),
            size: view.size,
        )
        // Closing hides it already.
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    /// Takes the page from the panel.
    func show(_ page: NSView) {
        contentView?.addSubview(page)
        contentView?.needsLayout = true
        contentView?.layoutSubtreeIfNeeded()
    }

    /// Opens it where it was, and below the icon for the first time.
    func show(below icon: StatusItemPanel) {
        if !isPlaced {
            isPlaced = true
            if !setFrameUsingName(autosaveName), let frame = icon.frameBelowIcon(frame.size) {
                setFrame(frame, display: true)
            }
            setFrameAutosaveName(autosaveName)
        }
        makeKeyAndOrderFront(nil)
        // Foo is not the active app.
        orderFrontRegardless()
        focusPage()
    }

    func toggle(below icon: StatusItemPanel) {
        if isInFront { orderOut(nil) } else { show(below: icon) }
    }

    /// Whether the user sees all of it. A window that others cover comes to the
    /// front first.
    private var isInFront: Bool {
        guard isVisible, isOnActiveSpace, let number = CGWindowID(exactly: windowNumber),
              let bounds = Self.windows(.optionIncludingWindow, number).first?.bounds else { return false }
        return !Self.windows([.optionOnScreenAboveWindow, .excludeDesktopElements], number).contains {
            // Not the menu bar and the like, which are always above.
            $0.layer <= level.rawValue && $0.bounds.intersects(bounds)
        }
    }

    private static func windows(
        _ option: CGWindowListOption, _ number: CGWindowID,
    ) -> [(layer: Int, bounds: CGRect)] {
        let windows = CGWindowListCopyWindowInfo(option, number) as? [[CFString: Any]] ?? []
        return windows.compactMap { info in
            guard let layer = info[kCGWindowLayer] as? Int, let alpha = info[kCGWindowAlpha] as? Double, alpha > 0,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (layer, bounds)
        }
    }

    /// A panel would close with Escape, but here the page may use it.
    override func cancelOperation(_: Any?) {}
}
