import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Programs of the user that Foo runs in the background. They can show a page in
/// a window and offer interfaces for `foo plugin`.
///
/// Only the settings window turns a plugin on. A command for this would let any
/// caller run a program through Foo.
public final class PluginsModule: FooModule {
    public let id = "plugins"
    private let store: PluginStore
    private let show: @MainActor (PluginManifest, PluginStore) -> Void

    public convenience init(api: PluginAPI) {
        let approvals = KeychainItem(
            service: "\(AppIdentity.current.bundleID).plugins", account: "approvals", label: "Foo Plugins",
        )
        self.init(store: PluginStore(approvals: approvals, api: api))
    }

    init(store: PluginStore, show: @escaping @MainActor (PluginManifest, PluginStore) -> Void = PluginWindow.show) {
        self.store = store
        self.show = show
    }

    /// Runs after `commands` has changed.
    public var commandsDidChange: () -> Void {
        get { store.didChange }
        set { store.didChange = newValue }
    }

    /// Opens the page of each plugin.
    public var commands: [FooCommand] {
        store.enabled.filter { $0.page != nil }.map { manifest in
            FooCommand(
                id: "plugin.\(manifest.id)", title: manifest.name, symbol: manifest.symbol,
                hasOpenWindow: { PluginWindow.isOpen(manifest) },
            ) { [store, show] in show(manifest, store) }
        }
    }

    public var panelSection: AnyView? {
        AnyView(PluginsPanelSection(module: self))
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Plugins"), symbol: "puzzlepiece.extension.fill", tint: .indigo) { [store] in
            PluginsSettings(store: store)
        }
    }

    public func stop() async {
        await store.stop()
    }

    // MARK: Command line

    /// The plugins that other programs can call or open.
    var available: [PluginInfo] {
        store.enabled.filter { !$0.interfaces.isEmpty || $0.page != nil }.map { manifest in
            PluginInfo(
                id: manifest.id, name: manifest.name, version: manifest.version,
                hasPage: manifest.page != nil,
                interfaces: manifest.interfaces.map {
                    .init(name: $0.name, description: $0.description, arguments: $0.arguments)
                },
            )
        }
    }

    public func register(with router: RemoteRouter, settings _: SettingsStore) {
        router.handle(PluginListCommand.self) { [unowned self] _ in available }
        router.handle(PluginCallCommand.self) { [unowned self] command in
            let answer = try await call(command)
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))) ?? .string(answer)
        }
        router.handle(PluginOpenCommand.self) { [unowned self] command in
            guard let service = store.services[command.plugin] else { throw isOff(command.plugin) }
            guard service.manifest.page != nil else {
                throw FooError.invalid(tr("The plugin “\(command.plugin)” has no page."))
            }
            show(service.manifest, store)
            return Acknowledgement()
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
            guard let service = store.services[command.plugin] else { throw isOff(command.plugin) }
            return try PluginLogCommand.Response(text: service.logTail(lines: command.lines))
        }
    }

    private func status(_ plugin: InstalledPlugin) -> PluginStatus {
        let manifest = plugin.manifest
        let (state, problem): (PluginStatus.State, String?) = if let manifest {
            switch store.services[manifest.id]?.state {
            case .running: (.running, nil)
            case .starting: (.starting, store.services[manifest.id]?.crash)
            case let .failed(problem): (.failed, problem)
            case .stopped, nil: store.changed.contains(manifest.id) ? (.changed, PluginStore.changeNote) : (.off, nil)
            }
        } else {
            (.invalid, plugin.problem)
        }
        return PluginStatus(
            id: manifest?.id ?? plugin.id, name: manifest?.name, version: manifest?.version,
            state: state, problem: problem, folder: plugin.folder.resolvingSymlinksInPath().path,
        )
    }

    private func restart(_ id: String) async throws -> PluginStatus {
        let previous = store.services[id]
        // Starts it again when its manifest has changed.
        store.reload()
        guard let plugin = store.installed.first(where: { $0.manifest?.id == id }), let service = store.services[id]
        else { throw isOff(id) }
        if service === previous { await service.restart() }
        try await service.firstStart()
        return status(plugin)
    }

    private func isOff(_ id: String) -> FooError {
        if store.changed.contains(id) { return .failed(PluginStore.changeNote) }
        let problem = store.installed.first { $0.manifest == nil && $0.id == id }?.problem
        return .invalid(problem ?? tr("No plugin with the id “\(id)” is turned on."))
    }

    private func call(_ command: PluginCallCommand) async throws -> String {
        let deadline = command.timeout.map { ContinuousClock.now + .seconds($0) }
        guard let service = store.services[command.plugin] else {
            throw FooError.invalid(tr("No plugin with the id “\(command.plugin)” is turned on."))
        }
        guard let interface = service.manifest.interfaces.first(where: { $0.name == command.interface }) else {
            throw FooError.invalid(tr("The plugin “\(command.plugin)” has no interface “\(command.interface)”."))
        }
        let arguments = try WireFormat.encoder().encode(command.arguments)
        let endpoint = try await service.endpoint(until: deadline)
        return try await PluginRequest.send(arguments, to: interface.path, at: endpoint, until: deadline)
    }
}

private struct PluginsPanelSection: View {
    let module: PluginsModule

    var body: some View {
        let commands = module.commands
        if !commands.isEmpty {
            PanelCard(tr("Plugins")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 12) {
                    ForEach(commands) { PanelButton($0) }
                }
            }
        }
    }
}
