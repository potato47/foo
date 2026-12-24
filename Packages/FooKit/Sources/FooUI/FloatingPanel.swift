import AppKit
import FooCore
import SwiftUI

/// A transparent panel above other apps that does not activate Foo.
open class FloatingPanel: NSPanel {
    private let acceptsKeyboard: Bool
    /// Screenshots with a shortcut show the panel. Recordings and `foo` leave it
    /// out, unlike windows with `appearsInCaptures`.
    public var appearsInScreenshots = false

    /// The windows of Foo that belong in a screenshot with a shortcut.
    public static var windowsInScreenshots: Set<CGWindowID> {
        let panels = NSApp.windows.compactMap { window -> CGWindowID? in
            guard let panel = window as? FloatingPanel, panel.appearsInScreenshots, panel.isVisible else { return nil }
            return CGWindowID(panel.windowNumber)
        }
        return windowsInCaptures.union(panels)
    }

    public init(level: NSWindow.Level = .floating, acceptsKeyboard: Bool = false) {
        self.acceptsKeyboard = acceptsKeyboard
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false,
        )
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }

    override open var canBecomeKey: Bool {
        acceptsKeyboard
    }

    override open var canBecomeMain: Bool {
        false
    }

    /// Installs SwiftUI content that decides the size of the panel.
    public func setContent(_ content: some View) {
        let host = FirstClickHostingView(rootView: content.fooTheme())
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        // Its size is wrong until the first layout.
        host.layoutSubtreeIfNeeded()
        setContentSize(host.fittingSize)
    }

    /// Moves the keyboard to the first text field, if there is one.
    public func focusTextField() {
        func field(in view: NSView) -> NSView? {
            if let field = view as? NSTextField, field.isEditable { return field }
            if let text = view as? NSTextView, text.isEditable { return text }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        if let field = contentView.flatMap(field) { makeFirstResponder(field) }
    }

    /// Fades the panel in, or shows it at once when motion is reduced.
    public func fadeIn(duration: TimeInterval = 0.18) {
        alphaValue = 0
        if acceptsKeyboard { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
        animate(duration) { self.animator().alphaValue = 1 }
    }

    public func fadeOut(duration: TimeInterval = 0.15, then completion: @escaping @MainActor () -> Void = {}) {
        // It is on its way out, so a screenshot taken now must not show it.
        appearsInScreenshots = false
        animate(duration) {
            self.animator().alphaValue = 0
        } completion: {
            self.orderOut(nil)
            completion()
        }
    }

    private func animate(
        _ duration: TimeInterval,
        _ changes: () -> Void,
        completion: @escaping @MainActor () -> Void = {},
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : duration
            changes()
        } completionHandler: {
            MainActor.assumeIsolated(completion)
        }
    }
}

/// Reacts to the first click even though its window is not key.
public final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override public func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }
}
