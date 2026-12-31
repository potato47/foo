import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Extensions that the user has added to Foo. A plugin can run a service in the
/// background, and fills the slots of Foo with what it declares.
///
/// Only the settings window turns a plugin on. A command for this would let any
/// caller run a program through Foo.
public final class PluginsModule: FooModule {
    public let id = "plugins"
    private let store: PluginStore
    private let slots: [any PluginSlot]
    /// Runs after `commands` has changed.
    public var commandsDidChange: () -> Void = {}

    /// `openSettings` shows the settings of this module.
    public convenience init(api: PluginAPI, openSettings: @escaping () -> Void) {
        let approvals = KeychainItem(
            service: "\(AppIdentity.current.bundleID).plugins", account: "approvals", label: "Foo Plugins",
        )
        let store = PluginStore(approvals: approvals, api: api)
        // To add a kind of extension, add its slot here.
        self.init(store: store, slots: [
            PluginWindows(store: store), PluginMenuBar(store: store, openSettings: openSettings),
            PluginCommands(store: store),
        ])
    }

    init(store: PluginStore, slots: [any PluginSlot]) {
        self.store = store
        self.slots = slots
        store.didChange = { [unowned self] in update() }
        update()
    }

    private func update() {
        slots.forEach { $0.update(store.enabled) }
        commandsDidChange()
    }

    /// What the plugins offer to the user, plugin by plugin.
    public var commands: [FooCommand] {
        store.enabled.flatMap { plugin in slots.flatMap { $0.commands(of: plugin) } }
    }

    public var panelSection: AnyView? {
        AnyView(PluginsPanelSection(module: self))
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Plugins"), symbol: "puzzlepiece.extension.fill", tint: .indigo) { [self] in
            PluginsSettings(store: store, show: show)
        }
    }

    public func stop() async {
        for slot in slots {
            await slot.stop()
        }
        await store.stop()
    }

    func show(_ view: PluginManifest.View, of plugin: ActivePlugin) {
        slots.lazy.compactMap { $0 as? any PluginViewSlot }.first { $0.hosts(view) }?.show(view, of: plugin)
    }

    // MARK: Command line

    /// The plugins that other programs can call or open.
    var available: [PluginInfo] {
        store.enabled.map(\.manifest).map { manifest in
            PluginInfo(
                id: manifest.id, name: manifest.name, version: manifest.version,
                interfaces: (manifest.service?.interfaces ?? []).map {
                    .init(name: $0.name, description: $0.description, arguments: $0.arguments)
                },
                views: manifest.views.map { .init(id: $0.id, title: $0.title, placement: $0.placement) },
                commands: manifest.commands.map { .init(id: $0.id, title: $0.title, description: $0.description) },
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
            let plugin = try plugin(command.plugin)
            let view = plugin.manifest.views.first { command.view == nil || $0.id == command.view }
            guard let view else {
                throw FooError.invalid(command.view.map { tr("The plugin “\(plugin.id)” has no view “\($0)”.") }
                    ?? tr("The plugin “\(plugin.id)” has no views."))
            }
            show(view, of: plugin)
            return Acknowledgement()
        }
        router.handle(PluginMenuBarCommand.self) { [unowned self] command in
            let plugin = try plugin(command.plugin)
            guard let view = plugin.manifest.views.first(where: { $0.id == command.view }) else {
                throw FooError.invalid(tr("The plugin “\(plugin.id)” has no view “\(command.view)”."))
            }
            guard view.placement == .menubar, let slot = slots.lazy.compactMap({ $0 as? PluginMenuBar }).first else {
                throw FooError.invalid(tr("The view “\(view.id)” is not in the menu bar."))
            }
            if let symbol = command.symbol, PluginManifest.symbol(symbol) == nil {
                throw FooError.invalid(tr("macOS has no symbol “\(symbol)”."))
            }
            slot.setLabel(
                .init(title: command.title, symbol: command.symbol), for: .init(plugin: plugin.id, view: view.id),
            )
            return Acknowledgement()
        }
        router.handle(PluginRunCommand.self) { [unowned self] request in
            let plugin = try plugin(request.plugin)
            guard let command = plugin.manifest.commands.first(where: { $0.id == request.command }),
                  let slot = slots.lazy.compactMap({ $0 as? PluginCommands }).first
            else {
                throw FooError.invalid(tr("The plugin “\(plugin.id)” has no command “\(request.command)”."))
            }
            return try await .init(output: slot.run(command, of: plugin))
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
                switch plugin.service?.state {
                case .running: (.running, plugin.missingFile.map { tr("“\($0)” does not exist.") })
                case .starting: (.starting, plugin.service?.crash)
                case let .failed(problem): (.failed, problem)
                case .stopped: (.off, nil)
                case nil: (.on, plugin.missingFile.map { tr("“\($0)” does not exist.") })
                }
            } else {
                store.changed.contains(manifest.id) ? (.changed, PluginStore.changeNote) : (.off, nil)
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
        let previous = store.active[id]?.service
        // Starts it again when its manifest has changed.
        store.reload()
        let plugin = try plugin(id)
        if let service = plugin.service {
            if service === previous { await service.restart() }
            try await service.firstStart()
        }
        slots.forEach { $0.reload(plugin) }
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
        let problem = store.installed.first { $0.manifest == nil && $0.id == id }?.problem
        return .invalid(problem ?? tr("No plugin with the id “\(id)” is turned on."))
    }

    private func call(_ command: PluginCallCommand) async throws -> String {
        let deadline = command.timeout.map { ContinuousClock.now + .seconds($0) }
        let plugin = try plugin(command.plugin)
        guard let service = plugin.service,
              let interface = plugin.manifest.service?.interfaces.first(where: { $0.name == command.interface })
        else {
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
