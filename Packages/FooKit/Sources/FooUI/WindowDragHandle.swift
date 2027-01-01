import AppKit
import SwiftUI

/// Moves the window on drag and zooms or minimizes on double click according to
/// the system preference, for custom headers that sit over a transparent title bar.
public struct WindowDragHandle: NSViewRepresentable {
    private final class Handle: NSView {
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { return window.performDrag(with: event) }
            // What the user has chosen in System Settings › Desktop & Dock.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": if window.styleMask.contains(.miniaturizable) { window.miniaturize(nil) }
            default: window.zoom(nil)
            }
        }
    }

    public init() {}

    public func makeNSView(context _: Context) -> NSView {
        Handle()
    }

    public func updateNSView(_: NSView, context _: Context) {}
}
