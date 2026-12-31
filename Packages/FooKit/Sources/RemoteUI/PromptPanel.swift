import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Shows one prompt and waits for its answer.
final class PromptSession<Answer: Sendable> {
    private var continuation: CheckedContinuation<Answer, any Error>?
    private var panel: PromptPanel?

    func run(
        _ question: Question, _ makePrompt: (@escaping (Answer?) -> Void) -> any Prompt,
    ) async throws -> Answer {
        guard let screen = NSScreen.withPointer else { throw FooError.failed(tr("There is no display.")) }
        let panel = PromptPanel(question: question, prompt: makePrompt { [weak self] in self?.finish($0) })
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.panel = panel
                panel.show(on: screen)
            }
        } onCancel: {
            Task { @MainActor in self.finish(nil) }
        }
    }

    /// Nil when the user cancelled, or when the caller is gone.
    private func finish(_ answer: Answer?) {
        guard let continuation else { return }
        self.continuation = nil
        // At once, so that typing continues in the app in front.
        panel?.orderOut(nil)
        panel = nil
        if let answer {
            continuation.resume(returning: answer)
        } else {
            continuation.resume(throwing: FooError.cancelled)
        }
    }
}

/// The window of a prompt. The app in front stays active. A click elsewhere
/// does not close it, because the answer may be in another window.
class PromptPanel: FloatingPanel {
    private let prompt: any Prompt
    private var keys = KeyGuard()
    private var area = CGRect.zero

    init(question: Question, prompt: any Prompt) {
        self.prompt = prompt
        super.init(level: .modalPanel, acceptsKeyboard: true)
        // The caller would wait for something nobody can see.
        canHide = false
        setAccessibilityTitle(question.message)
        setContent(PromptView(question: question, prompt: prompt) { [weak self] in self?.place($0) })
    }

    func show(on screen: NSScreen) {
        area = screen.visibleFrame
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        // As high as the search field.
        let top = area.maxY - area.height * 0.2 + PromptView.margin
        setFrameTopLeftPoint(CGPoint(x: (area.midX - size.width / 2).rounded(), y: top.rounded()))
        place(size)
        fadeIn(duration: 0.12)
        focusTextField()
        keys = KeyGuard()
    }

    /// Keeps the top edge, also after the user has moved the panel.
    private func place(_ size: CGSize) {
        guard area != .zero else { return }
        var origin = CGPoint(x: frame.minX, y: frame.maxY - size.height)
        // The buttons have to stay on the screen.
        if !isVisible { origin.y = max(origin.y, area.minY - PromptView.margin) }
        setFrame(CGRect(origin: origin, size: size), display: true)
    }

    /// Arrives here when nothing in the panel uses the click.
    override func mouseDown(with event: NSEvent) {
        performDrag(with: event)
    }

    // MARK: Keyboard

    /// The keyboard can also come back by itself, for example when the search
    /// field closes. After a click the user knows where it is.
    override func becomeKey() {
        super.becomeKey()
        if NSApp.currentEvent?.type != .leftMouseDown { keys = KeyGuard() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !keys.accepts(at: event.timestamp) { return }
        // Scroll views ignore a click that only brings the keyboard back, so
        // the text of the question would not move the panel.
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard keys.accepts(at: event.timestamp) else { return true }
        guard HotKey.Modifiers(event.modifierFlags) == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": prompt.handle(.commit)
        // The panel looks like a part of the system, so ⌘Q must not quit Foo.
        case "w", "q", ".": prompt.cancel()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Arrives here when no text field has the keyboard.
    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func cancelOperation(_: Any?) {
        prompt.cancel()
    }

    override func insertNewline(_: Any?) {
        prompt.handle(.submit)
    }

    override func moveLeft(_: Any?) {
        prompt.handle(.left)
    }

    override func moveRight(_: Any?) {
        prompt.handle(.right)
    }

    override func insertTab(_: Any?) {
        prompt.handle(.right)
    }

    override func insertBacktab(_: Any?) {
        prompt.handle(.left)
    }
}
