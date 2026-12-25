import ArgumentParser
import FooProtocol
import Foundation

public struct FooCLI: AsyncParsableCommand {
    static let commands = CommandList(
        .init(Capture.self, .capture), .init(Record.self, .record), .init(Export.self, .export),
        .init(OCR.self, .ocr), .init(Pin.self, .pin), .init(PickColor.self, .color),
        .init(Search.self, .search, .open), .init(UI.self, .ui), .init(AI.self, .ai),
        .init(Plugin.self),
        .init(List.self, .list),
        .init(History.self, .history), .init(Config.self, .readConfig, .writeConfig),
        .init(Panel.self, .panel), .init(Settings.self, .settings), .init(Status.self),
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
                What you may do depends on the token in the environment variable FOO_TOKEN.
                """,
                """
                结果写到标准输出，提示写到标准错误。
                退出码：0 成功，1 失败，3 用户取消，4 缺少系统权限，5 无法连接 App，6 未获授权，64 参数错误。
                可用的命令取决于环境变量 FOO_TOKEN 中的 token。
                """,
            ) + commands.note,
            version: AppLocator.version,
            subcommands: commands.visible,
        )
    }

    public init() {}

    /// Like `main`, but the help shows only what the caller may do.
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
            CommandList.$allowed.withValue(showsList ? CommandList.allowedScopes() : nil) { exit(withError: error) }
        }
    }
}

// MARK: - capture

extension ImageFormat: ExpressibleByArgument {}

struct Capture: FooSubcommand {
    static let configuration = CommandConfiguration(
        abstract: text("Take a screenshot.", "截图。"),
        discussion: text(
            """
            Without --output, --copy, --pin or --ocr the image is saved to the folder from the settings.

              foo capture area --copy
              foo capture screen -o - | magick - -resize 50% small.png
              foo capture area --rect 0,0,800,600 -o ~/Desktop/corner.png
            """,
            """
            不带 --output、--copy、--pin、--ocr 时，保存到设置中的文件夹。

              foo capture area --copy
              foo capture screen -o - | magick - -resize 50% small.png
              foo capture area --rect 0,0,800,600 -o ~/Desktop/corner.png
            """,
        ),
    )

    enum Target: String, ExpressibleByArgument, CaseIterable { case area, window, screen, scroll }

    @Argument(help: ArgumentHelp(text("What to capture.", "截取的内容。")))
    var target: Target

    @Option(help: ArgumentHelp(
        text(
            "Area in points from the top left of the main display. No selection is shown.",
            "区域，以主显示器左上角为原点，单位为点。指定后不再框选。",
        ),
        valueName: "x,y,w,h",
    ))
    var rect: String?

    @Option(help: ArgumentHelp(
        text("Window number from `foo list windows`.", "窗口编号，见 `foo list windows`。"),
        valueName: "id",
    ))
    var window: UInt32?

    @Option(help: ArgumentHelp(
        text("Display number from `foo list displays`.", "显示器编号，见 `foo list displays`。"),
        valueName: "id",
    ))
    var display: UInt32?

    @Option(help: ArgumentHelp(text("Seconds to wait first.", "延时秒数。")))
    var delay: Double = 0

    @Option(name: .shortAndLong, help: ArgumentHelp(text("Output file, or - for standard output.", "输出文件，- 表示标准输出。")))
    var output: String?

    @Option(help: ArgumentHelp(text("Image format. Taken from the file extension by default.", "图片格式，默认取自扩展名。")))
    var format: ImageFormat?

    @Flag(help: ArgumentHelp(text("Copy to the clipboard.", "拷贝到剪贴板。")))
    var copy = false

    @Flag(help: ArgumentHelp(text("Pin to the screen.", "贴到屏幕上。")))
    var pin = false

    @Flag(help: ArgumentHelp(text("Recognize text and print it.", "识别文字并输出。")))
    var ocr = false

    @Flag(help: ArgumentHelp(text("Annotate before saving.", "保存前先标注。")))
    var annotate = false

    @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Include the pointer.", "包含鼠标指针。")))
    var cursor: Bool?

    @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Include the window shadow.", "包含窗口阴影。")))
    var shadow: Bool?

    @OptionGroup var options: GlobalOptions

    func validate() throws {
        if rect != nil, target != .area, target != .scroll { throw ValidationError(text(
            "--rect works only with area and scroll.",
            "--rect 只能用于 area 和 scroll。",
        )) }
        if window != nil, target != .window { throw ValidationError(text(
            "--window works only with window.",
            "--window 只能用于 window。",
        )) }
        if display != nil, target != .screen { throw ValidationError(text(
            "--display works only with screen.",
            "--display 只能用于 screen。",
        )) }
        if output == "-", options.json || ocr {
            throw ValidationError(text(
                "-o - cannot be combined with --json or --ocr.",
                "-o - 不能与 --json 或 --ocr 同时使用。",
            ))
        }
        if !(0 ... 3600).contains(delay) { throw ValidationError(text(
            "--delay must be between 0 and 3600.",
            "--delay 必须在 0 到 3600 之间。",
        )) }
    }

    private func remoteTarget() throws -> CaptureCommand.Target {
        switch target {
        case .area:
            guard let rect else { return .selectArea }
            return try .area(Arguments.rect(rect))
        case .window: return window.map { .window($0) } ?? .selectWindow
        case .screen: return .screen(display)
        case .scroll: return try .scroll(rect.map(Arguments.rect))
        }
    }

    func run() async throws {
        var command = try CaptureCommand(target: remoteTarget())
        command.delay = delay
        command.format = format
        command.copies = copy
        command.pins = pin
        command.recognizesText = ocr
        command.annotates = annotate
        command.showsCursor = cursor
        command.includesShadow = shadow

        guard output == "-" else {
            command.output = output.map(Paths.absolute)
            try await send(command) { ocr ? $0.text : $0.path }
            return
        }
        let file = FileManager.default.temporaryDirectory
            .appending(path: "foo-\(UUID().uuidString).\((format ?? .png).fileExtension)")
        defer { try? FileManager.default.removeItem(at: file) }
        command.output = file.path(percentEncoded: false)
        command.isTransient = true
        try await send(command) { _ in nil }
        try FileHandle.standardOutput.write(contentsOf: Data(contentsOf: file))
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

// MARK: - record

struct Record: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("Record the screen.", "录制屏幕。"),
        subcommands: [Start.self, Pause.self, Resume.self, Stop.self, Discard.self, Status.self],
    )

    struct Start: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Start a recording.", "开始录制。"),
            discussion: text(
                "Returns when the recording runs. With --duration it returns when the file is finished.",
                "录制开始后立即返回。使用 --duration 时，等文件完成后才返回。",
            ),
        )

        enum Target: String, ExpressibleByArgument, CaseIterable { case area, window, screen }

        @Argument(help: ArgumentHelp(text("What to record.", "录制的内容。")))
        var target: Target = .screen

        @Option(help: ArgumentHelp(
            text("Area in points from the top left of the main display.", "区域，以主显示器左上角为原点，单位为点。"),
            valueName: "x,y,w,h",
        ))
        var rect: String?

        @Option(help: ArgumentHelp(
            text("Window number from `foo list windows`.", "窗口编号，见 `foo list windows`。"),
            valueName: "id",
        ))
        var window: UInt32?

        @Option(help: ArgumentHelp(
            text("Display number from `foo list displays`.", "显示器编号，见 `foo list displays`。"),
            valueName: "id",
        ))
        var display: UInt32?

        @Option(help: ArgumentHelp(text("Frames per second.", "每秒帧数。")))
        var fps: Int?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Record the microphone.", "录制麦克风。")))
        var mic: Bool?

        @Option(help: ArgumentHelp(
            text("Microphone from `foo list microphones`.", "麦克风标识，见 `foo list microphones`。"),
            valueName: "id",
        ))
        var micID: String?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Record system audio.", "录制系统声音。")))
        var systemAudio: Bool?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Show pressed shortcuts.", "显示按下的快捷键。")))
        var keys: Bool?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Highlight clicks.", "高亮鼠标点击。")))
        var clicks: Bool?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Show the pointer.", "显示鼠标指针。")))
        var cursor: Bool?

        @Option(help: ArgumentHelp(text("Stop after this many seconds.", "录制指定秒数后停止。")))
        var duration: Double?

        @Option(name: .shortAndLong, help: ArgumentHelp(text("Output file, mp4 or mov.", "输出文件，mp4 或 mov。")))
        var output: String?

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if rect != nil, target != .area { throw ValidationError(text(
                "--rect works only with area.",
                "--rect 只能用于 area。",
            )) }
            if window != nil, target != .window { throw ValidationError(text(
                "--window works only with window.",
                "--window 只能用于 window。",
            )) }
            if display != nil, target != .screen { throw ValidationError(text(
                "--display works only with screen.",
                "--display 只能用于 screen。",
            )) }
            if let output, !["mp4", "m4v", "mov"].contains((output as NSString).pathExtension.lowercased()) {
                throw ValidationError(text(
                    "Recordings can be saved as mp4 or mov. Use `foo export` for GIF.",
                    "录屏只能保存为 mp4 或 mov。GIF 请使用 `foo export`。",
                ))
            }
            if let duration, duration <= 0 { throw ValidationError(text(
                "--duration must be positive.",
                "--duration 必须大于 0。",
            )) }
        }

        func run() async throws {
            let target: RecordStartCommand.Target = switch target {
            case .area: try rect.map { try .area(Arguments.rect($0)) } ?? .selectArea
            case .window: window.map { .window($0) } ?? .selectWindow
            case .screen: .screen(display)
            }
            var command = RecordStartCommand(target: target)
            command.output = output.map(Paths.absolute)
            command.duration = duration
            command.framesPerSecond = fps
            command.capturesMicrophone = mic ?? (micID == nil ? nil : true)
            command.microphoneID = micID
            command.capturesSystemAudio = systemAudio
            command.showsKeystrokes = keys
            command.showsClicks = clicks
            command.showsCursor = cursor
            try await send(command) { response in
                if response.path == nil { Console.note(text(
                    "Recording. Stop with `foo record stop`.",
                    "正在录制。使用 `foo record stop` 停止。",
                )) }
                return response.path
            }
        }
    }

    struct Pause: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Pause the recording.", "暂停录制。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordControlCommand(action: .pause)) { _ in nil }
        }
    }

    struct Resume: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Resume the recording.", "继续录制。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordControlCommand(action: .resume)) { _ in nil }
        }
    }

    struct Stop: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Stop and print the file.", "停止录制并输出文件路径。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordControlCommand(action: .stop)) { $0.path }
        }
    }

    struct Discard: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Stop without keeping the recording.",
            "停止并丢弃录制。",
        ))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordControlCommand(action: .discard)) { _ in nil }
        }
    }

    struct Status: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Show the state of the recording.", "显示录制状态。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordControlCommand(action: .status)) {
                "\($0.state.rawValue)  \(String(format: "%.1f", $0.duration))s"
            }
        }
    }
}

// MARK: - export

struct Export: FooSubcommand {
    static let configuration = CommandConfiguration(
        abstract: text("Trim a video or convert it to mp4, mov or GIF.", "裁剪视频，或转换为 mp4、mov、GIF。"),
        discussion: "  foo export demo.mp4 demo.gif --from 2 --to 8 --fps 15 --width 640",
    )

    @Argument(help: ArgumentHelp(text("Video to read.", "输入视频。")), completion: .file(extensions: ["mp4", "mov", "m4v"]))
    var input: String

    @Argument(
        help: ArgumentHelp(text("File to write. The extension selects the format.", "输出文件，由扩展名决定格式。")),
        completion: .file(),
    )
    var output: String

    @Option(help: ArgumentHelp(text("Start in seconds.", "开始时间（秒）。")))
    var from: Double?

    @Option(help: ArgumentHelp(text("End in seconds.", "结束时间（秒）。")))
    var to: Double?

    @Option(help: ArgumentHelp(text("Frames per second.", "每秒帧数。")))
    var fps: Int?

    @Option(help: ArgumentHelp(text("Width in pixels.", "宽度（像素）。")))
    var width: Int?

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        var command = ExportCommand(input: Paths.absolute(input), output: Paths.absolute(output))
        command.start = from
        command.end = to
        command.framesPerSecond = fps
        command.width = width
        try await send(command) { $0.path }
    }
}

// MARK: - ocr, pin, color

struct OCR: FooSubcommand {
    static let configuration = CommandConfiguration(
        commandName: "ocr",
        abstract: text("Recognize text, QR codes and barcodes.", "识别文字、二维码和条形码。"),
    )

    @Argument(
        help: ArgumentHelp(text(
            "Image, or - for standard input. Select an area when omitted.",
            "图片，- 表示标准输入。省略时框选屏幕区域。",
        )),
        completion: .file(),
    )
    var file: String?

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        let isStandardInput = file == "-"
        let path = try isStandardInput ? Paths.standardInput().path(percentEncoded: false) : file.map(Paths.absolute)
        defer { if isStandardInput, let path { try? FileManager.default.removeItem(atPath: path) } }
        try await send(RecognizeTextCommand(path: path)) { $0.combined }
    }
}

struct Pin: FooSubcommand {
    static let configuration = CommandConfiguration(abstract: text("Pin an image above all windows.", "把图片贴在所有窗口上方。"))

    @Argument(help: ArgumentHelp(text("Image to pin.", "要贴的图片。")), completion: .file())
    var file: String

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        try await send(PinCommand(path: Paths.absolute(file))) { _ in nil }
    }
}

struct PickColor: FooSubcommand {
    static let configuration = CommandConfiguration(
        commandName: "color",
        abstract: text("Pick a color from the screen.", "从屏幕取色。"),
        discussion: text("The color is also copied. --json prints every format.", "颜色会同时拷贝到剪贴板。--json 会输出所有格式。"),
    )

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        try await send(PickColorCommand()) { $0.value }
    }
}

// MARK: - list, history

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("List windows, displays or microphones.", "列出窗口、显示器或麦克风。"),
        subcommands: [Windows.self, Displays.self, Microphones.self],
    )

    struct Windows: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Windows on screen, front to back.",
            "屏幕上的窗口，从前到后。",
        ))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(ListWindowsCommand()) { windows in
                Console.table(windows.map { [String($0.id), $0.app, $0.frame.description, $0.title] })
            }
        }
    }

    struct Displays: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Connected displays.", "已连接的显示器。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(ListDisplaysCommand()) { displays in
                Console.table(displays.map {
                    [String($0.id), $0.name, $0.frame.description, "@\(Int($0.scale))x"]
                })
            }
        }
    }

    struct Microphones: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Available microphones.", "可用的麦克风。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(ListMicrophonesCommand()) { microphones in
                Console.table(microphones.map { [$0.id, $0.name + ($0.isDefault ? " *" : "")] })
            }
        }
    }
}

struct Search: FooSubcommand {
    static let configuration = CommandConfiguration(
        abstract: text("Find and open apps and commands.", "查找并打开应用和指令。"),
        discussion: text(
            """
            Without a query, the search field opens.

              foo search safari
              foo search calc --open
            """,
            """
            不带关键词时打开搜索框。

              foo search weixin
              foo search jsq --open
            """,
        ),
    )

    @Argument(help: ArgumentHelp(text("Part of a name, pinyin or initials.", "名称的一部分、拼音或首字母。")))
    var query: String?

    @Flag(help: ArgumentHelp(text("Open the best match.", "打开最匹配的一项。")))
    var open = false

    @Option(help: ArgumentHelp(text("How many to show.", "显示的数量。")))
    var limit = 8

    @OptionGroup var options: GlobalOptions

    func validate() throws {
        if let query, !query.contains(where: { $0.isLetter || $0.isNumber }) {
            throw ValidationError(text("The query needs a letter or digit.", "关键词需要包含文字或数字。"))
        }
        if open, query == nil {
            throw ValidationError(text("--open needs a query.", "--open 需要关键词。"))
        }
        if limit < 1 { throw ValidationError(text("--limit must be at least 1.", "--limit 至少为 1。")) }
    }

    func run() async throws {
        try await send(SearchCommand(query: query, limit: limit, opens: open)) { matches in
            matches.isEmpty ? nil : Console.table(matches.map { [$0.title, $0.id] })
        }
    }
}

struct History: FooSubcommand {
    static let configuration = CommandConfiguration(abstract: text(
        "Show recent screenshots and recordings.",
        "显示最近的截图和录屏。",
    ))

    @Option(help: ArgumentHelp(text("How many to show.", "显示的数量。")))
    var limit = 20

    @OptionGroup var options: GlobalOptions

    func run() async throws {
        try await send(HistoryCommand(limit: limit)) { entries in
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

// MARK: - config, settings, status

struct Config: AsyncParsableCommand {
    static let commands = CommandList(
        .init(Get.self, .readConfig), .init(Set.self, .writeConfig), .init(Reset.self, .writeConfig),
    )

    static var configuration: CommandConfiguration {
        CommandConfiguration(
            abstract: text("Read and change settings.", "读取和修改设置。"),
            discussion: commands.note,
            subcommands: commands.visible,
        )
    }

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

struct Status: FooSubcommand {
    static let configuration = CommandConfiguration(abstract: text(
        "Show the version, permissions, recording state and what you may do.",
        "显示版本、权限、录制状态和可用的命令。",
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
                ["token", status.token ?? "-"],
                ["access", status.access.map(\.rawValue).joined(separator: " ")],
            ] + permissions)
        }
    }
}
