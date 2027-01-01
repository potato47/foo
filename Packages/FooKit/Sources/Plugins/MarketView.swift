import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// What one source offers. Never several at once, so that it is always clear
/// where a plugin comes from.
struct MarketView: View {
    @Bindable var actions: PluginActions

    private var market: PluginMarket {
        actions.market
    }

    private var sources: MarketSources {
        market.sources
    }

    private var source: MarketSource? {
        sources.enabled.first { $0.id == actions.source } ?? sources.enabled.first
    }

    var body: some View {
        Group {
            if let source {
                sourceBar(source)
                offers(source)
            } else {
                SettingsSection { noSource }
            }
        }
        .task(id: source) {
            if let source, source.isFolder || sources.catalog(source.id) == nil {
                await sources.refresh(source).value
            }
        }
    }

    private func sourceBar(_ source: MarketSource) -> some View {
        let isLoading = sources.contents[source.id]?.isLoading == true
        return HStack(spacing: 10) {
            Picker(tr("Source"), selection: Binding { source.id } set: { actions.source = $0 }) {
                ForEach(sources.enabled) { Text(verbatim: sources.name(of: $0)).tag($0.id) }
            }
            .labelsHidden()
            .fixedSize()
            Text(verbatim: source.place)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button(tr("Reload"), systemImage: "arrow.clockwise") { sources.refresh(source) }
                .labelStyle(.iconOnly)
                .disabled(isLoading)
                .help(tr("Reload"))
            Button(tr("Manage") + "…") { actions.sheet = .sources }
        }
    }

    private var noSource: some View {
        ContentUnavailableView {
            Label(
                sources.all.isEmpty ? tr("There are no sources yet") : tr("All sources are turned off"),
                systemImage: "shippingbox",
            )
        } description: {
            Text(tr("Plugins come from sources that you add: an address, or a folder with your own plugins."))
        } actions: {
            Button(sources.all.isEmpty ? tr("Add a Source") + "…" : tr("Manage") + "…") { actions.sheet = .sources }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    @ViewBuilder private func offers(_ source: MarketSource) -> some View {
        let contents = sources.contents[source.id]
        let all = contents?.catalog?.plugins ?? [], found = all.filter { $0.matches(actions.search) }
        let problems = [contents?.problem].compactMap(\.self) + (contents?.catalog?.problems ?? [])
        SettingsSection {
            ForEach(found) { plugin in
                MarketRow(plugin: plugin, source: source, actions: actions)
            }
            if found.isEmpty {
                if contents?.isLoading == true {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else if contents?.catalog != nil {
                    Text(all.isEmpty ? tr("There are no plugins in this source.") : tr("No plugin was found."))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
            }
        } footer: {
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(problems, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension MarketSource {
    /// Where it is, for the user.
    var place: String {
        isFolder ? (id as NSString).abbreviatingWithTildeInPath : id
    }
}

private struct MarketRow: View {
    let plugin: MarketCatalog.Plugin
    let source: MarketSource
    let actions: PluginActions
    /// When to compare the files again.
    private struct Reading: Equatable {
        let isBusy: Bool
        let date: Date?
    }

    /// The author has forgotten to raise the version.
    @State private var hasUnversionedChanges = false

    private var market: PluginMarket {
        actions.market
    }

    var body: some View {
        HStack(spacing: 12) {
            PluginSymbol(manifest: plugin.manifest)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: plugin.name)
                        .font(.system(size: 13.5, weight: .medium))
                    Text(verbatim: (plugin.best(for: market.store.foo) ?? plugin.releases[0]).version.description)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let description = plugin.manifest?.description {
                    Text(verbatim: description).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                if case let .unavailable(reason) = market.offer(plugin, from: source) {
                    Text(verbatim: reason).font(.system(size: 12)).foregroundStyle(.orange)
                } else if hasUnversionedChanges {
                    Text(tr("The files have changed, but not the version.")).font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            MarketButton(plugin: plugin, source: source, actions: actions, canReinstall: hasUnversionedChanges)
            Button(tr("Details"), systemImage: "info.circle") {
                actions.sheet = .details(plugin, source)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(tr("Details"))
        }
        .task(id: Reading(isBusy: market.installer.isBusy, date: market.sources.contents[source.id]?.date)) {
            hasUnversionedChanges = await market.hasUnversionedChanges(plugin.id)
        }
    }
}

private struct MarketButton: View {
    let plugin: MarketCatalog.Plugin
    let source: MarketSource
    let actions: PluginActions
    let canReinstall: Bool

    var body: some View {
        let market = actions.market
        if market.installer.work?.id == plugin.id {
            ProgressView().controlSize(.small)
        } else {
            Group {
                switch market.offer(plugin, from: source) {
                case .install: Button(tr("Install")) { actions.install(plugin.id, from: source) }
                case .update: Button(tr("Update") + "…") { actions.ask { try market.updating([plugin.id]) } }
                case .installed where canReinstall:
                    Button(tr("Install Again") + "…") { actions.ask { try market.reinstalling(plugin.id) } }
                case .installed where !market.store.on.contains(plugin.id):
                    Button(tr("Turn On") + "…") { actions.ask { market.turningOn(plugin.id) } }
                case .installed: Text(tr("Installed")).foregroundStyle(.secondary)
                case .elsewhere: Text(tr("Installed from another place")).foregroundStyle(.secondary)
                case .unavailable: EmptyView()
                }
            }
            .disabled(market.installer.isBusy)
            .fixedSize()
        }
    }
}

/// Everything that a source says about a plugin, before it is there.
struct MarketDetails: View {
    let plugin: MarketCatalog.Plugin
    let source: MarketSource
    let actions: PluginActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let manifest = plugin.manifest
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        PluginSymbol(manifest: manifest)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: plugin.name).font(.headline)
                            Text(verbatim: plugin.id).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    if let description = manifest?.description { Text(verbatim: description) }
                    if let homepage = plugin.homepage {
                        LabeledContent(tr("Website")) {
                            Link(destination: homepage) { Text(verbatim: homepage.host() ?? homepage.absoluteString) }
                                .help(homepage.absoluteString)
                        }
                    }
                }
                if let manifest {
                    Section {
                        LabeledContent(tr("Program")) {
                            Text(verbatim: manifest.command.joined(separator: " ")).monospaced().textSelection(.enabled)
                        }
                        ForEach(manifest.dependencies.sorted { $0.key < $1.key }, id: \.key) { id, version in
                            LabeledContent(tr("Needs")) { Text(verbatim: "\(id) \(version)") }
                        }
                        LabeledContent(tr("Permissions")) {
                            VStack(alignment: .trailing, spacing: 4) {
                                if manifest.permissions.isEmpty { Text(tr("None")) }
                                ForEach(manifest.permissions.sorted(), id: \.self) { Text($0.permissionEffect) }
                            }
                            .multilineTextAlignment(.trailing)
                        }
                    }
                }
                Section(tr("Versions")) { ForEach(plugin.releases, id: \.version, content: row) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(tr("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 480)
    }

    private func row(_ release: MarketCatalog.Release) -> some View {
        LabeledContent {
            if let origin = actions.market.store.origin(of: plugin.id), origin.version == release.version {
                Text(tr("Installed")).foregroundStyle(.secondary)
            } else if release.obstacle(in: actions.market.store.foo) == nil,
                      !actions.market.store.taken.contains(plugin.id) {
                Button(tr("Install")) {
                    dismiss()
                    actions.install(plugin.id, release.version, from: source)
                }
                .disabled(actions.market.installer.isBusy)
            }
        } label: {
            Text(verbatim: release.version.description)
            Text(verbatim: release.obstacle(in: actions.market.store.foo)?.explanation
                ?? tr("Made for Foo \(release.foo.description)"))
            switch release.package {
            case let .archive(url, _, size):
                Text(
                    verbatim: "\(url.absoluteString) (\(size.formatted(.byteCount(style: .file).locale(Localization.shared.locale))))",
                )
                .textSelection(.enabled)
            case let .folder(folder):
                Text(verbatim: (folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
            }
        }
    }
}

/// Adds and removes sources. Nothing else does, because a source decides which
/// code will run.
struct MarketSourcesEditor: View {
    let sources: MarketSources
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var problem: String?
    @State private var isAdding = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if !sources.all.isEmpty {
                    Section(tr("Sources")) { ForEach(sources.all, content: row) }
                }
                Section {
                    HStack {
                        TextField(
                            tr("Address"), text: $address, prompt: Text(verbatim: "https://example.com/index.json"),
                        )
                        .onSubmit { add(address) }
                        Button(tr("Add")) { add(address) }.disabled(address.isEmpty || isAdding)
                    }
                    LabeledContent(tr("Folder with your own plugins")) {
                        Button(tr("Choose…"), action: chooseFolder).disabled(isAdding)
                    }
                } header: {
                    Text(tr("New Source"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                        Text(tr(
                            "A source decides which programs you install and update. Add only those that you trust.",
                        ))
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if isAdding { ProgressView().controlSize(.small) }
                Spacer()
                // Return adds the address.
                Button(tr("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 440)
    }

    private func row(_ source: MarketSource) -> some View {
        Toggle(isOn: Binding { source.isEnabled } set: { isOn in attempt { try sources.setEnabled(isOn, source) } }) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: sources.name(of: source))
                    Text(verbatim: source.place).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    if let problem = sources.contents[source.id]?.problem {
                        Text(verbatim: problem).font(.callout).foregroundStyle(.red)
                    }
                }
                Spacer()
                Button(tr("Remove"), systemImage: "trash") { attempt { try sources.remove(source) } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(tr("Remove"))
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories) = (false, true)
        panel.message = tr("Choose the folder that contains a folder for each plugin.")
        if panel.runModal() == .OK, let folder = panel.url { add(folder.path(percentEncoded: false)) }
    }

    private func add(_ text: String) {
        guard !isAdding, !text.isEmpty else { return }
        (isAdding, problem) = (true, nil)
        Task {
            defer { isAdding = false }
            do {
                try await sources.add(text)
                address = ""
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func attempt(_ body: () throws -> Void) {
        do {
            try body()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
