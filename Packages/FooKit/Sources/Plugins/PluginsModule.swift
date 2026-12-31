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
    private let runner = PluginCommands()
    /// Runs after `commands` has changed.
    public var commandsDidChange: () -> Void = {}
    private var isUpdating = false

    /// `openSettings` shows the settings of this module.
    public convenience init(api: PluginAPI, bun: BunRuntime, openSettings: @escaping () -> Void) {
        let approvals = KeychainItem(
            service: "\(AppIdentity.current.bundleID).plugins", account: "approvals", label: "Foo Plugins",
        )
        self.init(store: PluginStore(approvals: approvals, api: api, bun: bun), openSettings: openSettings)
    }

    init(store: PluginStore, openSettings: @escaping () -> Void = {}) {
        self.store = store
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

    /// What the plugins offer to the user, plugin by plugin.
    public var commands: [FooCommand] {
        store.enabled.flatMap { runner.commands(of: $0) + host.windows.commands(of: $0) }
    }

    public var panelSection: AnyView? {
        AnyView(PluginsPanelSection(module: self))
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Plugins"), symbol: "puzzlepiece.extension.fill", tint: .indigo) { [self] in
            PluginsSettings(store: store)
        }
    }

    public func stop() async {
        await store.stop()
    }

    // MARK: Command line

    /// The plugins that other programs can call. One that has just been started
    /// may not have registered everything yet, so this waits a little.
    func available(until deadline: ContinuousClock.Instant = .now + .seconds(5)) async -> [PluginInfo] {
        while store.enabled.contains(where: { $0.service.state == .starting }), ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(20)) } catch { break }
        }
        return store.enabled.map { plugin in
            let manifest = plugin.manifest, offers = plugin.service.offers
            return PluginInfo(
                id: manifest.id, name: manifest.name, version: manifest.version?.description,
                interfaces: offers.interfaces.items.map {
                    .init(name: $0.id, description: $0.description, arguments: $0.arguments)
                },
                commands: offers.commands.items.map {
                    .init(id: $0.id, title: $0.title, description: $0.description)
                },
            )
        }
    }

    public func register(with router: RemoteRouter, settings _: SettingsStore) {
        router.handle(PluginListCommand.self) { [unowned self] _ in await available() }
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
            return store.installed.map(status)
        }
        router.handle(PluginInstallCommand.self) { [unowned self] command in
            try status(store.install(URL(remotePath: command.path)))
        }
        router.handle(PluginRestartCommand.self) { [unowned self] in try await restart($0.plugin) }
        router.handle(PluginLogCommand.self) { [unowned self] command in
            try PluginLogCommand.Response(text: plugin(command.plugin).storage.logTail(lines: command.lines))
        }
    }

    private func status(_ plugin: InstalledPlugin) -> PluginStatus {
        let manifest = plugin.manifest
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
            id: manifest?.id ?? plugin.id, name: manifest?.name, version: manifest?.version?.description,
            state: state, problem: problem, folder: plugin.folder.resolvingSymlinksInPath().path,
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
        let commands = module.commands.filter(\.isInMenu)
        if !commands.isEmpty {
            PanelCard(tr("Plugins")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 12) {
                    ForEach(commands) { PanelButton($0) }
                }
            }
        }
    }
}
