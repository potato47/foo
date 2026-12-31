import AppKit

/// Notices when the user turns to something else, which closes a panel like a menu.
public final class DismissalMonitor {
    private var monitors: [Any] = []

    /// `isExcluded` gets the window of Foo that was clicked. `escape` is nil if the
    /// panel handles the key itself, because its content may need it.
    public init(
        of panel: NSWindow, staysOpen: @escaping () -> Bool, isExcluded: @escaping (NSWindow?) -> Bool,
        escape: (() -> Void)? = nil, dismiss: @escaping () -> Void,
    ) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        /// A question of the content would disappear together with the panel.
        func isKept() -> Bool {
            staysOpen() || panel.attachedSheet != nil
        }
        let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { _ in
            guard !isKept(), !Self.isAbove(panel, NSEvent.mouseLocation) else { return }
            dismiss()
        }
        let inside = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { event in
            if event.type == .keyDown {
                guard event.keyCode == 53, event.window === panel, let escape else { return event }
                escape()
                return nil
            }
            guard !isKept(), !isExcluded(event.window), !Self.belongs(event.window, to: panel),
                  // A question of Foo. The content may have asked it, and waits for the answer.
                  event.window?.level != .modalPanel
            else { return event }
            dismiss()
            return event
        }
        monitors = [outside, inside].compactMap(\.self)
    }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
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
