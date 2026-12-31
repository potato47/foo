import AppKit
import SwiftUI

/// Opens regular windows and shows the Dock icon only while there is one.
public final class WindowCoordinator: NSObject, NSWindowDelegate {
    public static let shared = WindowCoordinator()

    private var windows: [String: NSWindow] = [:]
    private var closeHandlers: [ObjectIdentifier: () -> Void] = [:]

    /// Shows the window with this identifier, creating it if necessary.
    public func show(id: String, make: () -> NSWindow) {
        if let window = windows[id] {
            present(window)
            return
        }
        let window = make()
        windows[id] = window
        track(window) { [weak self] in self?.windows[id] = nil }
    }

    /// Whether `show` would bring a window back instead of creating it. This
    /// includes a window in the Dock.
    public func isOpen(id: String) -> Bool {
        windows[id] != nil
    }

    /// Shows a window that may exist more than once, such as an editor.
    public func track(_ window: NSWindow, onClose: @escaping () -> Void = {}) {
        window.isReleasedWhenClosed = false
        window.delegate = self
        closeHandlers[ObjectIdentifier(window)] = onClose
        present(window)
    }

    private func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // macOS may refuse to activate Foo when the command line tool asks for a
        // window. It would then stay behind the app that is in front.
        window.orderFrontRegardless()
    }

    /// Takes a window from the screen that `track` may show again. Foo leaves the
    /// Dock with the last one.
    public func hide(_ window: NSWindow) {
        window.orderOut(nil)
        closeHandlers[ObjectIdentifier(window)] = nil
        updateDock()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        closeHandlers.removeValue(forKey: ObjectIdentifier(window))?()
        updateDock()
    }

    private func updateDock() {
        if closeHandlers.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

public extension NSWindow {
    /// A titled window with SwiftUI content. Without a title, the content sets
    /// it with `navigationTitle`. Captures show it, as the user expects of any
    /// regular window.
    static func hosting(
        _ content: some View,
        title: String? = nil,
        size: CGSize,
        style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    ) -> NSWindow {
        let controller = NSHostingController(rootView: content.fooTheme())
        controller.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: controller)
        window.styleMask = style
        if let title { window.title = title }
        window.setContentSize(size)
        window.center()
        window.appearsInCaptures = true
        return window
    }
}
