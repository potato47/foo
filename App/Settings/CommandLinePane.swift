import FooCore
import FooUI
import SwiftUI

struct CommandLinePane: View {
    @State private var settings = SettingsStore.shared
    @State private var isInstalled = CommandLineTool.isInstalled
    @State private var problem: String?

    var body: some View {
        SettingsPage(title: tr("Command Line")) {
            SettingsSection {
                SettingsToggleRow(
                    tr("Allow control from the command line"),
                    subtitle: tr("Programs you run can then use the commands you turn on below."),
                    isOn: settings.binding(.allowsCommandLine),
                )
            }

            AccessSection()

            SettingsSection {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: CommandLineTool.name).font(.system(size: 13.5).monospaced())
                        Text(isInstalled ? tr("Installed in \(CommandLineTool.folder)") : tr("Not installed"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } control: {
                    Button(isInstalled ? tr("Uninstall") : tr("Install"), action: toggle)
                }
                if isInstalled, CommandLineTool.needsZshSetup {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("To complete commands with Tab in zsh, add this line to ~/.zshrc before compinit:"))
                                .font(.system(size: 12.5))
                            Text(verbatim: CommandLineTool.zshSetup)
                                .font(.system(size: 12).monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    } control: {
                        Button(tr("Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(CommandLineTool.zshSetup, forType: .string)
                        }
                    }
                }
            } footer: {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else {
                    Text(tr("The folder must be in your PATH. Completions for fish are installed as well."))
                }
            }

            SettingsSection(tr("Examples")) {
                ForEach(examples, id: \.command) { example in
                    SettingsRow(example.title) {
                        Text(verbatim: "\(CommandLineTool.name) \(example.command)")
                            .font(.system(size: 12.5).monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var examples: [(title: String, command: String)] {
        [
            (tr("Copy an area"), "tool screenshot area --copy"),
            (tr("Read text on the screen"), "tool screenshot ocr"),
            (tr("Record for ten seconds"), "tool recording start screen --duration 10"),
            (tr("Convert a recording to GIF"), "tool recording export in.mp4 out.gif"),
            (tr("Preview a file"), "tool preview open README.md"),
            (tr("Read a text aloud"), "tool speech say \"Finished\""),
            (tr("Ask a question from a script"), "ui confirm \"Continue?\""),
            (tr("Show all commands"), "--help"),
        ]
    }

    private func toggle() {
        problem = nil
        do {
            if isInstalled {
                try CommandLineTool.uninstall()
            } else {
                try CommandLineTool.install()
                settings[.allowsCommandLine] = true
            }
        } catch {
            problem = error.localizedDescription
        }
        isInstalled = CommandLineTool.isInstalled
    }
}
