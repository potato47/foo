import AppKit
import Bun
import FooCore
import FooProtocol
import FooUI
import SwiftUI
import UniformTypeIdentifiers

/// What the user does in the settings, for both of its pages. Stays when the
/// user goes to another page.
@Observable
final class PluginActions {
    enum Sheet: Identifiable {
        case question(PluginQuestion)
        case details(MarketCatalog.Plugin, MarketSource)
        case sources

        var id: String {
            switch self {
            case let .question(question): question.id.uuidString
            case let .details(plugin, source): "\(source.id) \(plugin.id)"
            case .sources: "sources"
            }
        }
    }

    /// Something that ends a program. Kept until the next one, because the
    /// question shows its name while it fades out.
    struct Ending {
        let plugin: InstalledPlugin
        let isUninstall: Bool

        var name: String {
            plugin.manifest?.name ?? plugin.id
        }
    }

    enum Page {
        case installed, market
    }

    let market: PluginMarket
    var page = Page.installed
    /// Of the market.
    var source: MarketSource.ID?
    var search = ""
    var sheet: Sheet?
    private(set) var ending: Ending?
    var isEnding = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(market: PluginMarket) {
        self.market = market
    }

    func ask(_ question: () throws -> PluginQuestion) {
        do { sheet = try .question(question()) } catch { Toast.showError(error.localizedDescription) }
    }

    func end(_ plugin: InstalledPlugin, isUninstall: Bool) {
        ending = Ending(plugin: plugin, isUninstall: isUninstall)
        isEnding = true
    }

    /// Goes on when the window closes.
    func run(_ body: @escaping () async throws -> Void) {
        task = Task {
            do { try await body() } catch {
                if !FooError.isCancellation(error) { Toast.showError(error.localizedDescription) }
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    func install(_ id: String, _ version: PluginVersion? = nil, from source: MarketSource) {
        run { [market] in try await market.installer.perform(market.planner.install(id, version, from: source.id)) }
    }

    /// Folders and zip files.
    func add(_ files: [URL]) {
        run { [market] in
            for file in files {
                if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    _ = try market.store.install(file)
                } else {
                    _ = try await market.installer.install(archive: file)
                }
            }
        }
    }
}

struct PluginsSettings: View {
    @Bindable var actions: PluginActions
    let settings: SettingsStore
    @State private var isTargeted = false

    var body: some View {
        SettingsPage(title: tr("Plugins")) {
            HStack(spacing: 10) {
                SettingsSegmentedControl(
                    selection: $actions.page,
                    options: [
                        .init(tr("Installed"), value: .installed),
                        .init(tr("Market"), value: .market),
                    ],
                    isPill: true,
                )
                SettingsSearchField(tr("Search plugins…"), text: $actions.search)
                    .frame(width: 185)
            }
        } topAccessory: {
            if actions.market.installer.isBusy { WorkBar(actions: actions) }
        } content: {
            switch actions.page {
            case .installed: InstalledPlugins(actions: actions, settings: settings)
            case .market: MarketView(actions: actions)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard actions.page == .installed else { return false }
            let local = files.filter(\.isFileURL)
            guard !local.isEmpty else { return false }
            actions.add(local)
            return true
        } isTargeted: { isTargeted = actions.page == .installed && $0 }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $actions.sheet) { sheet in
            switch sheet {
            case let .question(question):
                PluginQuestionView(question: question, bun: actions.market.store.bun) {
                    actions.run { [market = actions.market] in try await market.perform(question) }
                }
            case let .details(plugin, source): MarketDetails(plugin: plugin, source: source, actions: actions)
            case .sources: MarketSourcesEditor(sources: actions.market.sources)
            }
        }
        .confirmationDialog(endingTitle, isPresented: $actions.isEnding, presenting: actions.ending) { ending in
            if ending.isUninstall {
                Button(tr("Uninstall"), role: .destructive) { uninstall(ending.plugin, deletingData: false) }
                if actions.market.store.hasData(ending.plugin) {
                    Button(tr("Uninstall and Delete Data"), role: .destructive) {
                        uninstall(ending.plugin, deletingData: true)
                    }
                }
            } else {
                Button(tr("Turn Off")) { actions.market.store.turnOff(ending.plugin) }
            }
            Button(tr("Cancel"), role: .cancel) {}
        } message: { ending in
            Text(verbatim: consequences(of: ending))
        }
    }

    private var endingTitle: String {
        let name = actions.ending?.name ?? ""
        return actions.ending?.isUninstall == true ? tr("Uninstall “\(name)”?") : tr("Turn off “\(name)”?")
    }

    private func uninstall(_ plugin: InstalledPlugin, deletingData: Bool) {
        actions.run { [market = actions.market] in
            try await market.installer.uninstall(plugin, deletingData: deletingData)
        }
    }

    private func consequences(of ending: PluginActions.Ending) -> String {
        let market = actions.market
        var lines: [String] = []
        let others = market.planner.dependents(of: ending.plugin.manifest?.id ?? ending.plugin.id)
        if !others.isEmpty {
            let names = others.formatted(.list(type: .and).locale(Localization.shared.locale))
            lines.append(tr("These need it and stop as well: \(names)"))
        }
        if ending.isUninstall {
            switch market.store.owner(of: ending.plugin) {
            case .foo: break
            case .link: lines.append(tr("Its folder stays where it is."))
            case .user: lines.append(tr("Its folder moves to the Trash."))
            }
            if market.store.hasData(ending.plugin) {
                lines.append(tr("What it has saved stays, unless you delete it as well. It then moves to the Trash."))
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// What Foo does at the moment.
private struct WorkBar: View {
    let actions: PluginActions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        HStack(spacing: 10) {
            if let work = actions.market.installer.work {
                ProgressView(value: min(max(work.progress, 0), 1)) {
                    Text(tr("Getting “\(work.id)”…")).font(.callout)
                }
                Button(tr("Cancel"), action: actions.cancel)
            } else {
                ProgressView().controlSize(.small)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.card, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        }
    }
}

private struct InstalledPlugins: View {
    let actions: PluginActions
    let settings: SettingsStore

    private var store: PluginStore {
        actions.market.store
    }

    private var filtered: [InstalledPlugin] {
        let query = actions.search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.installed }
        return store.installed.filter { plugin in
            let id = plugin.manifest?.id ?? plugin.id
            let origin = store.origin(of: id).map { actions.market.place(of: $0) } ?? ""
            return [plugin.manifest?.name, plugin.manifest?.description, id, origin]
                .contains { $0?.localizedCaseInsensitiveContains(query) == true }
        }
    }

    var body: some View {
        let updates = actions.market.updates
        let shown = filtered
        Group {
            if updates.count > 1 {
                SettingsSection {
                    SettingsRow(tr("There are updates for \(updates.count) plugins.")) {
                        Button(tr("Update All…")) {
                            actions.ask { try actions.market.updatingAll() }
                        }
                        .disabled(actions.market.installer.isBusy)
                    }
                }
            }
            SettingsSection(
                footer: tr("A plugin is a folder with a plugin.json. Its program does not get the permissions of Foo."),
            ) {
                ForEach(shown) { plugin in
                    PluginRow(
                        plugin: plugin, actions: actions,
                        update: updates[plugin.manifest?.id ?? plugin.id]?.version,
                    )
                }
                if shown.isEmpty {
                    Text(store.installed.isEmpty ? tr("There are no plugins yet.") : tr("No plugin was found."))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                }
            }
            // Plugins wait for it. A problem is shown with each of them.
            if case .downloading = store.bun.state, store.enabled.contains(where: \.manifest.usesBun) {
                SettingsSection { BunStatus(bun: store.bun) }
            }
            SettingsSection {
                SettingsRow(
                    tr("Add a folder or a zip file"),
                    subtitle: tr(
                        "You can also drag it here. A folder stays in its place, so that you can go on working on it.",
                    ),
                ) {
                    Button(tr("Choose…"), action: chooseFiles).disabled(actions.market.installer.isBusy)
                }
                SettingsRow(tr("Folder")) {
                    HStack(spacing: 8) {
                        Button(tr("Show in Finder")) { NSWorkspace.shared.open(store.folder) }
                        Button(tr("Reload"), action: store.reload)
                    }
                }
                Toggle(isOn: settings.binding(.checksPluginUpdates)) {
                    HStack {
                        Text(tr("Check for updates every day")).font(.system(size: 13.5))
                        Spacer()
                        Button(tr("Check Now")) { actions.run { [market = actions.market] in await market.check() } }
                            .controlSize(.regular)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 4)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .onAppear(perform: store.reload)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.allowsMultipleSelection) = (true, true)
        panel.allowedContentTypes = [.zip, .folder]
        panel.message = tr("Choose the folder of a plugin, or a zip file with it.")
        if panel.runModal() == .OK { actions.add(panel.urls) }
    }
}

extension PluginStore {
    /// What a plugin waits for before it can start.
    func download(for manifest: PluginManifest) -> String? {
        guard manifest.usesBun, case .downloading = bun.state else { return nil }
        return tr("Foo is downloading Bun.")
    }

    fileprivate func turnOff(_ plugin: InstalledPlugin) {
        do { try setEnabled(false, plugin) } catch { Toast.showError(error.localizedDescription) }
    }
}

private struct PluginRow: View {
    let plugin: InstalledPlugin
    let actions: PluginActions
    let update: PluginVersion?

    private var store: PluginStore {
        actions.market.store
    }

    private var id: String {
        plugin.manifest?.id ?? plugin.id
    }

    private var active: ActivePlugin? {
        plugin.manifest.flatMap { store.active[$0.id] }
    }

    var body: some View {
        if plugin.manifest == nil {
            row
        } else {
            // The label contains the whole row. Assistive apps cannot press a switch
            // that is placed next to it.
            Toggle(isOn: isEnabled) { row }
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            PluginSymbol(manifest: plugin.manifest)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: plugin.manifest?.name ?? plugin.id)
                        .font(.system(size: 13.5, weight: .medium))
                    if let version = plugin.manifest?.version {
                        Text(verbatim: version.description).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    if let origin = store.origin(of: id) {
                        Text(verbatim: actions.market.place(of: origin))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                status.font(.system(size: 12))
                if let permissions = plugin.manifest?.permissions, !permissions.isEmpty {
                    let titles = permissions.sorted().map(\.permissionTitle)
                        .formatted(.list(type: .and, width: .narrow).locale(Localization.shared.locale))
                    Text(tr("Permissions: \(titles)")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let update {
                Button(tr("Update to \(update.description)…")) {
                    actions.ask { try actions.market.updating([id]) }
                }
                .disabled(actions.market.installer.isBusy)
                .fixedSize()
            }
            Menu(tr("More"), systemImage: "ellipsis", content: { menu })
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isEnabled: Binding<Bool> {
        Binding { store.on.contains(id) } set: { isOn in
            if isOn {
                actions.ask { actions.market.turningOn(id) }
            } else if actions.market.planner.dependents(of: id).isEmpty {
                store.turnOff(plugin)
            } else {
                actions.end(plugin, isUninstall: false)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let problem = plugin.problem {
            Text(verbatim: problem).foregroundStyle(plugin.needsNewerFoo ? .orange : .red)
        } else if let obstacle = store.obstacles[id] {
            Text(verbatim: obstacle.explanation).foregroundStyle(.orange)
            if case .madeForFoo = obstacle, update == nil, store.origin(of: id)?.source != nil {
                Text(tr("Its source has no version for this Foo yet.")).foregroundStyle(.secondary)
            }
        } else {
            switch active?.service.state {
            case .running: Text(tr("Running")).foregroundStyle(.green)
            case .starting: Text(verbatim: active?.service.crash ?? plugin.manifest
                    .flatMap(store.download) ?? tr("Starting…")).foregroundStyle(.secondary)
            case let .failed(problem): Text(verbatim: problem).foregroundStyle(.red)
            case .stopped, nil:
                if store.changed.contains(id) {
                    Text(verbatim: PluginStore.changeNote).foregroundStyle(.orange)
                } else {
                    Text(tr("Off")).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if let active {
            Button(tr("Restart"), systemImage: "arrow.clockwise") { Task { await active.service.restart() } }
            Button(tr("Show Log"), systemImage: "doc.text", action: active.storage.showLog)
            Divider()
        }
        Button(tr("Show in Finder"), systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([plugin.folder])
        }
        Divider()
        if store.origin(of: id)?.source != nil {
            Button(tr("Install Again") + "…", systemImage: "arrow.down.circle") {
                actions.ask { try actions.market.reinstalling(id) }
            }
            .disabled(actions.market.installer.isBusy)
        }
        Button(tr("Uninstall") + "…", systemImage: "trash") { actions.end(plugin, isUninstall: true) }
            .disabled(actions.market.installer.isBusy)
    }
}
