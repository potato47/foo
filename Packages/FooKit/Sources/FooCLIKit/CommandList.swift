import ArgumentParser
import FooProtocol

/// The subcommands that the help shows.
///
/// This only keeps the help short. Foo itself decides what is allowed, so
/// a hidden command can still be parsed and then explains what is missing.
struct CommandList {
    struct Entry {
        let command: any ParsableCommand.Type
        /// One of these is enough to use some of the command. Always shown when empty.
        let modules: [APIModule]

        init(_ command: any ParsableCommand.Type, _ modules: APIModule...) {
            self.command = command
            self.modules = modules
        }
    }

    /// What is open to the command line, while the help is written. Everything is shown when nil.
    @TaskLocal static var open: Set<APIModule>?

    let entries: [Entry]

    init(_ entries: Entry...) {
        self.entries = entries
    }

    var visible: [any ParsableCommand.Type] {
        guard let open = Self.open else { return entries.map(\.command) }
        return entries.filter { $0.modules.isEmpty || !open.isDisjoint(with: $0.modules) }.map(\.command)
    }

    /// A line for the end of the help, so that nobody believes a command does not exist.
    var note: String {
        let hidden = entries.count - visible.count
        guard hidden > 0 else { return "" }
        return text(
            "\n\nNot shown: \(hidden) more that are not open. See Foo › Settings › Command Line.",
            "\n\n另有 \(hidden) 个命令未开放，见 Foo ›“设置”›“命令行”。",
        )
    }

    /// Whether these arguments print a list of commands. The scripts for
    /// completions are written once, so they need every command.
    static func isShown(for arguments: [String]) -> Bool {
        !arguments.contains { ["--generate-completion-script", "--experimental-dump-help", "--version"]
            .contains(String($0.prefix { $0 != "=" }))
        }
    }

    /// Asks Foo what is open. Does not start Foo only to show help.
    static func openModules() -> Set<APIModule>? {
        try? Set(AppLocator.runningClient.send(StatusCommand(), timeout: .milliseconds(500)).modules)
    }
}
