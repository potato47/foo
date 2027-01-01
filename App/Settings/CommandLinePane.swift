import FooCore
import SwiftUI

struct CommandLinePane: View {
    @State private var settings = SettingsStore.shared
    @State private var isInstalled = CommandLineTool.isInstalled
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: settings.binding(.allowsCommandLine)) {
                    Text(tr("Allow control from the command line"))
                    Text(tr("Programs you run can then use the commands you turn on below."))
                }
            }
            AccessSection()
            Section {
                LabeledContent {
                    Button(isInstalled ? tr("Uninstall") : tr("Install"), action: toggle)
                } label: {
                    Text(verbatim: CommandLineTool.name).font(.body.monospaced())
                    Text(isInstalled ? tr("Installed in \(CommandLineTool.folder)") : tr("Not installed"))
                }
                if isInstalled, CommandLineTool.needsZshSetup {
                    LabeledContent {
                        Button(tr("Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(CommandLineTool.zshSetup, forType: .string)
                        }
                    } label: {
                        Text(tr("To complete commands with Tab in zsh, add this line to ~/.zshrc before compinit:"))
                        Text(verbatim: CommandLineTool.zshSetup).monospaced().textSelection(.enabled)
                    }
                }
            } footer: {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else {
                    Text(tr("The folder must be in your PATH. Completions for fish are installed as well."))
                        .foregroundStyle(.secondary)
                }
            }
            Section(tr("Examples")) {
                ForEach(examples, id: \.command) { example in
                    LabeledContent {
                        Text(verbatim: "\(CommandLineTool.name) \(example.command)")
                            .monospaced()
                            .textSelection(.enabled)
                    } label: {
                        Text(example.title)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var examples: [(title: String, command: String)] {
        [
            (tr("Copy an area"), "tool screenshot area --copy"),
            (tr("Read text on the screen"), "tool screenshot ocr"),
            (tr("Record for ten seconds"), "tool recording start screen --duration 10"),
            (tr("Convert a recording to GIF"), "tool recording export in.mp4 out.gif"),
            (tr("Preview a file"), "tool preview open README.md"),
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
