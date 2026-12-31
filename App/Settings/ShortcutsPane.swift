import FooCore
import FooUI
import SwiftUI

struct ShortcutsPane: View {
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        Form {
            ForEach(registry.modules.indices, id: \.self) { index in
                let module = registry.modules[index]
                let commands = module.commands.filter(\.isLasting)
                if let pane = module.settingsPane, !commands.isEmpty {
                    section(pane.title, commands)
                }
            }
            section(tr("General"), registry.modules.filter { $0.settingsPane == nil }.flatMap(\.commands))
            Section {
                Button(tr("Restore Defaults"), action: registry.resetHotKeys)
            } footer: {
                Text(tr("Click a shortcut, then press the new keys. Press Esc to cancel."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func section(_ title: String, _ commands: [FooCommand]) -> some View {
        Section(title) {
            ForEach(commands) { command in
                LabeledContent {
                    HotKeyRecorder(command)
                } label: {
                    Label {
                        Text(command.title)
                    } icon: {
                        Image(systemName: command.symbol).frame(width: 22)
                    }
                }
            }
        }
    }
}
