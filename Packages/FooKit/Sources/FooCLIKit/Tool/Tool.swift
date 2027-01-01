import ArgumentParser
import FooProtocol
import Foundation

/// The tools of Foo. A new one is another subcommand with a module of its own.
struct ToolCommand: AsyncParsableCommand {
    static let commands = CommandList(
        .init(Screenshot.self, .screenshot), .init(Recording.self, .recording), .init(Preview.self, .preview),
        .init(Speech.self, .speech),
    )

    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "tool",
            abstract: text("Use the tools of Foo.", "使用 Foo 的工具。"),
            discussion: commands.note,
            subcommands: commands.visible,
        )
    }
}

// MARK: - What several tools offer

struct Windows<API: APITool>: FooSubcommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "windows", abstract: text(
            "Windows on screen, front to back.",
            "屏幕上的窗口，从前到后。",
        ))
    }

    @OptionGroup var options: GlobalOptions
    func run() async throws {
        try await send(ListWindowsCommand<API>()) { windows in
            Console.table(windows.map { [String($0.id), $0.app, $0.frame.description, $0.title] })
        }
    }
}

struct Displays<API: APITool>: FooSubcommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "displays",
            abstract: text("Connected displays.", "已连接的显示器。"),
        )
    }

    @OptionGroup var options: GlobalOptions
    func run() async throws {
        try await send(ListDisplaysCommand<API>()) { displays in
            Console.table(displays.map {
                [String($0.id), $0.name, $0.frame.description, "@\(Int($0.scale))x"]
            })
        }
    }
}

struct History<API: APITool>: FooSubcommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "history", abstract: text(
            "Show the latest files of this tool.",
            "显示这个工具最近的文件。",
        ))
    }

    @Option(help: ArgumentHelp(text("How many to show.", "显示的数量。")))
    var limit = 20

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        try await send(HistoryCommand<API>(limit: limit)) { entries in
            Console.table(entries.map { entry in
                [
                    entry.date
                        .formatted(Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .current).year().month()
                            .day().time(includingFractionalSeconds: false)),
                    "\(entry.width)x\(entry.height)",
                    entry.path,
                ]
            })
        }
    }
}

enum Arguments {
    static func rect(_ value: String) throws -> ScreenRect {
        guard let rect = ScreenRect(text: value) else {
            throw ValidationError(text("--rect needs four numbers: x,y,width,height.", "--rect 需要四个数字：x,y,宽,高。"))
        }
        return rect
    }
}
