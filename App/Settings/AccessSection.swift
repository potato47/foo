import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Who may use the command line, and for what.
struct AccessSection: View {
    @State private var access = AccessControl.shared
    @State private var audit = AuditLog.shared
    @State private var edited: AccessEditor.Subject?
    @State private var isConfirmingReset = false

    var body: some View {
        Section {
            if let problem = access.problem {
                unreadable(problem)
            } else {
                row(tr("Without a token"), access.policy.scopesWithoutToken, subject: .withoutToken)
                ForEach(access.policy.tokens) { token in
                    row(token.name, token.scopes, details: [lastUse(of: token)], subject: .token(token))
                }
                LabeledContent {
                    Button(tr("New Token…")) { edited = .new }
                } label: {
                    Text(tr("Give a program rights of its own"))
                    Text(tr("Set the token as FOO_TOKEN in the environment of the program."))
                }
            }
            LabeledContent(tr("Who has used the command line")) {
                Button(tr("Show Calls…")) { AuditWindow.show() }
            }
        } header: {
            Text(tr("Access"))
        } footer: {
            Text(
                tr(
                    "Other programs of yours can find a token. It keeps scripts within limits, but it does not stop malware.",
                ),
            )
            .foregroundStyle(.secondary)
        }
        .onAppear(perform: audit.load)
        .sheet(item: $edited) { AccessEditor(subject: $0) }
    }

    private func row(
        _ title: String, _ scopes: Set<CommandScope>, details: [String] = [], subject: AccessEditor.Subject,
    ) -> some View {
        LabeledContent {
            Button(tr("Edit…")) { edited = subject }
                .accessibilityLabel(tr("Edit “\(title)”"))
        } label: {
            Text(verbatim: title)
            Text(verbatim: ([Self.summary(of: scopes)] + details).joined(separator: "\n"))
        }
    }

    private static func summary(of scopes: Set<CommandScope>) -> String {
        if scopes.isEmpty { return tr("Nothing allowed") }
        if scopes.count == CommandScope.allCases.count { return tr("Everything allowed") }
        return CommandScope.allCases.filter(scopes.contains).map(\.rawValue).joined(separator: ", ")
    }

    private func lastUse(of token: AccessPolicy.Token) -> String {
        guard let date = audit.lastUses[token.id] else {
            let isNew = token.created > .now.addingTimeInterval(-Double(AuditLog.days) * 86400)
            return isNew ? tr("Not used yet") : tr("Not used in the last \(AuditLog.days) days")
        }
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Localization.shared.locale)
        return tr("Last used \(date.formatted(style))")
    }

    @ViewBuilder private func unreadable(_ problem: String) -> some View {
        Label {
            Text(tr("Foo cannot read who may use the command line, so nobody can."))
            Text(verbatim: problem)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
        LabeledContent(tr("Another program may have changed this data.")) {
            Button(tr("Try Again"), action: access.load)
            Button(tr("Reset…")) { isConfirmingReset = true }
        }
        .confirmationDialog(tr("Reset access to the command line?"), isPresented: $isConfirmingReset) {
            Button(tr("Reset"), role: .destructive) {
                do { try access.reset() } catch { Toast.showError(error.localizedDescription) }
            }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("All tokens stop working. Programs that use them need new ones."))
        }
    }
}
