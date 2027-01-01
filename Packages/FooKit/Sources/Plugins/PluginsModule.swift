import Bun
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Extensions that the user has added to Foo. A plugin is a program that Foo
/// runs, and that adds commands, windows, icons and interfaces.
///
/// Only the settings window turns a plugin on. A command for this would let any
/// caller run a program through Foo.
public final class PluginsModule: FooModule {
    public let id = "plugins"
    let store: PluginStore
    let host: PluginHost
    let market: PluginMarket
    private let settings: SettingsStore
    let actions: PluginActions
    private let openSettings: () -> Void
    private let runner = PluginCommands()
    /// Runs after `commands` has changed.
    public var commandsDidChange: () -> Void = {}
    private var isUpdating = false

    /// `openSettings` shows the settings of this module.
    public convenience init(api: PluginAPI, bun: BunRuntime, openSettings: @escaping () -> Void) {
        func secret(_ account: String, _ label: String) -> KeychainItem {
            KeychainItem(service: "\(AppIdentity.current.bundleID).plugins", account: account, label: label)
        }
        self.init(
            store: PluginStore(
                approvals: secret("approvals", "Foo Plugins"), origins: secret("origins", "Foo Installed Plugins"),
                api: api, bun: bun,
            ),
            sources: MarketSources(storage: secret("sources", "Foo Plugin Sources")), openSettings: openSettings,
        )
    }

    init(
        store: PluginStore,
        sources: MarketSources,
        settings: SettingsStore = .shared,
        openSettings: @escaping () -> Void = {},
    ) {
        self.store = store
        self.settings = settings
        self.openSettings = openSettings
        market = PluginMarket(store: store, sources: sources)
        actions = PluginActions(market: market)
        host = PluginHost(store: store, openSettings: openSettings)
        store.answer = { [host] in try await host.answer($0, $1, $2, $3) }
        store.didHappen = { [unowned self] plugin, event in
            host.follow(plugin, event)
            updateCommands()
        }
        store.didChange = { [unowned self] in
            host.menuBar.update()
            host.windows.update()
            updateCommands()
        }
        host.windows.didChange = { [unowned self] in updateCommands() }
    }

    /// A program registers many things one after the other.
    private func updateCommands() {
        guard !isUpdating else { return }
        isUpdating = true
        Task {
            isUpdating = false
            commandsDidChange()
        }
    }

    /// What the plugins offer to the user, plugin by plugin, and the way to the plugins themselves.
    public var commands: [FooCommand] {
        offered + [manage]
    }

    fileprivate var offered: [FooCommand] {
        store.enabled.flatMap { runner.commands(of: $0) + host.windows.commands(of: $0) }
    }

    /// Only opens the settings, because nothing else may turn a plugin on.
    private var manage: FooCommand {
        FooCommand(id: "plugins.manage", title: tr("Manage Plugins…"), symbol: "puzzlepiece.extension") { [self] in
            showInstalled()
        }
    }

    public var panelSection: AnyView? {
        AnyView(PluginsPanelSection(module: self))
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Plugins"), symbol: "puzzlepiece.extension.fill", tint: .indigo) { [self] in
            PluginsSettings(actions: actions, settings: settings)
        }
    }

    /// Where the user can update plugins and see why one does not run.
    func showInstalled() {
        actions.page = .installed
        openSettings()
    }

    /// Looks for updates from now on.
    public func startChecking() {
        market.startChecking(settings)
    }

    public func stop() async {
        await store.stop()
    }

    // MARK: Command line

    /// The plugins that other programs can call, or only one of them. One that has
    /// just been started may not have registered everything yet, so this waits a little.
    func available(
        _ id: String? = nil, until deadline: ContinuousClock.Instant = .now + .seconds(5),
    ) async throws -> [PluginInfo] {
        func plugins() throws -> [ActivePlugin] {
            try id.map { try [plugin($0)] } ?? store.enabled
        }
        while try plugins().contains(where: { $0.service.state == .starting }), ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(20)) } catch { break }
        }
        return try plugins().map { plugin in
            let manifest = plugin.manifest, offers = plugin.service.offers
            return PluginInfo(
                id: manifest.id, name: manifest.name, version: manifest.version?.description,
                description: manifest.description,
                interfaces: offers.interfaces.items.map {
                    .init(name: $0.id, description: $0.description, arguments: $0.arguments)
                },
                commands: offers.commands.items.map {
                    .init(id: $0.id, title: $0.title, description: $0.description)
                },
            )
        }
    }

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.checksPluginUpdates)
        router.handle(PluginListCommand.self) { [unowned self] in try await available($0.plugin) }
        router.handle(PluginCallCommand.self) { [unowned self] command in
            try await plugin(command.plugin).service.call(
                command.interface, command.arguments,
                until: command.timeout.map { .now + .seconds($0) },
            )
        }
        router.handle(PluginRunCommand.self) { [unowned self] command in
            let answer = try await runner.run(command.command, of: plugin(command.plugin))
            return .init(output: answer.text ?? "")
        }
        // For those who write plugins. None of these turns a plugin on.
        router.handle(PluginStatusCommand.self) { [unowned self] _ in
            store.reload()
            return store.installed.map { status($0) }
        }
        router.handle(PluginSearchCommand.self) { [unowned self] command in
            await market.sources.refresh(olderThan: Self.freshness)
            let found = try market.search(command.text ?? ""), problems = market.problems(of: market.sources.enabled)
            // Otherwise, it would look as if there were no such plugin.
            guard !found.isEmpty || problems.isEmpty else { throw FooError.failed(problems.joined(separator: "\n")) }
            return found
        }
        router.handle(PluginInstallCommand.self) { [unowned self] in try await install($0) }
        router.handle(PluginUpdateCommand.self) { [unowned self] in try await update($0.plugin) }
        router.handle(PluginUninstallCommand.self) { [unowned self] command in
            store.reload()
            guard let plugin = store.installed.first(where: { ($0.manifest?.id ?? $0.id) == command.plugin }) else {
                throw notInstalled(command.plugin)
            }
            try await market.installer.uninstall(plugin)
            return .init()
        }
        router.handle(PluginRestartCommand.self) { [unowned self] in try await restart($0.plugin) }
        router.handle(PluginLogCommand.self) { [unowned self] command in
            try PluginLogCommand.Response(text: plugin(command.plugin).storage.logTail(lines: command.lines))
        }
    }

    /// What a caller gets may be this many seconds old.
    private static let freshness: TimeInterval = 300

    private func install(_ command: PluginInstallCommand) async throws -> [PluginStatus] {
        guard [command.plugin, command.path, command.url].count(where: { $0 != nil }) == 1,
              command.plugin != nil || (command.source == nil && command.version == nil) else {
            throw FooError.invalid(tr("Say what to install with one of “plugin”, “path” and “url”."))
        }
        store.reload()
        if let path = command.path {
            let place = try URL(remotePath: path)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else {
                throw FooError.invalid(tr("“\(path)” does not exist."))
            }
            // The user can go on working on a folder.
            if isFolder.boolValue { return try [status(store.install(place))] }
            return try await [status(market.installer.install(archive: place))]
        }
        if let text = command.url {
            guard let url = URL(string: text), url.scheme == "https", url.host()?.isEmpty == false else {
                throw FooError.invalid(tr("“\(text)” is not an address with https."))
            }
            return try await [status(market.installer.install(archive: url))]
        }

        let id = command.plugin ?? ""
        let version = try command.version.map { text in
            guard let version = PluginVersion(text) else {
                throw FooError.invalid(tr("“\("version")” must be a version like 1.2.0, not “\(text)”."))
            }
            return version
        }
        await market.sources.refresh(olderThan: Self.freshness)
        let plan = try market.planner.install(id, version, from: market.source(of: id, named: command.source).id)
        if let step = replacesRunning(plan) { throw FooError.notAllowed(waitNote(step.manifest.name)) }
        try await market.installer.perform(plan)
        return try ([id] + plan.steps.map(\.id).filter { $0 != id }).map(status)
    }

    /// Something that is on and would get other files.
    private func replacesRunning(_ plan: MarketPlan) -> MarketPlan.Step? {
        plan.steps.first { store.on.contains($0.id) }
    }

    private func waitNote(_ name: String) -> String {
        tr("“\(name)” is on, so only the user can update it, in Foo › Settings › Plugins.")
    }

    private func update(_ id: String?) async throws -> PluginUpdateCommand.Response {
        store.reload()
        if let id, !store.taken.contains(id) { throw notInstalled(id) }
        await market.check()
        var updated: [String] = [], waiting: [String] = []
        for next in id.map({ [$0] }) ?? store.taken.sorted() where !updated.contains(next) {
            // Another one may have brought it along.
            guard market.planner.update(for: next) != nil else { continue }
            let plan: MarketPlan
            do { plan = try market.planner.update([next]) } catch {
                // One that does not fit must not keep the others from their updates.
                guard id == nil else { throw error }
                waiting.append(next)
                continue
            }
            if replacesRunning(plan) != nil {
                waiting.append(next)
            } else {
                try await market.installer.perform(plan)
                updated += plan.steps.map(\.id)
            }
        }
        if !waiting.isEmpty { showInstalled() }
        return try .init(updated: updated.map(status), waiting: waiting.map(status))
    }

    private func notInstalled(_ id: String) -> FooError {
        .invalid(tr("There is no plugin “\(id)”."))
    }

    private func status(_ id: String) throws -> PluginStatus {
        guard let plugin = store.installed.first(where: { ($0.manifest?.id ?? $0.id) == id }) else {
            throw notInstalled(id)
        }
        return status(plugin)
    }

    private func status(_ plugin: InstalledPlugin) -> PluginStatus {
        let manifest = plugin.manifest, id = manifest?.id ?? plugin.id, origin = store.origin(of: id)
        let (state, problem): (PluginStatus.State, String?) = if let manifest {
            if let plugin = store.active[manifest.id] {
                switch plugin.service.state {
                case .running: (.running, nil)
                case .starting: (.starting, plugin.service.crash ?? store.download(for: manifest))
                case let .failed(problem): (.failed, problem)
                case .stopped: (.off, nil)
                }
            } else if let obstacle = store.obstacles[manifest.id] {
                (.incompatible, obstacle.explanation)
            } else {
                store.changed.contains(manifest.id) ? (.changed, PluginStore.changeNote) : (.off, nil)
            }
        } else {
            (plugin.needsNewerFoo ? .incompatible : .invalid, plugin.problem)
        }
        return PluginStatus(
            id: id, name: manifest?.name, version: manifest?.version?.description,
            state: state, problem: problem, folder: plugin.folder.resolvingSymlinksInPath().path,
            source: origin.map { market.place(of: $0) }, update: market.planner.update(for: id)?.version.description,
        )
    }

    private func restart(_ id: String) async throws -> PluginStatus {
        let previous = store.active[id]?.service
        // Starts it again when its manifest has changed.
        store.reload()
        let plugin = try plugin(id)
        if plugin.service === previous { await plugin.service.restart() }
        try await plugin.service.firstStart()
        host.windows.reload(plugin)
        host.menuBar.reload(plugin)
        guard let installed = store.installed.first(where: { $0.manifest?.id == id }) else { throw isOff(id) }
        return status(installed)
    }

    /// A plugin that is turned on.
    private func plugin(_ id: String) throws -> ActivePlugin {
        guard let plugin = store.active[id] else { throw isOff(id) }
        return plugin
    }

    private func isOff(_ id: String) -> FooError {
        if store.changed.contains(id) { return .failed(PluginStore.changeNote) }
        if let obstacle = store.obstacles[id] { return .failed(obstacle.explanation) }
        let problem = store.installed.first { $0.manifest == nil && $0.id == id }?.problem
        return .invalid(problem ?? tr("No plugin with the id “\(id)” is turned on."))
    }
}

private struct PluginsPanelSection: View {
    let module: PluginsModule

    var body: some View {
        let commands = module.offered.filter(\.isInMenu)
        PanelCard {
            HStack {
                Text(tr("Plugins"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // In the grid, it would take a row of its own after three plugins.
                Button(action: module.showInstalled) {
                    Label(tr("Manage"), systemImage: "puzzlepiece.extension")
                        .font(.caption)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(tr("Manage Plugins…"))
            }
            if !commands.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 12) {
                    ForEach(commands) { PanelButton($0) }
                }
            }
            if let notice {
                Button(action: module.showInstalled) {
                    Label { Text(verbatim: notice.text) } icon: {
                        Image(systemName: notice.symbol).foregroundStyle(notice.color)
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PanelButtonStyle())
            }
        }
    }

    /// Here instead of in a window of its own, which could end up in a recording.
    private var notice: (text: String, symbol: String, color: Color)? {
        let stopped = module.store.obstacles.count
        if stopped > 0 { return (tr("Plugins that cannot run: \(stopped)"), "exclamationmark.triangle.fill", .orange) }
        let updates = module.market.updates.count
        return updates > 0 ? (tr("Updates for plugins: \(updates)"), "arrow.down.circle", .accentColor) : nil
    }
}
