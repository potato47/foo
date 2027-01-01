import AppKit
import Bun
import FooCore
import FooProtocol
import FooUI
import SwiftUI

struct AISettings: View {
    let settings: SettingsStore
    let bun: BunRuntime
    let service: AIService
    let usage: AIUsage
    @State private var providers: [AIProvider] = []
    @State private var models: [AIModel] = []
    @State private var problem: String?
    @State private var sheet: Sheet?
    @State private var removal: Removal?
    @State private var isConfirming = false

    private enum Sheet: Identifiable {
        case account
        case models
        case server(AIEndpoint?)

        var id: String {
            switch self {
            case .account: "account"
            case .models: "models"
            case let .server(server): "server \(server?.id ?? "")"
            }
        }
    }

    /// Kept until the next one, because the question shows its name while it fades out.
    private struct Removal {
        let name: String
        let run: () throws -> Void
    }

    private var accounts: AIAccounts {
        service.accounts
    }

    var body: some View {
        SettingsPage(title: tr("AI")) {
            SettingsSection {
                SettingsToggleRow(
                    tr("Let scripts and plugins use AI models"),
                    subtitle: tr("Only those that you allow, with “foo ai” and the accounts below."),
                    isOn: settings.binding(.usesAI),
                )
                if settings[.usesAI], bun.state != .ready { BunStatus(bun: bun) }
            } footer: {
                if (!settings[.usesAI] && bun.state != .ready) || (accounts.problem ?? problem) != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if !settings[.usesAI], bun.state != .ready {
                            Text(tr("Turning this on downloads Bun \(bun.release.version) (\(bun.size)) from GitHub."))
                        }
                        if let problem = accounts.problem ?? problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                    }
                }
            }
            if settings[.usesAI], bun.state == .ready {
                modelSection
                accountSection
                serverSection
                AIUsageSection(usage: usage)
                SettingsSection {
                    SettingsRow(tr("Log")) {
                        Button(tr("Show Log")) { NSWorkspace.shared.open(service.log) }
                    }
                }
            }
        }
        .task(id: bun.state == .ready && settings[.usesAI]) { await reload() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .account: AccountEditor(providers: availableProviders, service: service) { await reload() }
            case .models:
                AIModelBrowser(models: models, current: settings[.aiModel]) { settings[.aiModel] = $0.id }
            case let .server(server):
                ServerEditor(server: server, service: service, reserved: Set(providers.map(\.id))) { await reload() }
            }
        }
        .confirmationDialog(tr("Remove “\(removal?.name ?? "")”?"), isPresented: $isConfirming) {
            Button(tr("Remove"), role: .destructive) { remove() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Its key is deleted from the keychain."))
        }
    }

    // MARK: Sections

    private var modelSection: some View {
        let current = settings[.aiModel]
        let model = models.first { $0.id == current }
        return SettingsSection(
            tr("Default Model"),
            footer: tr("For requests that do not name a model."),
        ) {
            SettingsRow(
                model?.name ?? (current.isEmpty ? tr("None") : current),
                subtitle: model?.id,
            ) {
                HStack(spacing: 8) {
                    if !current.isEmpty { Button(tr("Clear")) { settings[.aiModel] = "" } }
                    Button(tr("Choose…")) { sheet = .models }.disabled(models.isEmpty)
                }
            }
            if let model { AIModelDetails(model: model) }
        }
    }

    private var availableProviders: [AIProvider] {
        let used = Set(accounts.providers + accounts.endpoints.map(\.id))
        return providers.filter { !used.contains($0.id) }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var accountSection: some View {
        SettingsSection(
            tr("Accounts"),
            footer: tr("Requests may cost money. Keys stay in the keychain, where only Foo can read them."),
        ) {
            ForEach(accounts.providers, id: \.self) { id in
                let name = providers.first { $0.id == id }?.name ?? id
                SettingsRow(
                    name,
                    subtitle: tr("\(models.count { $0.id.hasPrefix("\(id)/") }) models"),
                ) {
                    removeButton(name) { try accounts.setCredential(nil, for: id) }
                }
            }
            Button(tr("Add Account…")) { sheet = .account }.disabled(providers.isEmpty)
        }
    }

    private var serverSection: some View {
        SettingsSection(
            tr("Your Own Servers"),
            footer: tr("Servers with an API like that of OpenAI, such as Ollama, LM Studio and vLLM."),
        ) {
            ForEach(accounts.endpoints) { server in
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: server.name).font(.system(size: 13.5))
                        Text(verbatim: server.baseURL).font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(verbatim: server.models.map(\.id).formatted(
                            .list(type: .and, width: .narrow).locale(Localization.shared.locale),
                        ))
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                    }
                } control: {
                    HStack(spacing: 8) {
                        Button(tr("Edit…")) { sheet = .server(server) }
                        removeButton(server.name) { try accounts.removeEndpoint(server.id) }
                    }
                }
            }
            Button(tr("Add Server…")) { sheet = .server(nil) }
        }
    }

    // MARK: Actions

    private func removeButton(_ name: String, _ run: @escaping () throws -> Void) -> some View {
        Button(tr("Remove"), systemImage: "trash") {
            removal = Removal(name: name, run: run)
            isConfirming = true
        }
        .labelStyle(.iconOnly)
        .help(tr("Remove"))
    }

    private func remove() {
        do {
            try removal?.run()
        } catch {
            problem = error.localizedDescription
            return
        }
        Task {
            try? await service.endpointsDidChange()
            await reload()
        }
    }

    private func reload() async {
        guard settings[.usesAI], bun.state == .ready else { return }
        do {
            if providers.isEmpty { providers = try await service.providers() }
            models = try await service.models()
            problem = nil
        } catch {
            if !FooError.isCancellation(error) { problem = error.localizedDescription }
        }
    }
}

// MARK: - Editors

/// The buttons and the error of a sheet.
private struct EditorFooter: View {
    let problem: String?
    let title: String
    let isComplete: Bool
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Divider()
        HStack {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(3)
            }
            Spacer()
            Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(title, action: save).keyboardShortcut(.defaultAction).disabled(!isComplete)
        }
        .padding(16)
    }
}

private struct AccountEditor: View {
    let providers: [AIProvider]
    let service: AIService
    let didSave: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""
    @State private var values: [String] = []
    @State private var problem: String?
    @State private var isSaving = false

    private var provider: AIProvider? {
        providers.first { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker(tr("Provider"), selection: $selection) {
                        if provider == nil { Text(tr("Choose…")).tag("") }
                        ForEach(providers) { Text(verbatim: $0.name).tag($0.id) }
                    }
                    if let fields = provider?.fields, fields.count == values.count {
                        ForEach(fields.indices, id: \.self) { index in
                            if fields[index].isSecret {
                                SecureField(fields[index].label, text: $values[index])
                            } else {
                                TextField(fields[index].label, text: $values[index])
                            }
                        }
                    }
                } header: {
                    Text(tr("New Account")).font(.headline)
                } footer: {
                    Text(tr("You get a key on the website of the provider.")).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            EditorFooter(problem: problem, title: tr("Add"), isComplete: isComplete, save: save)
        }
        .frame(width: 460, height: 320)
        .onChange(of: selection) { values = provider?.fields.map { _ in "" } ?? [] }
    }

    private var trimmedValues: [String] {
        values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private var isComplete: Bool {
        provider != nil && !isSaving && trimmedValues.allSatisfy { !$0.isEmpty }
    }

    private func save() {
        guard let provider else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await service.signIn(to: provider.id, with: trimmedValues)
                await didSave()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct ServerEditor: View {
    let server: AIEndpoint?
    let service: AIService
    /// Identifiers that a new server must not get.
    let reserved: Set<String>
    let didSave: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var key: String
    @State private var models: [AIModelDraft]
    @State private var problem: String?

    init(server: AIEndpoint?, service: AIService, reserved: Set<String>, didSave: @escaping () async -> Void) {
        self.server = server
        self.service = service
        self.reserved = reserved
        self.didSave = didSave
        _name = State(initialValue: server?.name ?? "")
        _address = State(initialValue: server?.baseURL ?? "")
        _key = State(initialValue: server?.key ?? "")
        _models = State(initialValue: server?.models.map(AIModelDraft.init) ?? [AIModelDraft()])
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(tr("Name"), text: $name, prompt: Text(verbatim: "Ollama"))
                    TextField(tr("Address"), text: $address, prompt: Text(verbatim: "http://localhost:11434/v1"))
                    SecureField(tr("Key"), text: $key, prompt: Text(tr("Optional")))
                } header: {
                    Text(server == nil ? tr("New Server") : tr("Edit Server")).font(.headline)
                } footer: {
                    Text(tr("The address usually ends with /v1."))
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach($models) { $model in
                        AIModelDraftEditor(
                            draft: $model,
                            // Several at once would hide each other.
                            isExpanded: models.count == 1 || model.identifier.isEmpty,
                            remove: models.count == 1 ? nil : { models.removeAll { $0.id == model.id } },
                        )
                    }
                    Button(tr("Add Model")) { models.append(AIModelDraft()) }
                } header: {
                    Text(tr("Models"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("Scripts and plugins see this. The server does not tell what a model can do."))
                        Text(tr("Lengths are in tokens, prices in US dollars for a million tokens."))
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            EditorFooter(
                problem: problem, title: server == nil ? tr("Add") : tr("Save"),
                isComplete: !trimmed(name).isEmpty && !trimmed(address).isEmpty
                    && !models.isEmpty && models.allSatisfy { $0.model != nil },
                save: save,
            )
        }
        .frame(width: 500, height: 600)
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard let url = URL(string: trimmed(address)), ["http", "https"].contains(url.scheme), url.host() != nil else {
            problem = tr("The address has to start with http:// or https://.")
            return
        }
        let models = models.compactMap(\.model)
        guard Set(models.map(\.id)).count == models.count else {
            problem = tr("Two models have the same identifier.")
            return
        }
        let endpoint = AIEndpoint(
            id: server?.id ?? service.accounts.makeID(for: name, avoiding: reserved),
            name: trimmed(name), baseURL: url.absoluteString, key: trimmed(key).isEmpty ? nil : trimmed(key),
            models: models,
        )
        Task {
            do {
                try service.accounts.save(endpoint)
                try await service.endpointsDidChange()
                await didSave()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
