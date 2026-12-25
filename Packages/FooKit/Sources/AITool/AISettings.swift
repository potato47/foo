import AppKit
import FooCore
import FooProtocol
import SwiftUI

struct AISettings: View {
    let settings: SettingsStore
    let runtime: BunRuntime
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
        Form {
            Section {
                Toggle(isOn: settings.binding(.usesAI)) {
                    Text(tr("Let scripts and plugins use AI models"))
                    Text(tr("Only those that you allow, with “foo ai” and the accounts below."))
                }
                if settings[.usesAI] { runtimeStatus }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    let size = runtime.release.size
                        .formatted(.byteCount(style: .file).locale(Localization.shared.locale))
                    if !settings[.usesAI], runtime.state != .ready {
                        Text(tr("Turning this on downloads Bun \(runtime.release.version) (\(size)) from GitHub."))
                    }
                    if let problem = accounts.problem ?? problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                .foregroundStyle(.secondary)
            }
            if settings[.usesAI], runtime.state == .ready {
                modelSection
                accountSection
                serverSection
                AIUsageSection(usage: usage)
                Section {
                    LabeledContent {
                        Button(tr("Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([runtime.program])
                        }
                    } label: {
                        Text(verbatim: "Bun \(runtime.release.version)")
                        let path = runtime.program.path(percentEncoded: false)
                        Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                    }
                    LabeledContent(tr("Log")) {
                        Button(tr("Show Log")) { NSWorkspace.shared.open(service.log) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: runtime.state == .ready && settings[.usesAI]) { await reload() }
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

    @ViewBuilder private var runtimeStatus: some View {
        switch runtime.state {
        case .ready: EmptyView()
        case .missing: retryRow(tr("Bun has not been downloaded."))
        case let .failed(problem): retryRow(problem)
        case let .downloading(fraction):
            ProgressView(value: fraction) { Text(tr("Downloading Bun \(runtime.release.version)…")) }
        }
    }

    private func retryRow(_ message: String) -> some View {
        LabeledContent {
            Button(tr("Download")) { Task { try? await runtime.install() } }
        } label: {
            Text(verbatim: message).foregroundStyle(.red)
        }
    }

    private var modelSection: some View {
        let current = settings[.aiModel]
        let model = models.first { $0.id == current }
        return Section {
            LabeledContent {
                if !current.isEmpty { Button(tr("Clear")) { settings[.aiModel] = "" } }
                Button(tr("Choose…")) { sheet = .models }.disabled(models.isEmpty)
            } label: {
                Text(verbatim: model?.name ?? (current.isEmpty ? tr("None") : current))
                if let model { Text(verbatim: model.id) }
            }
            if let model { AIModelDetails(model: model) }
        } header: {
            Text(tr("Default Model"))
        } footer: {
            Text(tr("For requests that do not name a model.")).foregroundStyle(.secondary)
        }
    }

    private var availableProviders: [AIProvider] {
        let used = Set(accounts.providers + accounts.endpoints.map(\.id))
        return providers.filter { !used.contains($0.id) }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var accountSection: some View {
        Section {
            ForEach(accounts.providers, id: \.self) { id in
                let name = providers.first { $0.id == id }?.name ?? id
                LabeledContent {
                    removeButton(name) { try accounts.setCredential(nil, for: id) }
                } label: {
                    Text(verbatim: name)
                    Text(tr("\(models.count { $0.id.hasPrefix("\(id)/") }) models"))
                }
            }
            Button(tr("Add Account…")) { sheet = .account }.disabled(providers.isEmpty)
        } header: {
            Text(tr("Accounts"))
        } footer: {
            Text(tr("Requests may cost money. Keys stay in the keychain, where only Foo can read them."))
                .foregroundStyle(.secondary)
        }
    }

    private var serverSection: some View {
        Section {
            ForEach(accounts.endpoints) { server in
                LabeledContent {
                    Button(tr("Edit…")) { sheet = .server(server) }
                    removeButton(server.name) { try accounts.removeEndpoint(server.id) }
                } label: {
                    Text(verbatim: server.name)
                    Text(verbatim: server.baseURL)
                    Text(verbatim: server.models.map(\.id).formatted(
                        .list(type: .and, width: .narrow).locale(Localization.shared.locale),
                    ))
                }
            }
            Button(tr("Add Server…")) { sheet = .server(nil) }
        } header: {
            Text(tr("Your Own Servers"))
        } footer: {
            Text(tr("Servers with an API like that of OpenAI, such as Ollama, LM Studio and vLLM."))
                .foregroundStyle(.secondary)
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
        guard settings[.usesAI], runtime.state == .ready else { return }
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
    @State private var models: String
    @State private var readsImages: Bool
    @State private var reasons: Bool
    @State private var contextWindow: String
    @State private var maxTokens: String
    @State private var problem: String?

    init(server: AIEndpoint?, service: AIService, reserved: Set<String>, didSave: @escaping () async -> Void) {
        self.server = server
        self.service = service
        self.reserved = reserved
        self.didSave = didSave
        _name = State(initialValue: server?.name ?? "")
        _address = State(initialValue: server?.baseURL ?? "")
        _key = State(initialValue: server?.key ?? "")
        _models = State(initialValue: server?.models.map(\.id).joined(separator: ", ") ?? "")
        _readsImages = State(initialValue: server?.models.contains(where: \.readsImages) ?? false)
        _reasons = State(initialValue: server?.models.contains { $0.reasons == true } ?? false)
        _contextWindow = State(initialValue: server?.models.first?.contextWindow.map(String.init) ?? "")
        _maxTokens = State(initialValue: server?.models.first?.maxTokens.map(String.init) ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(tr("Name"), text: $name, prompt: Text(verbatim: "Ollama"))
                    TextField(tr("Address"), text: $address, prompt: Text(verbatim: "http://localhost:11434/v1"))
                    SecureField(tr("Key"), text: $key, prompt: Text(tr("Optional")))
                    TextField(tr("Models"), text: $models, prompt: Text(verbatim: "qwen3, llama3.3"))
                } header: {
                    Text(server == nil ? tr("New Server") : tr("Edit Server")).font(.headline)
                } footer: {
                    Text(tr("Separate several models with commas. The address usually ends with /v1."))
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle(tr("The models can read images"), isOn: $readsImages)
                    Toggle(tr("The models can think"), isOn: $reasons)
                    TextField(tr("Context window"), text: $contextWindow, prompt: Text(tr("Optional")))
                    TextField(tr("Longest answer"), text: $maxTokens, prompt: Text(tr("Optional")))
                } footer: {
                    Text(tr("In tokens. Scripts and plugins use it to keep a conversation short enough."))
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            EditorFooter(
                problem: problem, title: server == nil ? tr("Add") : tr("Save"),
                isComplete: !trimmed(name).isEmpty && !trimmed(address).isEmpty && !modelNames.isEmpty
                    && [contextWindow, maxTokens].allSatisfy { trimmed($0).isEmpty || tokens($0) != nil },
                save: save,
            )
        }
        .frame(width: 460, height: 500)
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tokens(_ text: String) -> Int? {
        // People also write 128,000.
        Int(text.filter { !$0.isWhitespace && $0 != "," && $0 != "，" }).flatMap { $0 > 0 ? $0 : nil }
    }

    private var modelNames: [String] {
        var known: Set<String> = []
        return models.split { $0 == "," || $0 == "，" || $0.isNewline }.map { trimmed(String($0)) }
            .filter { !$0.isEmpty && known.insert($0).inserted }
    }

    private func save() {
        guard let url = URL(string: trimmed(address)), ["http", "https"].contains(url.scheme), url.host() != nil else {
            problem = tr("The address has to start with http:// or https://.")
            return
        }
        let endpoint = AIEndpoint(
            id: server?.id ?? service.accounts.makeID(for: name, avoiding: reserved),
            name: trimmed(name), baseURL: url.absoluteString, key: trimmed(key).isEmpty ? nil : trimmed(key),
            models: modelNames.map {
                .init(
                    id: $0, readsImages: readsImages, reasons: reasons,
                    contextWindow: tokens(contextWindow), maxTokens: tokens(maxTokens),
                )
            },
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
