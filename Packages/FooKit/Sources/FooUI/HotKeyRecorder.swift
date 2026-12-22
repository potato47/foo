import AppKit
import FooCore
import SwiftUI

/// Shows the shortcut of a command and records a new one when clicked.
public struct HotKeyRecorder: View {
    private let command: FooCommand
    @Environment(CommandRegistry.self) private var registry
    @State private var monitor: Any?

    public init(_ command: FooCommand) {
        self.command = command
    }

    private var isRecording: Bool {
        monitor != nil
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let problem = registry.hotKeyProblems[command.id] {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(describe(problem))
                    .accessibilityLabel(describe(problem))
            }
            Button(action: toggle) {
                Text(label)
                    .monospacedDigit()
                    .foregroundStyle(isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(minWidth: 92)
            }
            .accessibilityLabel(command.title)
            .accessibilityValue(label)
            Button(tr("Clear"), systemImage: "xmark.circle.fill") {
                stop()
                registry.setHotKey(nil, for: command)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .opacity(registry.hotKey(for: command) == nil ? 0 : 1)
            .disabled(registry.hotKey(for: command) == nil)
        }
        .onDisappear(perform: stop)
    }

    private var label: String {
        if isRecording { return tr("Type Shortcut…") }
        return registry.hotKey(for: command)?.displayText ?? tr("None")
    }

    private func describe(_ problem: CommandRegistry.HotKeyProblem) -> String {
        switch problem {
        case .usedBySystem: tr("macOS already uses this shortcut.")
        case .unavailable: tr("Another app already uses this shortcut.")
        case let .usedByCommand(id): tr("“\(registry.command(id)?.title ?? id)” already uses this shortcut.")
        }
    }

    private func toggle() {
        if isRecording { stop() } else { start() }
    }

    private func start() {
        // A registered shortcut would run instead of being recorded.
        registry.suspendHotKeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            guard event.type == .keyDown else {
                stop()
                return event
            }
            if event.keyCode == 53, HotKey.Modifiers(event.modifierFlags).isEmpty { // Escape
                stop()
            } else if let hotKey = HotKey(event: event) {
                registry.setHotKey(hotKey, for: command)
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        registry.updateHotKeys()
    }
}
