import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Which modules the command line may use.
struct AccessSection: View {
    @State private var access = AccessControl.shared
    @State private var isConfirmingReset = false

    var body: some View {
        if let problem = access.problem {
            SettingsSection { unreadable(problem) }
        } else {
            SettingsSection(tr("Tools")) {
                ForEach(APIModule.allCases.filter(\.isTool), id: \.self, content: row)
            }
            SettingsSection(
                tr("Other Commands"),
                footer: tr(
                    "This applies to every program you run. Plugins ask for what they use when you turn them on.",
                ),
            ) {
                ForEach(APIModule.allCases.filter { !$0.isTool }, id: \.self, content: row)
            }
        }
        SettingsSection {
            SettingsRow(tr("Who has used the command line")) {
                Button(tr("Show Calls…")) { AuditWindow.show() }
            }
        }
    }

    private func row(_ module: APIModule) -> some View {
        Toggle(isOn: isAllowed(module)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(module.title).font(.system(size: 13.5))
                    Text(verbatim: module.commandLine)
                        .font(.system(size: 11.5).monospaced())
                        .foregroundStyle(.tertiary)
                }
                Text(module.note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func isAllowed(_ module: APIModule) -> Binding<Bool> {
        Binding { access.policy.modules.contains(module) } set: { isAllowed in
            attempt { try access.set(module, isAllowed: isAllowed) }
        }
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { Toast.showError(error.localizedDescription) }
    }

    @ViewBuilder private func unreadable(_ problem: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Foo cannot read who may use the command line, so nobody can."))
                    .font(.system(size: 13.5))
                Text(verbatim: problem)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        SettingsRow(tr("Another program may have changed this data.")) {
            HStack(spacing: 8) {
                Button(tr("Try Again"), action: access.load)
                Button(tr("Reset…")) { isConfirmingReset = true }
            }
        }
        .confirmationDialog(tr("Reset access to the command line?"), isPresented: $isConfirmingReset) {
            Button(tr("Reset"), role: .destructive) { attempt(access.reset) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Screenshots, recordings and AI models are turned off again."))
        }
    }
}

private extension APIModule {
    var isTool: Bool {
        switch self {
        case .screenshot, .recording, .preview, .speech: true
        case .ui, .ai, .plugin, .app: false
        }
    }

    var title: String {
        switch self {
        case .screenshot: tr("Screenshots")
        case .recording: tr("Recordings")
        case .preview: tr("Preview")
        case .speech: tr("Speech")
        case .ui: tr("Questions")
        case .ai: tr("AI Models")
        case .plugin: tr("Plugins")
        case .app: tr("Foo Itself")
        }
    }

    /// What the user should know before turning it on.
    var note: String {
        switch self {
        case .screenshot:
            tr("Every program you run can then see the screen at any time. macOS does not ask again.")
        case .recording:
            tr("Every program you run can then record the screen and sound at any time. macOS does not ask again.")
        case .preview: tr("Show you files and folders in a window.")
        case .speech: tr("Read text aloud.")
        case .ui: tr("Show messages and ask you something.")
        case .ai: tr("With your accounts, which may cost money.")
        case .plugin: tr(
                "Call, install, update, uninstall and restart plugins. New ones run only after you turn them on, and only you can update those that are on.",
            )
        case .app: tr("Read and change settings, but not this page, accounts or plugins.")
        }
    }
}
