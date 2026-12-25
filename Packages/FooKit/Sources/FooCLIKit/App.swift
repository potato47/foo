import ArgumentParser
import FooProtocol
import Foundation

/// Foo itself.
struct AppCommand: AsyncParsableCommand {
    static let commands = CommandList(
        .init(Config.self, .app), .init(Settings.self, .app), .init(Panel.self, .app), .init(Status.self),
    )

    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "app",
            abstract: text("Control Foo itself.", "控制 Foo 本身。"),
            discussion: commands.note,
            subcommands: commands.visible,
        )
    }

    struct Config: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: text("Read and change settings.", "读取和修改设置。"),
            subcommands: [Get.self, Set.self, Reset.self],
        )

        private static func describe(_ entry: SettingEntry) -> [String] {
            [
                entry.key,
                entry.value.isEmpty ? "\"\"" : entry.value,
                entry.allowed.map { "[\($0.joined(separator: "|"))]" } ?? "",
            ]
        }

        struct Get: FooSubcommand {
            static let configuration = CommandConfiguration(abstract: text("Show one setting, or all.", "显示一项或全部设置。"))
            @Argument(help: ArgumentHelp(text("Name of the setting.", "设置的名称。"))) var key: String?
            @OptionGroup var options: GlobalOptions
            func run() async throws {
                try await send(ConfigGetCommand(key: key)) { entries in
                    key == nil ? Console.table(entries.map(Config.describe)) : entries.first?.value
                }
            }
        }

        struct Set: FooSubcommand {
            static let configuration = CommandConfiguration(abstract: text("Change a setting.", "修改设置。"))
            @Argument(help: ArgumentHelp(text("Name of the setting.", "设置的名称。"))) var key: String
            @Argument(help: ArgumentHelp(text("New value.", "新的值。"))) var value: String
            @OptionGroup var options: GlobalOptions
            func run() async throws {
                try await send(ConfigSetCommand(key: key, value: value)) { _ in nil }
            }
        }

        struct Reset: FooSubcommand {
            static let configuration = CommandConfiguration(abstract: text("Restore the default.", "恢复默认值。"))
            @Argument(help: ArgumentHelp(text("Name of the setting.", "设置的名称。"))) var key: String
            @OptionGroup var options: GlobalOptions
            func run() async throws {
                try await send(ConfigSetCommand(key: key, value: nil)) { _ in nil }
            }
        }
    }

    struct Settings: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Open the settings window.", "打开设置窗口。"))
        @Argument(help: ArgumentHelp(text(
            "Page to show, such as shortcuts or permissions.",
            "要显示的页面，例如 shortcuts 或 permissions。",
        )))
        var page: String?
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(OpenSettingsCommand(page: page)) { _ in nil }
        }
    }

    struct Panel: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Open the panel of the menu bar icon.",
            "打开菜单栏图标的面板。",
        ))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(ShowPanelCommand()) { _ in nil }
        }
    }

    struct Status: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Show the version, permissions, recording state and what is open to you.",
            "显示版本、权限、录制状态和已开放的模块。",
        ))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(StatusCommand()) { status in
                let permissions = status.permissions.sorted { $0.key < $1.key }.map { [$0.key, $0.value ? "✓" : "✗"] }
                return Console.table([
                    ["Foo", status.version], ["pid", String(status.processID)], [
                        "recording",
                        status.recording.state.rawValue,
                    ],
                    ["modules", status.modules.map(\.rawValue).joined(separator: " ")],
                ] + permissions)
            }
        }
    }
}
