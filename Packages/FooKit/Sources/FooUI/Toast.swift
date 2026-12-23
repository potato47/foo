import AppKit
import SwiftUI

/// A short message near the bottom of the screen, like the system volume bezel.
public enum Toast {
    private static var panel: FloatingPanel?
    private static var dismissal: Task<Void, Never>?

    public static func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        present(ToastView(symbol: symbol, message: message, action: nil), for: .seconds(1.6))
    }

    /// Stays until the next message, or until `dismiss()`.
    public static func showProgress(_ message: String, symbol: String) {
        present(ToastView(symbol: symbol, message: message, action: nil), for: .seconds(120))
    }

    /// A failure stays longer and can offer a way to fix it.
    public static func showError(_ message: String, action: (title: String, perform: () -> Void)? = nil) {
        let view = ToastView(symbol: "exclamationmark.triangle.fill", message: message, action: action.map { action in
            (action.title, {
                dismiss()
                action.perform()
            })
        })
        present(view, for: .seconds(action == nil ? 4 : 8))
    }

    public static func dismiss() {
        dismissal?.cancel()
        panel?.fadeOut()
        panel = nil
    }

    private static func present(_ view: ToastView, for duration: Duration) {
        dismissal?.cancel()
        panel?.orderOut(nil)

        let panel = FloatingPanel(level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1))
        panel.ignoresMouseEvents = view.action == nil
        panel.setContent(view.padding(24))
        guard let screen = NSScreen.withPointer else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 60))
        panel.fadeIn()
        self.panel = panel
        NSAccessibility.announce(view.message)
        dismissal = Task {
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { dismiss() }
        }
    }
}

private struct ToastView: View {
    let symbol: String
    let message: String
    let action: (title: String, perform: () -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
            Text(message)
                .font(.callout.weight(.medium))
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.title, action: action.perform)
                    .buttonStyle(.glassProminent)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 480)
        .fixedSize()
        .panelGlass(in: .capsule)
    }
}

public extension NSAccessibility {
    /// Lets VoiceOver say something that does not have the keyboard.
    static func announce(_ message: String) {
        post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

public extension NSScreen {
    /// The screen the user is looking at.
    static var withPointer: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? main
    }

    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
}
