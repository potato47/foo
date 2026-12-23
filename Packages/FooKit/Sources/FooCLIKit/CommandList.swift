import ArgumentParser
import FooProtocol

/// The subcommands that the help shows.
///
/// This only keeps the help short. Foo itself decides what a caller may do, so
/// a hidden command can still be parsed and then explains what is missing.
struct CommandList {
    struct Entry {
        let command: any ParsableCommand.Type
        /// One of these is enough to use some of the command. Always shown when empty.
        let scopes: [CommandScope]
        /// Any plugin is enough. Which ones exist is not known here.
        let needsPlugin: Bool

        init(_ command: any ParsableCommand.Type, _ scopes: CommandScope...) {
            self.command = command
            self.scopes = scopes
            self.needsPlugin = false
        }

        init(forPlugins command: any ParsableCommand.Type) {
            self.command = command
            self.scopes = []
            self.needsPlugin = true
        }

        func isVisible(to allowed: Set<CommandScope>) -> Bool {
            if needsPlugin { return allowed.contains { $0.pluginID != nil } }
            return scopes.isEmpty || !allowed.isDisjoint(with: scopes)
        }
    }

    /// What the caller may do, while the help is written. Everything is shown when nil.
    @TaskLocal static var allowed: Set<CommandScope>?

    let entries: [Entry]

    init(_ entries: Entry...) {
        self.entries = entries
    }

    var visible: [any ParsableCommand.Type] {
        guard let allowed = Self.allowed else { return entries.map(\.command) }
        return entries.filter { $0.isVisible(to: allowed) }.map(\.command)
    }

    /// A line for the end of the help, so that nobody believes a command does not exist.
    var note: String {
        let hidden = entries.count - visible.count
        guard hidden > 0 else { return "" }
        return text(
            "\n\nNot shown: \(hidden) more that you may not use. See Foo › Settings › Command Line.",
            "\n\n另有 \(hidden) 个命令未对当前调用方开放，见 Foo ›“设置”›“命令行”。",
        )
    }

    /// Whether these arguments print a list of commands. The scripts for
    /// completions are written once and without a token, so they need every command.
    static func isShown(for arguments: [String]) -> Bool {
        !arguments.contains { ["--generate-completion-script", "--experimental-dump-help", "--version"]
            .contains(String($0.prefix { $0 != "=" }))
        }
    }

    /// Asks Foo what the caller may do. Does not start Foo only to show help.
    static func allowedScopes() -> Set<CommandScope>? {
        do {
            return try Set(AppLocator.runningClient.send(StatusCommand(), timeout: .milliseconds(500)).access)
        } catch let error as RemoteError where error.code == .notAllowed {
            Console.error(error.message)
        } catch {}
        return nil
    }
}
