import FooCore
import FooUI
import SwiftUI

struct ShortcutsPane: View {
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        SettingsPage(title: tr("Keyboard Shortcuts")) {
            ForEach(registry.modules.indices, id: \.self) { index in
                let module = registry.modules[index]
                let commands = module.commands.filter(\.isLasting)
                if let pane = module.settingsPane, !commands.isEmpty {
                    section(pane.title, commands)
                }
            }
            section(tr("General"), registry.modules.filter { $0.settingsPane == nil }.flatMap(\.commands))
            SettingsSection(
                footer: tr("Click a shortcut, then press the new keys. Press Esc to cancel."),
            ) {
                Button(tr("Restore Defaults"), action: registry.resetHotKeys)
            }
        }
    }

    private func section(_ title: String, _ commands: [FooCommand]) -> some View {
        SettingsSection(title) {
            ForEach(commands) { command in
                SettingsRow {
                    HStack(spacing: 10) {
                        Image(systemName: command.symbol)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, alignment: .center)
                        Text(command.title)
                            .font(.system(size: 13.5))
                    }
                } control: {
                    HotKeyRecorder(command)
                }
            }
        }
    }
}
