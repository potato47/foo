import AppKit
import FooCore

/// An icon in the menu bar with a panel below it, and a menu for a secondary click.
public final class StatusItemPanel: NSObject {
    /// What the owner decides.
    public struct Content {
        /// Runs each time the panel opens. The same panel may come back. Without
        /// one, every click shows the menu.
        let panel: (() -> FloatingPanel)?
        public let menu: () async -> NSMenu
        /// Space around the content for its shadow.
        let margin: CGFloat
        /// The panel is used again with what is in it, so it does not fade out. It
        /// also handles Escape itself, because the content may need the key.
        let isPersistent: Bool
        /// A click somewhere else leaves the panel open.
        let staysOpen: () -> Bool

        public init(
            margin: CGFloat = 0, isPersistent: Bool = false, staysOpen: @escaping () -> Bool = { false },
            menu: @escaping () async -> NSMenu, panel: (() -> FloatingPanel)? = nil,
        ) {
            self.margin = margin
            self.isPersistent = isPersistent
            self.staysOpen = staysOpen
            self.menu = menu
            self.panel = panel
        }
    }

    public let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// Set before the icon can be used.
    public var content: Content?
    /// Runs for a click on the icon instead of opening the panel, if there is one.
    public var action: (() -> Void)?
    /// Runs when files are dropped on the icon.
    public var didReceiveFiles: (([URL]) -> Void)? {
        didSet {
            guard let button = item.button, target == nil else { return }
            let target = FileDropTarget(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            target.didReceive = { [weak self] in self?.didReceiveFiles?($0) }
            button.addSubview(target)
            self.target = target
        }
    }

    private weak var target: FileDropTarget?
    private var panel: FloatingPanel?
    private var anchor: (frame: CGRect, screen: NSScreen)?
    private var clicks: Any?
    private var monitor: DismissalMonitor?
    private var isShowingMenu = false

    /// macOS remembers the place of the icon by its name.
    public init(autosaveName: String) {
        super.init()
        item.autosaveName = autosaveName
        item.expandedInterfaceDelegate = self
        item.button?.imagePosition = .imageLeading

        clicks = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, event.window != nil, event.window === item.button?.window else { return event }
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            showMenu()
            return nil
        }
    }

    /// Takes the icon away for good.
    public func remove() {
        close()
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        NSStatusBar.system.removeStatusItem(item)
    }

    // MARK: Menu

    private func showMenu() {
        guard !isShowingMenu, let content else { return }
        close()
        isShowingMenu = true
        // Its content may take a moment.
        item.button?.highlight(true)
        Task {
            nonisolated(unsafe) let menu = await content.menu()
            // The menu has a loop of its own. In a task, nothing else on the main
            // actor would go on until it closes.
            RunLoop.main.perform(inModes: [.common]) { [self] in
                MainActor.assumeIsolated { open(menu) }
            }
        }
    }

    private func open(_ menu: NSMenu) {
        defer {
            item.button?.highlight(false)
            isShowingMenu = false
            item.expandedInterfaceSession?.cancel()
        }
        // The icon may have gone in the meantime.
        guard clicks != nil, let button = item.button else { return }
        // Like the panel. A menu that touches the menu bar scrolls, and hides its first item.
        let icon = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let limit = button.window?.screen?.visibleFrame.maxY ?? icon.minY
        menu.popUp(positioning: nil, at: CGPoint(x: icon.minX, y: min(icon.minY, limit) - 6), in: nil)
    }

    // MARK: Panel

    public var isOpen: Bool {
        panel != nil
    }

    public func toggle() {
        if isOpen { close() } else { show() }
    }

    /// Closes the panel, for example because a command starts.
    public func close() {
        // First, because ending the session fades the panel out, and a
        // screenshot would show it.
        dismiss(animated: false)
        item.expandedInterfaceSession?.cancel()
    }

    /// Also works without a click on the icon.
    public func show() {
        guard panel == nil, let makePanel = content?.panel, let anchor = findAnchor() else { return }
        self.anchor = anchor
        let panel = makePanel()
        self.panel = panel
        place(panel.frame.size)
        panel.fadeIn(duration: 0.12)
        watchForDismissal(of: panel)
    }

    /// The frame of the icon, or nil while macOS hides it because the menu bar
    /// is full.
    private var visibleFrame: (frame: CGRect, screen: NSScreen)? {
        guard let window = item.button?.window, let screen = window.screen,
              window.occlusionState.contains(.visible), screen.frame.contains(window.frame) else { return nil }
        return (window.frame, screen)
    }

    /// The icon, or the corner of the display while macOS hides it.
    private func findAnchor() -> (frame: CGRect, screen: NSScreen)? {
        if let visibleFrame { return visibleFrame }
        guard let screen = NSScreen.withPointer else { return nil }
        return (CGRect(x: screen.visibleFrame.maxX, y: screen.visibleFrame.maxY, width: 0, height: 0), screen)
    }

    /// The content may change its size while it is open. The top edge stays
    /// below the menu bar.
    public func place(_ size: CGSize) {
        guard let panel, let anchor else { return }
        panel.setFrame(frame(size, below: anchor), display: true)
    }

    /// Where a window of this size belongs when it opens for the first time.
    public func frameBelowIcon(_ size: CGSize) -> CGRect? {
        findAnchor().map { frame(size, below: $0) }
    }

    private func frame(_ size: CGSize, below anchor: (frame: CGRect, screen: NSScreen)) -> CGRect {
        let margin = content?.margin ?? 0
        let limits = anchor.screen.visibleFrame
        // The content decides its size without knowing the display.
        let size = CGSize(
            width: min(size.width, limits.width - 16 + 2 * margin),
            height: min(size.height, limits.height - 14 + 2 * margin),
        )
        let x = min(
            max(anchor.frame.midX - size.width / 2, limits.minX + 8 - margin),
            limits.maxX - 8 + margin - size.width,
        )
        let top = min(anchor.frame.minY, limits.maxY) - 6 + margin
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    private func dismiss(animated: Bool) {
        monitor?.stop()
        monitor = nil
        guard let panel else { return }
        self.panel = nil
        if animated, content?.isPersistent != true { panel.fadeOut() } else { panel.orderOut(nil) }
    }

    /// Escape and clicks anywhere else close the panel, like a menu.
    private func watchForDismissal(of panel: FloatingPanel) {
        monitor = DismissalMonitor(
            of: panel, staysOpen: { [weak self] in self?.content?.staysOpen() == true },
            // The system handles a click on the icon itself.
            isExcluded: { [weak self] window in window != nil && window === self?.item.button?.window },
            escape: content?.isPersistent == true ? nil : { [weak self] in self?.close() },
            dismiss: { [weak self] in self?.close() },
        )
    }
}

extension StatusItemPanel: @MainActor NSStatusItemExpandedInterfaceDelegate {
    public func statusItem(_: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        // macOS also begins a session for a secondary click.
        guard !isShowingMenu else { return }
        if let action {
            // Otherwise the icon would stay highlighted.
            session.cancel()
            return action()
        }
        guard content?.panel != nil else { return showMenu() }
        show()
    }

    public func statusItemDidEndExpandedInterfaceSession(_: NSStatusItem, animated: Bool) {
        dismiss(animated: animated)
    }
}

/// Takes files, and leaves clicks to the button below it.
private final class FileDropTarget: NSView {
    var didReceive: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError()
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draggingEntered(_: any NSDraggingInfo) -> NSDragOperation {
        (superview as? NSButton)?.highlight(true)
        return .copy
    }

    override func draggingExited(_: (any NSDraggingInfo)?) {
        (superview as? NSButton)?.highlight(false)
    }

    override func draggingEnded(_: any NSDraggingInfo) {
        (superview as? NSButton)?.highlight(false)
    }

    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let files = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        guard !files.isEmpty else { return false }
        didReceive(files)
        return true
    }
}
