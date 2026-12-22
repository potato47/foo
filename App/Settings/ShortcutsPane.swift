import FooCore
import FooUI
import SwiftUI

struct ShortcutsPane: View {
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        Form {
            ForEach(registry.modules.indices, id: \.self) { index in
                let module = registry.modules[index]
                if !module.commands.isEmpty {
                    Section(module.settingsPane?.title ?? tr("General")) {
                        ForEach(module.commands) { command in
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
            Section {
                Button(tr("Restore Defaults"), action: registry.resetHotKeys)
            } footer: {
                Text(tr("Click a shortcut, then press the new keys. Press Esc to cancel."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
