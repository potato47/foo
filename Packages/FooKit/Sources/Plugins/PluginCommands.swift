import AppKit
import FooCore
import FooProtocol
import FooUI

/// The commands of plugins, in the search, in the panel and with shortcuts.
final class PluginCommands {
    /// Each runs only once at a time.
    private var running: Set<String> = []

    static func name(of command: String, in plugin: String) -> String {
        // Both parts can contain dots, but no slash.
        "plugin.\(plugin)/command/\(command)"
    }

    func commands(of plugin: ActivePlugin) -> [FooCommand] {
        plugin.service.offers.commands.items.map { command in
            FooCommand(
                id: Self.name(of: command.id, in: plugin.id), title: command.title,
                fullTitle: { plugin.manifest.fullTitle(command.title) },
                symbol: NSImage.existingSymbol(command.symbol) ?? plugin.manifest.symbol,
                // A plugin may have many, and the panel is small.
                isInMenu: command.isInPanel, isInPanel: command.isInPanel,
            ) { [weak self] in await self?.start(command, of: plugin) }
        }
    }

    /// For the user, who sees the answer only if the plugin wants that.
    private func start(_ command: PluginCommand, of plugin: ActivePlugin) async {
        let title = plugin.manifest.fullTitle(command.title)
        do {
            let answer = try await run(command.id, of: plugin)
            let text = (answer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch answer.output {
            case .toast: Toast.show(text.isEmpty ? command.title : String(text.prefix(300)))
            case .copy:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                Toast.show(tr("Copied"), symbol: "doc.on.doc.fill")
            case nil: break
            }
        } catch {
            plugin.showError(error, in: title)
        }
    }

    /// Returns the answer. Cancelling also tells the program.
    func run(_ command: String, of plugin: ActivePlugin) async throws -> PluginService.Answer {
        let name = Self.name(of: command, in: plugin.id)
        guard running.insert(name).inserted else {
            let title = plugin.service.offers.commands[command]?.title ?? command
            throw FooError.failed(tr("“\(title)” is still running."))
        }
        defer { running.remove(name) }
        return try await plugin.service.run(command)
    }
}

extension ActivePlugin {
    /// Something has failed that the user has started.
    func showError(_ error: any Error, in title: String) {
        guard !FooError.isCancellation(error), (error as? RemoteError)?.code != .cancelled else { return }
        Toast.showError("\(title)\n\(error.localizedDescription)", action: (tr("Show Log"), storage.showLog))
    }
}
