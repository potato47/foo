import AppKit
import FooCore
import FooProtocol
import FooUI

/// The search field for apps and for the commands of every tool.
public final class LauncherModule: FooModule {
    public static let showCommand = "launcher.show"

    /// An action of the app itself that is not a command with a shortcut.
    public struct Action {
        let id: String
        let title: String
        let symbol: String
        let run: @MainActor () -> Void

        public init(id: String, title: String, symbol: String, run: @escaping @MainActor () -> Void) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.run = run
        }
    }

    public let id = "launcher"
    /// Set once all modules are known.
    public weak var registry: CommandRegistry?

    private let actions: () -> [Action]
    private let index = AppIndex()
    private let usage = UsageStore()
    private var panel: LauncherPanel?

    public init(actions: @escaping () -> [Action]) {
        self.actions = actions
        Task { [index] in await index.refresh() }
    }

    public private(set) lazy var commands: [FooCommand] = [
        FooCommand(
            id: Self.showCommand, title: tr("Search Apps and Commands"), symbol: "magnifyingglass",
            hotKey: HotKey(settingText: "opt+space"),
        ) { [self] in toggle() },
    ]

    // MARK: Panel

    private func toggle() {
        if panel == nil { show() } else { close() }
    }

    private func show() {
        guard panel == nil, let screen = NSScreen.withPointer else { return }
        let model = LauncherModel { [usage] in usage.weight(of: $0) }
        model.items = items()
        let panel = LauncherPanel(
            model: model,
            open: { [weak self] in self?.run($0) },
            dismiss: { [weak self] in self?.close() },
        )
        self.panel = panel
        panel.show(on: screen)
        Task {
            // Apps may have been installed since the last time.
            let known = index.apps
            await index.refresh()
            if index.apps != known { model.items = items() }
        }
    }

    public func close() {
        guard let panel else { return }
        self.panel = nil
        panel.close()
    }

    private func run(_ item: LauncherItem) {
        close()
        Task {
            do {
                try await open(item)
            } catch {
                if !FooError.isCancellation(error) { registry?.didFail(error) }
            }
        }
    }

    private func open(_ item: LauncherItem) async throws {
        usage.record(item.id)
        try await item.open()
    }

    // MARK: Items

    private func items() -> [LauncherItem] {
        apps + commandItems
    }

    private var apps: [LauncherItem] {
        index.apps.map { app in
            LauncherItem(app, detail: tr("App")) {
                do {
                    try await NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
                } catch {
                    throw FooError.failed(error.localizedDescription)
                }
            }
        }
    }

    private var commandItems: [LauncherItem] {
        guard let registry else { return [] }
        let commands = registry.modules.flatMap { module in
            module.commands.filter { $0.id != Self.showCommand && $0.isAvailable }.map { command in
                LauncherItem(
                    command: command.id, title: command.fullTitle, detail: module.settingsPane?.title ?? "Foo",
                    symbol: command.symbol, shortcut: registry.hotKey(for: command)?.displayText,
                ) { try await registry.perform(command.id) }
            }
        }
        return commands + actions().map { action in
            LauncherItem(
                command: action.id,
                title: action.title,
                detail: "Foo",
                symbol: action.symbol,
                open: action.run,
            )
        }
    }

    // MARK: Command line

    public func register(with router: RemoteRouter, settings _: SettingsStore) {
        router.handle(SearchCommand.self) { [unowned self] command in
            guard let query = command.query else {
                show()
                return []
            }
            await index.refresh()
            let results = LauncherSearch.results(for: query, in: items(), limit: command.opens ? 1 : command.limit) {
                [usage] in usage.weight(of: $0)
            }
            guard let first = results.first else { throw FooError.failed(tr("Nothing matches “\(query)”.")) }
            if command.opens { try await open(first) }
            return results.map { SearchMatch(id: $0.id, kind: $0.kind, title: $0.title) }
        }
    }
}
