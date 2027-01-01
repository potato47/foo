import ArgumentParser
import FooProtocol
import Foundation

public struct FooCLI: AsyncParsableCommand {
    static let commands = CommandList(
        .init(ToolCommand.self, .screenshot, .recording, .preview, .speech), .init(UI.self, .ui), .init(AI.self, .ai),
        .init(Plugin.self), .init(AppCommand.self),
    )

    public static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "foo",
            abstract: text(
                "Screenshots, recordings and more from the command line.",
                "在命令行中截图、录屏和使用其他工具。",
            ),
            discussion: text(
                """
                Results go to standard output, messages to standard error.
                Exit status: 0 success, 1 failure, 3 cancelled, 4 macOS permission missing, 5 app unavailable, \
                6 not allowed, 64 wrong arguments.
                """,
                """
                结果写到标准输出，提示写到标准错误。
                退出码：0 成功，1 失败，3 用户取消，4 缺少系统权限，5 无法连接 App，6 未开放，64 参数错误。
                """,
            ) + commands.note,
            version: AppLocator.version,
            subcommands: commands.visible,
        )
    }

    public init() {}

    /// Like `main`, but the help shows only what is open.
    public static func start() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            var command = try await asyncParseAsRoot(arguments)
            if var command = command as? any AsyncParsableCommand {
                try await command.run()
            } else {
                try command.run()
            }
        } catch {
            // The help is written here, after all commands have been parsed.
            let showsList = exitCode(for: error).isSuccess && CommandList.isShown(for: arguments)
            CommandList.$open.withValue(showsList ? CommandList.openModules() : nil) { exit(withError: error) }
        }
    }
}

extension ImageFormat: ExpressibleByArgument {}
