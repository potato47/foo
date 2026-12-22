import FooCore
import FooUI
import SwiftUI

/// Counts down in the middle of the screen before a capture.
public enum Countdown {
    /// Returns when the time is over. Cancelling the task stops it.
    public static func run(seconds: Int) async throws {
        guard seconds > 0 else { return }
        let model = CountdownModel(remaining: seconds)
        let panel = CountdownPanel(level: .statusBar, acceptsKeyboard: true)
        let task = Task {
            while model.remaining > 0 {
                try await Task.sleep(for: .seconds(1))
                model.remaining -= 1
            }
        }
        panel.onCancel = { task.cancel() }
        panel.setContent(CountdownView(model: model))
        if let screen = NSScreen.withPointer {
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2))
        }
        panel.fadeIn()
        defer { panel.orderOut(nil) }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

private final class CountdownPanel: FloatingPanel {
    var onCancel: () -> Void = {}
    override func cancelOperation(_: Any?) {
        onCancel()
    }
}

@Observable
private final class CountdownModel {
    var remaining: Int
    init(remaining: Int) {
        self.remaining = remaining
    }
}

private struct CountdownView: View {
    let model: CountdownModel

    var body: some View {
        VStack(spacing: 2) {
            Text(model.remaining, format: .number)
                .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: model.remaining)
            Text(tr("Esc to cancel"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 140, height: 140)
        .panelGlass(in: .rect(cornerRadius: 36))
        .padding(20)
    }
}
