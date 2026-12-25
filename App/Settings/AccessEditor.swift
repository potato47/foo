import FooCore
import FooProtocol
import SwiftUI

/// Changes what one caller may do, or creates a token.
struct AccessEditor: View {
    enum Subject: Identifiable {
        case withoutToken
        case token(AccessPolicy.Token)
        case new

        var id: String {
            switch self {
            case .withoutToken: "none"
            case let .token(token): token.id.uuidString
            case .new: "new"
            }
        }
    }

    let subject: Subject
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var scopes: Set<CommandScope>
    private let initialScopes: Set<CommandScope>
    @State private var isConfirmingRevocation = false
    @State private var problem: String?
    @State private var created: AccessPolicy.Token?

    init(subject: Subject) {
        self.subject = subject
        switch subject {
        case .withoutToken, .new:
            _name = State(initialValue: "")
            initialScopes = AccessControl.shared.policy.scopesWithoutToken
        case let .token(token):
            _name = State(initialValue: token.name)
            initialScopes = token.scopes
        }
        _scopes = State(initialValue: initialScopes)
    }

    var body: some View {
        if let created {
            NewToken(token: created) { dismiss() }
        } else {
            editor
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasName: Bool {
        if case .withoutToken = subject { false } else { true }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if hasName {
                        TextField(tr("Name"), text: $name, prompt: Text(tr("The program that uses it")))
                    }
                    if case let .token(token) = subject {
                        TokenRow(text: token.text)
                    }
                    Toggle(tr("Allow everything"), isOn: allowsEverything)
                } header: {
                    Text(title).font(.headline)
                }
                ForEach(CommandScope.groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.scopes, id: \.self) { scope in
                            Toggle(isOn: isAllowed(scope)) {
                                Text(scope.title)
                                Text(verbatim: "foo \(scope.usage)").monospaced()
                                if let warning = scope.warning { Text(warning) }
                            }
                        }
                    }
                }
                if !plugins.isEmpty {
                    Section(tr("Plugins")) {
                        ForEach(plugins, id: \.self) { scope in
                            Toggle(isOn: isAllowed(scope)) {
                                Text(scope.title)
                                Text(verbatim: "foo \(scope.usage)").monospaced()
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if case .token = subject {
                    Button(tr("Revoke…"), role: .destructive) { isConfirmingRevocation = true }
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
                }
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? tr("Create") : tr("Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(hasName && trimmedName.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 500, height: 500)
        .confirmationDialog(tr("Revoke “\(trimmedName)”?"), isPresented: $isConfirmingRevocation) {
            Button(tr("Revoke"), role: .destructive, action: revoke)
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Programs that use this token can no longer call Foo."))
        }
    }

    private var isNew: Bool {
        if case .new = subject { true } else { false }
    }

    private var title: String {
        switch subject {
        case .withoutToken: tr("Without a token")
        case .token: tr("Edit Token")
        case .new: tr("New Token")
        }
    }

    /// Only what exists now. Commands of later versions and new plugins have to
    /// be allowed again.
    private var allowsEverything: Binding<Bool> {
        let all = CommandScope.current
        return Binding { scopes.isSuperset(of: all) } set: { scopes = $0 ? scopes.union(all) : [] }
    }

    /// Also the ones that are turned off but still allowed, so that nothing is hidden.
    private var plugins: [CommandScope] {
        CommandScope.current.union(initialScopes).filter { $0.pluginID != nil }.sorted()
    }

    private func isAllowed(_ scope: CommandScope) -> Binding<Bool> {
        Binding { scopes.contains(scope) } set: { isAllowed in
            if isAllowed { scopes.insert(scope) } else { scopes.remove(scope) }
        }
    }

    private func save() {
        attempt { access in
            switch subject {
            case .withoutToken: try access.setScopesWithoutToken(scopes)
            case let .token(token): try access.updateToken(token.id, name: trimmedName, scopes: scopes)
            case .new:
                created = try access.addToken(name: trimmedName, scopes: scopes)
                return
            }
            dismiss()
        }
    }

    private func revoke() {
        guard case let .token(token) = subject else { return }
        attempt { access in
            try access.revokeToken(token.id)
            dismiss()
        }
    }

    private func attempt(_ body: (AccessControl) throws -> Void) {
        do {
            try body(.shared)
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The token of a program, hidden until it is needed.
private struct TokenRow: View {
    let text: String
    @State private var isShown = false

    var body: some View {
        LabeledContent {
            let title = isShown ? tr("Hide Token") : tr("Show Token")
            Button(title, systemImage: isShown ? "eye.slash" : "eye") { isShown.toggle() }
                .labelStyle(.iconOnly)
                .help(title)
            CopyButton(text: text).labelStyle(.iconOnly)
        } label: {
            Text(tr("Token"))
            Text(verbatim: isShown ? text : "foo_…\(text.suffix(4))")
                .monospaced()
                .textSelection(.enabled)
        }
    }
}

private struct NewToken: View {
    let token: AccessPolicy.Token
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Token for “\(token.name)”")).font(.headline)
            Text(tr("Set it as FOO_TOKEN in the environment of the program that calls Foo."))
            Text(verbatim: token.text)
                .monospaced()
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
            Text(tr("To see it again later, edit the token."))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                CopyButton(text: token.text).labelStyle(.titleOnly)
                Button(tr("Done"), action: close).keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 500)
    }
}

private struct CopyButton: View {
    let text: String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? tr("Copied") : tr("Copy"), systemImage: isCopied ? "checkmark" : "doc.on.doc") {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            // Clipboard managers do not keep items with this type.
            item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
            isCopied = true
        }
        .help(isCopied ? tr("Copied") : tr("Copy"))
    }
}

// MARK: - Scopes in words

extension CommandScope {
    /// Everything that somebody could be allowed to do now.
    static var current: Set<CommandScope> {
        Set(builtIn + AppDelegate.shared.plugins.available.map { .plugin($0.id) })
    }
}

private extension CommandScope {
    static var groups: [(title: String, scopes: [CommandScope])] {
        [
            (tr("Screen Contents"), builtIn.filter { $0.group == .screen }),
            (tr("Showing Something"), builtIn.filter { $0.group == .interface }),
            (tr("Data and Control"), builtIn.filter { $0.group == .data }),
        ]
    }

    enum Group { case screen, interface, data, plugin }

    var group: Group {
        switch self {
        case .capture, .record, .ocr, .color, .list: .screen
        case .ui, .pin, .panel, .settings: .interface
        case .search, .open, .history, .export, .readConfig, .writeConfig, .ai, .plugins: .data
        case .plugin: .plugin
        }
    }

    var title: String {
        switch self {
        case .capture: tr("Take screenshots")
        case .record: tr("Record the screen and sound")
        case .ocr: tr("Recognize text")
        case .color: tr("Pick a color")
        case .list: tr("List windows, displays and microphones")
        case .ui: tr("Ask you questions")
        case .pin: tr("Pin images to the screen")
        case .panel: tr("Open the panel")
        case .settings: tr("Open the settings window")
        case .search: tr("Search apps and commands")
        case .open: tr("Open apps and run commands")
        case .history: tr("See recent screenshots and recordings")
        case .export: tr("Convert videos")
        case .readConfig: tr("Read settings")
        case .writeConfig: tr("Change settings")
        case .ai: tr("Use AI models")
        case .plugins: tr("Install and restart plugins")
        case let .plugin(id): AppDelegate.shared.plugins.available.first { $0.id == id }?.name ?? id
        }
    }

    /// What follows `foo` on the command line.
    var usage: String {
        switch self {
        case .open: "search --open"
        case .readConfig: "config get"
        case .writeConfig: "config set"
        case .plugins: "plugin install"
        case let .plugin(id): "plugin call|open \(id)"
        default: rawValue
        }
    }

    var warning: String? {
        switch self {
        case .capture, .record: tr("Also without asking you first.")
        case .open: tr("Any command of Foo, also screenshots and recordings.")
        case .ai: tr("With your accounts, which may cost money.")
        case .plugins: tr("New plugins run only after you turn them on.")
        default: nil
        }
    }
}
