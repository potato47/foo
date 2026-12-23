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

    init(model: LauncherModel, open: @escaping (LauncherItem) -> Void, dismiss: @escaping () -> Void) {
        self.model = model
        self.open = open
        self.dismiss = dismiss
        super.init(level: .modalPanel, acceptsKeyboard: true)
        setAccessibilityTitle(tr("Search Apps and Commands"))
    }

    func show(on screen: NSScreen) {
        let area = screen.visibleFrame
        // The field stays in place while the list below it grows.
        let top = area.maxY - area.height * 0.2 + LauncherView.margin
        let place = { [weak self] (size: CGSize) in
            guard let self else { return }
            setFrame(CGRect(
                x: (area.midX - size.width / 2).rounded(), y: (top - size.height).rounded(),
                width: size.width, height: size.height,
            ), display: true)
        }
        setContent(LauncherView(model: model, open: open, close: dismiss, didResize: place))
        place(frame.size)
        fadeIn(duration: 0.1)
        focusField()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismiss() }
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
