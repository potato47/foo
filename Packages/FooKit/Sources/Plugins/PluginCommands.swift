import AppKit
import FooCore
import FooUI

/// The commands of plugins, in the search and with shortcuts.
final class PluginCommands: PluginSlot {
    private struct Run {
        let command: PluginManifest.Command
        let task: Task<String, any Error>
    }

    private let store: PluginStore
    /// By the name of the command. Each runs only once at a time.
    private var runs: [String: Run] = [:]

    init(store: PluginStore) {
        self.store = store
    }

    static func name(of command: PluginManifest.Command, in plugin: ActivePlugin) -> String {
        // Both parts can contain dots, but no slash.
        "plugin.\(plugin.id)/command/\(command.id)"
    }

    func commands(of plugin: ActivePlugin) -> [FooCommand] {
        plugin.manifest.commands.map { command in
            FooCommand(
                id: Self.name(of: command, in: plugin), title: command.title,
                fullTitle: { plugin.manifest.fullTitle(command.title) }, symbol: command.symbol,
                // A plugin may have many, and the panel is small.
                isInMenu: false,
            ) { [weak self] in await self?.start(command, of: plugin) }
        }
    }

    /// Ends what the user no longer agrees to.
    func update(_ plugins: [ActivePlugin]) {
        let known = Dictionary(uniqueKeysWithValues: plugins.flatMap { plugin in
            plugin.manifest.commands.map { (Self.name(of: $0, in: plugin), $0.action) }
        })
        for (name, run) in runs where known[name] != run.command.action {
            run.task.cancel()
        }
    }

    func stop() async {
        let tasks = runs.values.map(\.task)
        tasks.forEach { $0.cancel() }
        for task in tasks {
            _ = await task.result
        }
    }

    // MARK: Run

    /// For the user, who sees the answer only if the plugin wants that.
    private func start(_ command: PluginManifest.Command, of plugin: ActivePlugin) async {
        do {
            let output = try await run(command, of: plugin).trimmingCharacters(in: .whitespacesAndNewlines)
            switch command.output {
            case .none: break
            case .toast: Toast.show(output.isEmpty ? command.title : String(output.prefix(300)))
            case .copy:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(output, forType: .string)
                Toast.show(tr("Copied"), symbol: "doc.on.doc.fill")
            }
        } catch {
            guard !FooError.isCancellation(error) else { return }
            Toast.showError(
                "\(plugin.manifest.fullTitle(command.title))\n\(error.localizedDescription)",
                action: (tr("Show Log"), plugin.storage.showLog),
            )
        }
    }

    /// Returns the answer. Cancelling also ends the program.
    func run(_ command: PluginManifest.Command, of plugin: ActivePlugin) async throws -> String {
        let name = Self.name(of: command, in: plugin)
        guard runs[name] == nil else { throw FooError.failed(tr("“\(command.title)” is still running.")) }
        let task = Task { [store] in
            switch command.action {
            case let .run(script):
                return try await store.run(script, for: plugin)
            case let .interface(interface):
                guard let service = plugin.service else { throw FooError.failed(tr("The plugin is not running.")) }
                let endpoint = try await service.endpoint(until: nil)
                return try await PluginRequest.send(Data("{}".utf8), to: interface.path, at: endpoint, until: nil)
            }
        }
        runs[name] = Run(command: command, task: task)
        defer { runs[name] = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
