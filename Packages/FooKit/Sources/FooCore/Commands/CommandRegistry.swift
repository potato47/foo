import Foundation
import Observation
import OSLog

/// All modules and commands, and the only place that runs a command.
@Observable
public final class CommandRegistry {
    public enum HotKeyProblem: Equatable {
        case usedBySystem
        case usedByCommand(String)
        case unavailable
    }

    public let modules: [any FooModule]
    public private(set) var hotKeyProblems: [String: HotKeyProblem] = [:]

    /// Closes the panel and similar surfaces before a command starts. The panel
    /// stays open if `keepsPanel` is true.
    @ObservationIgnored public var willRun: (_ id: String, _ keepsPanel: Bool) -> Void = { _, _ in }
    /// Presents a failure to the user.
    @ObservationIgnored public var didFail: (any Error) -> Void = { _ in }

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let center = HotKeyCenter()
    @ObservationIgnored private var registrations: [String: UInt32] = [:]
    /// The commands whose shortcut is already a setting.
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private let logger = Logger(category: "commands")

    public init(modules: [any FooModule], settings: SettingsStore = .shared) {
        self.modules = modules
        self.settings = settings
        registerSettings()
    }

    /// Read from the modules each time, because plugins come and go.
    public var commands: [FooCommand] {
        modules.flatMap(\.commands)
    }

    /// A module calls this after its list of commands has changed.
    public func commandsDidChange() {
        registerSettings()
        updateHotKeys()
    }

    private func registerSettings() {
        for command in commands where command.isLasting && known.insert(command.id).inserted {
            settings.register(command.hotKeySetting)
            settings.observe(command.hotKeySetting) { [unowned self] _ in updateHotKeys() }
        }
    }

    public func command(_ id: String) -> FooCommand? {
        commands.first { $0.id == id }
    }

    public func run(_ id: String, fromHotKey: Bool = false) {
        Task {
            do {
                try await perform(id, fromHotKey: fromHotKey)
            } catch {
                guard !FooError.isCancellation(error) else { return }
                logger.error("\(id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                didFail(error)
            }
        }
    }

    /// Runs a command and waits for it. Failures are left to the caller.
    public func perform(_ id: String, fromHotKey: Bool = false) async throws {
        guard let command = command(id) else {
            logger.error("Unknown command \(id, privacy: .public)")
            return
        }
        willRun(id, fromHotKey && command.capturesPanel)
        try await command.action()
    }

    // MARK: Shortcuts

    public func hotKey(for command: FooCommand) -> HotKey? {
        settings[command.hotKeySetting].hotKey
    }

    public func setHotKey(_ hotKey: HotKey?, for command: FooCommand) {
        settings[command.hotKeySetting] = HotKeySetting(hotKey)
    }

    public func resetHotKeys() {
        for command in commands where command.isLasting {
            settings.set(nil, forName: command.hotKeySetting.name)
        }
    }

    /// Registers every shortcut again. Shortcuts that cannot be used are
    /// reported in `hotKeyProblems`.
    public func updateHotKeys() {
        suspendHotKeys()
        var owners: [HotKey: String] = [:]
        var problems: [String: HotKeyProblem] = [:]
        for command in commands where command.isLasting {
            guard let hotKey = hotKey(for: command) else { continue }
            if let owner = owners[hotKey] {
                problems[command.id] = .usedByCommand(owner)
                continue
            }
            do throws(HotKeyCenter.Failure) {
                registrations[command.id] = try center.register(hotKey) { [unowned self] in
                    run(command.id, fromHotKey: true)
                }
                owners[hotKey] = command.id
            } catch {
                problems[command.id] = error == .usedBySystem ? .usedBySystem : .unavailable
            }
        }
        hotKeyProblems = problems
    }

    /// Releases all shortcuts, so that a new one can be recorded.
    public func suspendHotKeys() {
        registrations.values.forEach(center.unregister)
        registrations = [:]
    }
}
