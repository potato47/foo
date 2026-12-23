import AppKit
import FooCore
import FooUI

/// The window of the search field. The app in front stays active, so typing
/// continues there after the panel has closed.
final class LauncherPanel: FloatingPanel {
    private let model: LauncherModel
    private let open: (LauncherItem) -> Void
    private let dismiss: () -> Void
    private var monitor: Any?
    private var area = CGRect.zero

    init(model: LauncherModel, open: @escaping (LauncherItem) -> Void, dismiss: @escaping () -> Void) {
        self.model = model
        self.open = open
        self.dismiss = dismiss
        super.init(level: .modalPanel, acceptsKeyboard: true)
        setContent(LauncherView(
            model: model,
            open: open,
            close: dismiss,
            didResize: { [weak self] in self?.place($0) },
        ))
    }

    /// Appears at once. A fade would only delay the first key that is visible.
    func show(on screen: NSScreen) {
        setAccessibilityTitle(tr("Search Apps and Commands"))
        area = screen.visibleFrame
        layOut()
        makeKeyAndOrderFront(nil)
        focusField()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismiss() }
    }

    /// Brings the content up to date, also while the panel is hidden.
    func layOut() {
        guard let contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        place(contentView.fittingSize)
    }

    /// The field stays in place while the list below it grows.
    private func place(_ size: CGSize) {
        let top = area.maxY - area.height * 0.2 + LauncherView.margin
        setFrame(CGRect(
            x: (area.midX - size.width / 2).rounded(), y: (top - size.height).rounded(),
            width: size.width, height: size.height,
        ), display: true)
    }

    private func focusField() {
        func field(in view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        makeFirstResponder(field(in: contentView))
    }

    override func close() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        // At once, so that it is not part of a screenshot.
        orderOut(nil)
        // Ends the composition of an input method.
        makeFirstResponder(nil)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { dismiss() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            model.showsNumbers = HotKey.Modifiers(event.modifierFlags) == .command
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard HotKey.Modifiers(event.modifierFlags) == .command else { return super.performKeyEquivalent(with: event) }
        let key = event.charactersIgnoringModifiers ?? ""
        if key == "\r" || key == "\u{3}" {
            guard let file = model.selected?.file else { return true }
            dismiss()
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else if let number = Int(key), (1 ... LauncherModel.limit).contains(number) {
            if model.results.indices.contains(number - 1) { open(model.results[number - 1]) }
        } else if key == "w" || key == "q" {
            // The panel looks like a part of the system, so ⌘Q must not quit Foo.
            dismiss()
        } else {
            return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
