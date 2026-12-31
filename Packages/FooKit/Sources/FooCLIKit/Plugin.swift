import ArgumentParser
import FooProtocol
import Foundation

/// The plugins of the user.
///
/// Always shown, because everybody may read how to write one.
struct Plugin: AsyncParsableCommand {
    static let commands = CommandList(
        .init(List.self, .plugin), .init(Call.self, .plugin), .init(Run.self, .plugin),
        .init(Search.self, .plugin), .init(Install.self, .plugin), .init(Update.self, .plugin),
        .init(Uninstall.self, .plugin), .init(Status.self, .plugin), .init(Restart.self, .plugin),
        .init(Log.self, .plugin), .init(Guide.self), .init(Types.self), .init(Try.self),
    )

    static var configuration: CommandConfiguration {
        CommandConfiguration(
            abstract: text("Call, install and write plugins.", "调用、安装和编写插件。"),
            discussion: text(
                """
                Only the user can turn a plugin on, or add a source of plugins, in Foo › Settings › Plugins.
                To write a plugin, begin with `foo plugin guide`.

                  foo plugin list
                  foo plugin list counter
                  foo plugin call counter add '{"by": 2}'
                  foo plugin run counter open
                  foo plugin search timer
                  foo plugin install timer
                """,
                """
                插件只能由用户在 Foo ›“设置”›“插件”中启用，插件源也只能在那里添加。
                编写插件请先阅读 `foo plugin guide`。

                  foo plugin list
                  foo plugin list counter
                  foo plugin call counter add '{"by": 2}'
                  foo plugin run counter open
                  foo plugin search timer
                  foo plugin install timer
                """,
            ) + commands.note,
            subcommands: commands.visible,
        )
    }

    struct List: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text(
                "List the plugins that are turned on, or show how to use one.", "列出已启用的插件，或显示一个插件的用法。",
            ),
            discussion: text(
                """
                With a plugin, each line begins with `call` or `run`, the command of `foo plugin` that uses it. The \
                arguments of an interface follow. --json always prints everything.

                  foo plugin list
                  foo plugin list counter
                """,
                """
                指定插件时，每行以 `call` 或 `run` 开头，对应 `foo plugin` 中使用它的命令，接口的参数列在下方。\
                --json 总是输出全部内容。

                  foo plugin list
                  foo plugin list counter
                """,
            ),
        )
        @Argument(help: ArgumentHelp(text("Show how to use this plugin.", "显示这个插件的用法。")))
        var plugin: String?
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginListCommand(plugin: plugin)) { plugins in
                if plugin != nil {
                    let usage = plugins.map(Self.usage(of:)).joined()
                    if usage.isEmpty { Console.note(text(
                        "The plugin offers no interfaces or commands.", "这个插件没有提供接口或指令。",
                    )) }
                    return usage.isEmpty ? nil : usage
                }
                Console.note(plugins.isEmpty
                    ? text(
                        "No plugin is turned on. See Foo › Settings › Plugins.",
                        "没有启用的插件，见 Foo ›“设置”›“插件”。",
                    )
                    : text(
                        "`foo plugin list <plugin>` shows how to use one.",
                        "用 `foo plugin list <插件>` 查看一个插件的用法。",
                    ))
                return plugins.isEmpty ? nil : Self.overview(plugins)
            }
        }

        /// A line for each plugin.
        static func overview(_ plugins: [PluginInfo]) -> String {
            Console.table(plugins.map { plugin in
                [plugin.id, [plugin.name, plugin.description].compactMap(\.self).joined(separator: text(": ", "："))]
            })
        }

        /// A line for everything that the plugin offers, beginning with the command
        /// of `foo plugin` that uses it. The arguments of an interface follow.
        static func usage(of plugin: PluginInfo) -> String {
            let interfaces: [(row: [String], arguments: [PluginInfo.Argument])] = plugin.interfaces.map {
                (["call", plugin.id, $0.name, $0.description ?? ""], $0.arguments)
            }
            let entries = interfaces + plugin.commands.map { command in
                let title = command.description
                    .map { text("\(command.title): \($0)", "\(command.title)：\($0)") }
                return (["run", plugin.id, command.id, title ?? command.title], [])
            }
            // Below the name of the interface, a little further to the right.
            let indent = String(repeating: " ", count: 6 + plugin.id.count + 4)
            return zip(Console.lines(entries.map(\.row)), entries).flatMap { line, entry in
                [line] + Console.lines(entry.arguments.map(describe)).map { indent + $0 }
            }.joined(separator: "\n")
        }

        private static func describe(_ argument: PluginInfo.Argument) -> [String] {
            let notes = [
                argument.required ? text("required", "必填") : nil,
                argument.values?.map(\.description).joined(separator: " | "),
                argument.default.map { text("default \($0)", "默认 \($0)") },
            ].compactMap(\.self).joined(separator: text(", ", "，"))
            let details = switch (argument.description ?? "", notes) {
            case let (description, ""): description
            case let ("", notes): notes
            case let (description, notes): text("\(description) (\(notes))", "\(description)（\(notes)）")
            }
            return [argument.name, argument.type.rawValue] + (details.isEmpty ? [] : [details])
        }
    }

    struct Call: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Call an interface of a plugin and print its answer.", "调用插件的一个接口，并输出它的回答。"),
            discussion: text(
                "Exit status: 0 success, 1 the plugin failed, 6 not allowed, 64 the plugin does not accept the arguments.",
                "退出码：0 成功，1 插件出错，6 未开放，64 插件不接受这些参数。",
            ),
        )

        @Argument(help: ArgumentHelp(text("Plugin from `foo plugin list`.", "插件，见 `foo plugin list`。")))
        var plugin: String

        @Argument(help: ArgumentHelp(text(
            "Interface from `foo plugin list <plugin>`.", "接口，见 `foo plugin list <插件>`。",
        )))
        var interface: String

        @Argument(help: ArgumentHelp(text(
            "Arguments as JSON, or - for standard input.", "JSON 格式的参数，- 表示标准输入。",
        )))
        var arguments = "{}"

        @Option(help: ArgumentHelp(
            text("Give up after this many seconds.", "超过指定秒数后放弃。"), valueName: "seconds",
        ))
        var timeout: Double?

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if let timeout, !(timeout > 0 && timeout <= 86400) {
                throw ValidationError(text(
                    "--timeout must be more than 0 and at most 86400.",
                    "--timeout 必须大于 0，且不超过 86400。",
                ))
            }
            if arguments != "-" { _ = try Self.json(Data(arguments.utf8)) }
        }

        private static func json(_ data: Data) throws -> JSONValue {
            do {
                return try JSONDecoder().decode(JSONValue.self, from: data)
            } catch {
                throw ValidationError(text("The arguments are not valid JSON.", "参数不是有效的 JSON。"))
            }
        }

        func run() async throws {
            let arguments = try Self.json(
                arguments == "-" ? FileHandle.standardInput.readDataToEndOfFile() : Data(arguments.utf8),
            )
            let command = PluginCallCommand(
                plugin: plugin, interface: interface, arguments: arguments, timeout: timeout,
            )
            try await send(command) { answer in
                // Text appears as it is, and nothing at all for an empty answer.
                guard case let .string(text) = answer else { return answer.description }
                return text.isEmpty ? nil : text.hasSuffix("\n") ? String(text.dropLast()) : text
            }
        }
    }

    struct Run: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Run a command of a plugin and print its output.", "运行插件的一条指令，并输出它的结果。"),
            discussion: text(
                "The same commands as in the search of Foo. Interrupting this also ends the command.",
                "与 Foo 搜索中的指令相同。中断时，正在运行的指令也会结束。",
            ),
        )
        @Argument(help: ArgumentHelp(text("Plugin from `foo plugin list`.", "插件，见 `foo plugin list`。")))
        var plugin: String
        @Argument(help: ArgumentHelp(text(
            "Command from `foo plugin list <plugin>`.", "指令，见 `foo plugin list <插件>`。",
        )))
        var command: String
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginRunCommand(plugin: plugin, command: command)) { $0.output.isEmpty ? nil : $0.output }
        }
    }

    // MARK: Install

    struct Search: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Look for plugins to install.", "查找可以安装的插件。"),
            discussion: text(
                "In the sources from Foo › Settings › Plugins. “*” marks what is installed.",
                "在 Foo ›“设置”›“插件”中的各个源里查找，“*”表示已安装。",
            ),
        )
        @Argument(help: ArgumentHelp(text("Words from the name or the description.", "名称或说明中的文字。")))
        var words: [String] = []
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginSearchCommand(text: words.joined(separator: " "))) { plugins in
                if plugins.isEmpty { Console.note(text("No plugin was found.", "没有找到插件。")) }
                return plugins.isEmpty ? nil : Self.describe(plugins)
            }
        }

        static func describe(_ plugins: [PluginListing]) -> String {
            Console.table(plugins.map { plugin in
                [
                    plugin.id, (plugin.version ?? "-") + (plugin.installed == nil ? "" : "*"), plugin.source,
                    [plugin.name, plugin.description, plugin.problem].compactMap(\.self)
                        .joined(separator: text(": ", "：")),
                ]
            })
        }
    }

    struct Install: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Add a plugin to Foo.", "把插件添加到 Foo。"),
            discussion: text(
                """
                A name comes from a source, together with the plugins that it needs. Foo only links to a folder, so \
                that you can go on working on it, and copies a zip file. Whatever contains a slash or ends with .zip \
                is a path. Nothing runs before the user has turned it on in Foo › Settings › Plugins.

                  foo plugin install timer
                  foo plugin install ./timer
                  foo plugin install ./timer.zip
                  foo plugin install https://github.com/me/timer/archive/main.zip
                """,
                """
                写名称时从插件源安装，所需的插件会一并添加。写文件夹时 Foo 只链接到它，可以继续修改；写 zip 文件时复制其中的\
                内容。含有斜线或以 .zip 结尾的是路径。用户在 Foo ›“设置”›“插件”中启用后，插件才会运行。

                  foo plugin install timer
                  foo plugin install ./timer
                  foo plugin install ./timer.zip
                  foo plugin install https://github.com/me/timer/archive/main.zip
                """,
            ),
        )
        @Argument(help: ArgumentHelp(
            text(
                "Name from `foo plugin search`, folder, zip file or address.",
                "`foo plugin search` 中的名称、文件夹、zip 文件或网址。",
            ),
            valueName: "plugin",
        ))
        var place: String
        @Option(help: ArgumentHelp(text("Source, if several have the plugin.", "多个源都有这个插件时，指定其中一个。")))
        var source: String?
        @Option(help: ArgumentHelp(text("Version instead of the latest one.", "指定版本，默认为最新的。")))
        var version: String?
        @OptionGroup var options: GlobalOptions

        static func command(_ place: String, source: String?, version: String?) throws -> PluginInstallCommand {
            let isPath = place.contains("/") || place.hasPrefix(".") || place.lowercased().hasSuffix(".zip")
            guard isPath else { return PluginInstallCommand(plugin: place, source: source, version: version) }
            guard source == nil, version == nil else { throw ValidationError(text(
                "--source and --version are only for names.", "--source 和 --version 只能与名称一起使用。",
            )) }
            return place.contains("://") ? PluginInstallCommand(url: place)
                : PluginInstallCommand(path: Paths.absolute(place))
        }

        func validate() throws {
            _ = try Self.command(place, source: source, version: version)
        }

        func run() async throws {
            let command = try Self.command(place, source: source, version: version)
            let plugins = try await send(command) { Plugin.describe($0) }
            if !options.json, plugins.contains(where: { $0.state == .off || $0.state == .changed }) { Console.note(text(
                "Ask the user to turn it on in Foo › Settings › Plugins.",
                "请让用户在 Foo ›“设置”›“插件”中启用。",
            )) }
        }
    }

    struct Update: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Update plugins.", "更新插件。"),
            discussion: text(
                "Only those that are off. For the others, this opens the settings, where the user can update them.",
                "只更新未启用的插件。对已启用的插件，会打开设置窗口，由用户更新。",
            ),
        )
        @Argument(help: ArgumentHelp(text("Plugin, or all of them if left out.", "插件，省略时为全部。")))
        var plugin: String?
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            let answer = try await send(PluginUpdateCommand(plugin: plugin)) { answer in
                answer.updated.isEmpty ? nil : Plugin.describe(answer.updated)
            }
            guard !options.json else { return }
            if !answer.waiting.isEmpty {
                let names = answer.waiting.map { "\($0.id) \($0.update ?? "")" }.joined(separator: ", ")
                Console.note(text(
                    "Ask the user to update these in Foo › Settings › Plugins: \(names)",
                    "请让用户在 Foo ›“设置”›“插件”中更新：\(names)",
                ))
            } else if answer.updated.isEmpty {
                Console.note(text("There are no updates.", "没有可用的更新。"))
            }
        }
    }

    struct Uninstall: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Remove a plugin from Foo.", "从 Foo 中移除插件。"),
            discussion: text(
                "Its data stays. A folder that Foo only links to stays as well.",
                "插件的数据会保留。Foo 只是链接到的文件夹也会保留。",
            ),
        )
        @Argument(help: ArgumentHelp(text("Plugin from `foo plugin status`.", "插件，见 `foo plugin status`。")))
        var plugin: String
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginUninstallCommand(plugin: plugin)) { _ in nil }
        }
    }

    // MARK: For authors

    struct Guide: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: text("Explain how to write a plugin.", "说明如何编写插件。"),
            discussion: text("Also works while Foo is closed.", "不需要启动 Foo。"),
        )
        func run() {
            print(PluginGuide.text)
        }
    }

    /// What the app contains for plugins.
    private static func sdk(_ name: String) throws -> URL {
        guard let app = AppLocator.appURL else {
            throw RemoteError(.unavailable, text("Foo is not installed.", "没有安装 Foo。"))
        }
        return app.appending(path: "Contents/Resources/sdk/\(name)")
    }

    /// Programs that this process starts find the Bun of Foo first, like the
    /// plugins in Foo. The folder contains only the version that Foo needs.
    private static func preferOwnBun() {
        let folder = AppLocator.identity.runtimeDirectory
        let versions = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let bun = versions.first(where: { $0.lastPathComponent.hasPrefix("bun-") }) else { return }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        setenv("PATH", "\(bun.path(percentEncoded: false)):\(path)", 1)
    }

    struct Types: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: text("Print the types of the module “foo”.", "输出 foo 模块的类型。"),
            discussion: text(
                "Everything that a plugin can use. An editor finds it as foo.d.ts beside the program.",
                "包含插件可以使用的全部内容。保存为程序旁边的 foo.d.ts，编辑器即可识别。",
            ),
        )
        func run() async throws {
            try await reportingErrors(asJSON: false) {
                try FileHandle.standardOutput.write(contentsOf: Data(contentsOf: Plugin.sdk("foo/index.d.ts")))
            }
        }
    }

    struct Try: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: text("Run a plugin in the terminal, without Foo.", "不经过 Foo，在终端中运行插件。"),
            discussion: text(
                """
                Lists what the program registers, or uses one of its interfaces or commands. Its data is empty, and \
                nothing of Foo is available, such as `foo.ui`. Uses the Bun of Foo once it has been downloaded, or else \
                Bun or Node from the PATH.

                  foo plugin try ./counter
                  foo plugin try ./counter --call add '{"by": 2}'
                  foo plugin try ./counter --run open
                """,
                """
                列出程序注册的内容，或使用它的一个接口或指令。数据是空的，也不能使用 `foo.ui` 等 Foo 的功能。\
                Foo 下载过 Bun 时使用它，否则使用 PATH 中的 Bun 或 Node。

                  foo plugin try ./counter
                  foo plugin try ./counter --call add '{"by": 2}'
                  foo plugin try ./counter --run open
                """,
            ),
        )
        @Argument(help: ArgumentHelp(text("Folder with a plugin.json.", "包含 plugin.json 的文件夹。")))
        var folder: String
        @Argument(help: ArgumentHelp(text("Arguments for --call as JSON.", "--call 的参数，JSON 格式。")))
        var arguments = "{}"
        @Option(help: ArgumentHelp(text("Call this interface.", "调用这个接口。"), valueName: "interface"))
        var call: String?
        @Option(name: .customLong("run"), help: ArgumentHelp(
            text("Run this command.", "运行这条指令。"), valueName: "command",
        ))
        var command: String?

        func validate() throws {
            if call != nil, command != nil { throw ValidationError(text(
                "Use either --call or --run.", "--call 和 --run 只能使用一个。",
            )) }
        }

        func run() async throws {
            try await reportingErrors(asJSON: false) {
                let script = try Plugin.sdk("try.js").path(percentEncoded: false)
                // The program of the plugin gets its place in the terminal, also for ⌃C.
                let options = call.map { ["--call", $0, "--with", arguments] } ?? command.map { ["--run", $0] } ?? []
                let language = CLILanguage.isChinese ? ["--chinese"] : []
                Plugin.preferOwnBun()
                for runtime in ["bun", "node"] {
                    let words = [runtime, script, Paths.absolute(folder)] + options + language
                    let arguments = words.map { strdup($0) } + [nil]
                    // Returns only if it was not found.
                    execvp(runtime, arguments)
                    arguments.forEach { free($0) }
                }
                throw RemoteError(.failed, text(
                    "There is no Bun yet. Download it in Foo › Settings › Bun.",
                    "还没有 Bun。请在 Foo ›“设置”›“Bun”中下载。",
                ))
            }
        }
    }

    struct Status: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Show all plugins and what is wrong with them.", "显示所有插件的状态和问题。"),
            discussion: text(
                "The state is off, starting, running, failed, changed, incompatible or invalid.",
                "状态为 off（未启用）、starting（正在启动）、running（运行中）、failed（出错）、"
                    + "changed（内容已更改，需要重新启用）、"
                    + "incompatible（与 Foo 或所需的插件不兼容）或 invalid（plugin.json 有误）。",
            ),
        )
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginStatusCommand()) { $0.isEmpty ? nil : Plugin.describe($0) }
        }
    }

    struct Restart: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Read the files of the plugin again and restart it.", "重新读取插件的文件，并重新启动插件。"),
            discussion: text(
                "Returns when the plugin runs, or fails when it ends. Then see `foo plugin log`.",
                "插件运行后返回；启动失败时报告错误，详情见 `foo plugin log`。",
            ),
        )
        @Argument(help: ArgumentHelp(text("Plugin from `foo plugin status`.", "插件，见 `foo plugin status`。")))
        var plugin: String
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PluginRestartCommand(plugin: plugin)) { Plugin.describe([$0]) }
        }
    }

    struct Log: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Print what the plugin has written to its output.", "显示插件写到标准输出和标准错误的内容。",
        ))
        @Argument(help: ArgumentHelp(text("Plugin from `foo plugin status`.", "插件，见 `foo plugin status`。")))
        var plugin: String
        @Option(name: .shortAndLong, help: ArgumentHelp(text("Lines from the end.", "显示最后多少行。")))
        var lines = 100
        @OptionGroup var options: GlobalOptions

        func validate() throws {
            guard (1 ... 100_000).contains(lines) else { throw ValidationError(text(
                "--lines must be between 1 and 100000.",
                "--lines 必须在 1 到 100000 之间。",
            )) }
        }

        func run() async throws {
            try await send(PluginLogCommand(plugin: plugin, lines: lines)) { $0.text.isEmpty ? nil : $0.text }
        }
    }

    private static func describe(_ plugins: [PluginStatus]) -> String {
        Console.table(plugins.map { plugin in
            let update = plugin.update.map { text("Update: \($0)", "可更新到 \($0)") }
            return [plugin.id, plugin.state.rawValue, plugin.version ?? "-", plugin.source ?? plugin.folder]
                + [plugin.problem, update].compactMap(\.self)
        })
    }
}
