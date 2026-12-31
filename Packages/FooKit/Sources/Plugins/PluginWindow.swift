import AppKit
import FooCore
import FooUI

/// The windows that plugins have created.
final class PluginWindows {
    private let store: PluginStore
    /// Finds the place below an icon of the same plugin.
    private let frameBelow: (_ tray: PluginViewID, _ size: CGSize) -> CGRect?
    private var windows: [PluginViewID: PluginWindow] = [:]
    /// Runs after a window has opened or closed.
    var didChange: () -> Void = {}

    init(store: PluginStore, frameBelow: @escaping (_ tray: PluginViewID, _ size: CGSize) -> CGRect?) {
        self.store = store
        self.frameBelow = frameBelow
    }

    subscript(plugin: String, id: String) -> PluginWindow? {
        windows[PluginViewID(plugin, .window, id)]
    }

    /// Creates the window, or changes the one with the same name.
    func open(_ options: PluginWindowOptions, of plugin: ActivePlugin) throws {
        try options.content.check(in: plugin.folder)
        let id = PluginViewID(plugin.id, .window, options.id)
        let window: PluginWindow
        if let existing = windows[id] {
            window = existing
            window.update(options, title: options.title ?? plugin.manifest.name)
        } else {
            window = PluginWindow(id, options, of: plugin, store: store)
            window.didClose = { [weak self] in
                self?.windows[id] = nil
                self?.didChange()
            }
            windows[id] = window
        }
        window.isCurrent = true
        if options.isShown { window.show() }
        didChange()
    }

    func show(_ window: PluginWindow, below tray: String? = nil) {
        window.show(at: tray.flatMap { tray in
            frameBelow(PluginViewID(window.page.id.plugin, .tray, tray), window.frame.frame.size)
        })
        didChange()
    }

    func toggle(_ window: PluginWindow, below tray: String? = nil) {
        if window.frame.isInFront { window.hide() } else { show(window, below: tray) }
    }

    /// The window of a plugin that is turned off stays, and says so.
    func update() {
        for (id, window) in windows where !window.frame.isVisible && !window.frame.isMiniaturized {
            switch store.active[id.plugin]?.service.state {
            case .failed, nil: window.close()
            default: break
            }
        }
    }

    /// The program has started again, and may create the same windows.
    func begin(_ plugin: ActivePlugin) {
        for (id, window) in windows where id.plugin == plugin.id {
            window.isCurrent = false
        }
    }

    /// Nobody could show a hidden window again that the program does not know.
    func finish(_ plugin: ActivePlugin) {
        for (id, window) in windows where id.plugin == plugin.id && !window.isCurrent {
            if !window.frame.isVisible, !window.frame.isMiniaturized { window.close() }
        }
    }

    /// The author has changed the files.
    func reload(_ plugin: ActivePlugin) {
        for (id, window) in windows where id.plugin == plugin.id {
            window.page.browser.reloadFiles()
        }
    }

    func pages(of plugin: ActivePlugin) -> [PluginPage] {
        windows.filter { $0.key.plugin == plugin.id }.map(\.value.page)
    }

    /// Those that the user could look for.
    func commands(of plugin: ActivePlugin) -> [FooCommand] {
        windows.filter { $0.plugin == plugin.id && ($1.frame.isVisible || $1.frame.isMiniaturized) }
            .sorted { $0.key.id < $1.key.id }
            .map { id, window in
                let title = window.frame.title
                return FooCommand(
                    id: id.name, title: title, fullTitle: { plugin.manifest.fullTitle(title) },
                    symbol: "macwindow", isInMenu: false, isLasting: false, hasOpenWindow: { true },
                ) { [weak window] in window?.show() }
            }
    }

    func stop() {
        windows.values.forEach { $0.close() }
    }
}

/// One window with its page.
final class PluginWindow {
    let page: PluginPage
    let frame: any PluginFrame
    private let options: PluginWindowOptions
    /// Whether the program that runs now knows the window.
    var isCurrent = true
    var didClose: () -> Void = {}
    private var isPlaced = false
    private var monitor: DismissalMonitor?
    private var isAsking = false

    init(_ id: PluginViewID, _ options: PluginWindowOptions, of plugin: ActivePlugin, store: PluginStore) {
        self.options = options
        page = PluginPage(
            id, options.content, title: options.title ?? plugin.manifest.name, of: plugin, store: store,
        )
        frame = options.isInDock ? PluginDockWindow(options) : PluginFloatingWindow(options)
        frame.setPage(.filled(with: PluginPageView(page: page)), page, hasBar: options.hasFrame, size: options.size)
        page.window = frame
        page.browser.willAsk = { [weak self] in self?.show() }
        if options.hidesOnBlur, let frame = frame as? PluginFloatingWindow {
            frame.didCancel = { [weak self] in self?.hide() }
        }
        frame.didClose = { [weak self] in self?.end() }
        follow(options)
        page.staysAwake = !options.isShown
    }

    /// Its size and its place are up to the user by now.
    func update(_ options: PluginWindowOptions, title: String) {
        page.content = options.content
        page.title = title
        frame.allowsResizing = options.isResizable
        follow(options)
    }

    private func follow(_ options: PluginWindowOptions) {
        frame.mayClose = { [weak self] in
            guard options.hasClose, let self, let service = page.plugin?.service, service.isReady else { return true }
            askToClose(service)
            return false
        }
    }

    private nonisolated struct Closing: Decodable {
        let isPrevented: Bool
    }

    /// Closes the window unless the program is against it. Without an answer, the
    /// user would otherwise never get rid of it.
    private func askToClose(_ service: PluginService) {
        guard !isAsking else { return }
        isAsking = true
        Task {
            let answer: Closing? = try? await service.request(
                "window.closing", ["id": page.id.id], until: .now + .seconds(2),
            )
            isAsking = false
            if answer?.isPrevented != true { close() }
        }
    }

    /// `place` is for this time only.
    func show(at place: CGRect? = nil) {
        if let place {
            frame.setFrame(place, display: true)
        } else if !isPlaced {
            isPlaced = true
            if !frame.setFrameUsingName(page.id.name) { frame.center() }
            frame.setFrameAutosaveName(page.id.name)
        }
        page.staysAwake = false
        if options.isInDock {
            WindowCoordinator.shared.track(frame)
        } else {
            frame.makeKeyAndOrderFront(nil)
            // Foo is not the active app.
            frame.orderFrontRegardless()
        }
        frame.focusPage()
        guard options.hidesOnBlur, monitor == nil else { return }
        monitor = DismissalMonitor(
            of: frame, staysOpen: { [page] in page.options.isPinned },
            // The program may want to hide the window itself with a click on an icon.
            isExcluded: { $0?.level == .statusBar }, dismiss: { [weak self] in self?.hide() },
        )
    }

    /// The page goes on.
    func hide() {
        monitor?.stop()
        monitor = nil
        page.staysAwake = true
        if options.isInDock { WindowCoordinator.shared.hide(frame) } else { frame.orderOut(nil) }
    }

    func close() {
        frame.close()
    }

    private func end() {
        monitor?.stop()
        monitor = nil
        page.end()
        didClose()
    }
}

// MARK: - Kinds of windows

/// What the windows of plugins have in common.
protocol PluginFrame: NSWindow {
    /// Whether a click on the button closes the window.
    var mayClose: () -> Bool { get set }
    var didClose: () -> Void { get set }
}

/// Foo becomes the active app with it and gets an icon in the Dock.
final class PluginDockWindow: NSWindow, PluginFrame {
    var mayClose: () -> Bool = { true }
    var didClose: () -> Void = {}

    init(_ options: PluginWindowOptions) {
        super.init(
            contentRect: .zero,
            styleMask: options.hasFrame ? [.titled, .closable, .miniaturizable, .fullSizeContentView] : [.borderless],
            backing: .buffered, defer: false,
        )
        allowsResizing = options.isResizable
        appearsInCaptures = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    @objc func windowShouldClose(_: NSWindow) -> Bool {
        mayClose()
    }

    override func close() {
        super.close()
        didClose()
    }
}

/// A window that does not activate Foo: the app before it has the keyboard again
/// when it closes. Something brings it back, so it needs no place in the Dock.
final class PluginFloatingWindow: NSPanel, PluginFrame {
    var mayClose: () -> Bool = { true }
    /// Escape, when neither the page nor an input method wants it.
    var didCancel: (() -> Void)?
    var didClose: () -> Void = {}
    /// Unless the user wants it on top.
    let standardLevel: NSWindow.Level

    /// `hidesOnBlur` windows are above others like a menu, and below the questions
    /// of Foo, menus and input methods.
    init(hasFrame: Bool = true, isResizable: Bool = true, hidesOnBlur: Bool = false) {
        standardLevel = hidesOnBlur ? .floating : .normal
        super.init(
            contentRect: .zero,
            styleMask: hasFrame ? [.titled, .closable, .fullSizeContentView, .nonactivatingPanel]
                : [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false,
        )
        allowsResizing = isResizable
        isFloatingPanel = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearsInCaptures = true
        level = standardLevel
        // Closing hides it already.
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    convenience init(_ options: PluginWindowOptions) {
        self.init(
            hasFrame: options.hasFrame, isResizable: options.isResizable, hidesOnBlur: options.hidesOnBlur,
        )
    }

    override var canBecomeKey: Bool {
        true
    }

    @objc func windowShouldClose(_: NSWindow) -> Bool {
        mayClose()
    }

    override func close() {
        super.close()
        didClose()
    }

    /// A panel would close with Escape, but the page may use it.
    override func cancelOperation(_: Any?) {
        didCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let didCancel { didCancel() } else { super.keyDown(with: event) }
    }
}

extension NSWindow {
    var allowsResizing: Bool {
        get { styleMask.contains(.resizable) }
        set { if newValue { styleMask.insert(.resizable) } else { styleMask.remove(.resizable) } }
    }

    /// Changes the size of the page, and leaves the title bar where it is.
    func setPageSize(width: Double?, height: Double?) {
        guard width != nil || height != nil, let page = (contentView as? PluginWindowContent)?.pageSize else { return }
        let size = PluginSize(width: width, height: height).orStandard(page)
        var frame = frame
        frame.size.width += size.width - page.width
        frame.size.height += size.height - page.height
        frame.origin.y -= size.height - page.height
        setFrame(frame, display: true)
    }

    /// Whether the user sees all of it. A window that others cover comes to the
    /// front first.
    var isInFront: Bool {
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
}
