import AppKit
import FooCore

/// An icon in the menu bar with a panel below it, and a menu for a secondary click.
public final class StatusItemPanel: NSObject {
    /// What the owner decides.
    public struct Content {
        /// Runs each time the panel opens. The same panel may come back.
        let panel: () -> FloatingPanel
        let menu: () -> NSMenu
        /// Space around the content for its shadow.
        let margin: CGFloat
        /// The panel is used again with what is in it, so it does not fade out. It
        /// also handles Escape itself, because the content may need the key.
        let isPersistent: Bool
        /// A click somewhere else leaves the panel open.
        let staysOpen: () -> Bool

        public init(
            margin: CGFloat = 0, isPersistent: Bool = false, staysOpen: @escaping () -> Bool = { false },
            menu: @escaping () -> NSMenu, panel: @escaping () -> FloatingPanel,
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
    private var panel: FloatingPanel?
    private var anchor: (frame: CGRect, screen: NSScreen)?
    private var clicks: Any?
    private var monitors: [Any] = []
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
        close()
        guard let button = item.button, let menu = content?.menu() else { return }
        isShowingMenu = true
        button.highlight(true)
        // Returns when the menu has closed.
        // Like the panel. A menu that touches the menu bar scrolls, and hides its first item.
        let icon = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let limit = button.window?.screen?.visibleFrame.maxY ?? icon.minY
        menu.popUp(positioning: nil, at: CGPoint(x: icon.minX, y: min(icon.minY, limit) - 6), in: nil)
        button.highlight(false)
        isShowingMenu = false
        item.expandedInterfaceSession?.cancel()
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
        guard panel == nil, let content, let anchor = findAnchor() else { return }
        self.anchor = anchor
        let panel = content.panel()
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
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let panel else { return }
        self.panel = nil
        if animated, content?.isPersistent != true { panel.fadeOut() } else { panel.orderOut(nil) }
    }

    /// Escape and clicks anywhere else close the panel, like a menu.
    private func watchForDismissal(of panel: FloatingPanel) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            guard let self, !staysOpen, !Self.isAbove(panel, NSEvent.mouseLocation) else { return }
            close()
        }
        let inside = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53, event.window === panel, content?.isPersistent != true else { return event }
                close()
                return nil
            }
            // The system handles a click on the icon itself.
            guard !staysOpen, event.window !== item.button?.window, !Self.belongs(event.window, to: panel),
                  // A question of Foo. The content may have asked it, and waits for the answer.
                  event.window?.level != .modalPanel
            else { return event }
            close()
            return event
        }
        monitors = [outside, inside].compactMap(\.self)
    }

    private var staysOpen: Bool {
        // A question of the content would disappear together with the panel.
        content?.staysOpen() == true || panel?.attachedSheet != nil
    }

    private static func belongs(_ window: NSWindow?, to panel: NSWindow) -> Bool {
        var next = window
        while let window = next {
            if window === panel { return true }
            next = window.sheetParent ?? window.parent
        }
        return false
    }

    /// Whether the window of another program at this point covers the panel, such
    /// as the candidates of an input method. A click there is part of typing.
    private static func isAbove(_ panel: NSWindow, _ point: CGPoint) -> Bool {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0, let id = CGWindowID(exactly: number),
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[CFString: Any]],
              let layer = info.first?[kCGWindowLayer] as? Int else { return false }
        // The menu bar and the Dock are no part of it, even if the panel is below them.
        return layer > max(panel.level.rawValue, NSWindow.Level.statusBar.rawValue)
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
        show()
    }

    public func statusItemDidEndExpandedInterfaceSession(_: NSStatusItem, animated: Bool) {
        dismiss(animated: animated)
    }
}
