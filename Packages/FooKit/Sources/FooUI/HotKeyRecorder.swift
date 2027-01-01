import AppKit
import FooCore
import SwiftUI

/// Shows the shortcut of a command and records a new one when clicked.
public struct HotKeyRecorder: View {
    private let command: FooCommand
    @Environment(CommandRegistry.self) private var registry
    @Environment(\.colorScheme) private var colorScheme
    @State private var monitor: Any?

    public init(_ command: FooCommand) {
        self.command = command
    }

    private var isRecording: Bool {
        monitor != nil
    }

    public var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        let hasHotKey = registry.hotKey(for: command) != nil
        HStack(spacing: 6) {
            if let problem = registry.hotKeyProblems[command.id] {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(describe(problem))
                    .accessibilityLabel(describe(problem))
            }
            if hasHotKey {
                Button(tr("Clear"), systemImage: "xmark") {
                    stop()
                    registry.setHotKey(nil, for: command)
                }
                .font(.system(size: 11, weight: .medium))
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(.rect)
                .help(tr("Clear"))
            }
            Button(action: toggle) {
                Text(label)
                    .font(.system(size: 12.5, weight: hasHotKey || isRecording ? .medium : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isRecording ? AnyShapeStyle(.tint) : hasHotKey ? AnyShapeStyle(.primary) :
                        AnyShapeStyle(.secondary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minWidth: 88)
                    .background(palette.keycap, in: .rect(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(
                                isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(palette.cardBorder),
                                lineWidth: 1,
                            )
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(command.title)
            .accessibilityValue(label)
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
