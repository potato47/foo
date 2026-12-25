import ArgumentParser
import FooProtocol
import Foundation

struct Recording: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("Record the screen and convert videos.", "录制屏幕和转换视频。"),
        discussion: """
          foo tool recording start screen --duration 10
          foo tool recording export demo.mp4 demo.gif --from 2 --to 8 --fps 15 --width 640
        """,
        subcommands: [
            Start.self, Pause.self, Resume.self, Stop.self, Discard.self, Status.self, Export.self,
            Windows<RecordingAPI>.self, Displays<RecordingAPI>.self, Microphones.self, History<RecordingAPI>.self,
        ],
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
            text("Window number from `foo tool recording windows`.", "窗口编号，见 `foo tool recording windows`。"),
            valueName: "id",
        ))
        var window: UInt32?

        @Option(help: ArgumentHelp(
            text("Display number from `foo tool recording displays`.", "显示器编号，见 `foo tool recording displays`。"),
            valueName: "id",
        ))
        var display: UInt32?

        @Option(help: ArgumentHelp(text("Frames per second.", "每秒帧数。")))
        var fps: Int?

        @Flag(inversion: .prefixedNo, help: ArgumentHelp(text("Record the microphone.", "录制麦克风。")))
        var mic: Bool?

        @Option(help: ArgumentHelp(
            text("Microphone from `foo tool recording microphones`.", "麦克风标识，见 `foo tool recording microphones`。"),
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
                    "Recordings can be saved as mp4 or mov. Use `foo tool recording export` for GIF.",
                    "录屏只能保存为 mp4 或 mov。GIF 请使用 `foo tool recording export`。",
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
                    "Recording. Stop with `foo tool recording stop`.",
                    "正在录制。使用 `foo tool recording stop` 停止。",
                )) }
                return response.path
            }
        }
    }

    struct Pause: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Pause the recording.", "暂停录制。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(PauseRecordingCommand()) { _ in nil }
        }
    }

    struct Resume: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Resume the recording.", "继续录制。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(ResumeRecordingCommand()) { _ in nil }
        }
    }

    struct Stop: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Stop and print the file.", "停止录制并输出文件路径。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(StopRecordingCommand()) { $0.path }
        }
    }

    struct Discard: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Stop without keeping the recording.",
            "停止并丢弃录制。",
        ))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(DiscardRecordingCommand()) { _ in nil }
        }
    }

    struct Status: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Show the state of the recording.", "显示录制状态。"))
        @OptionGroup var options: GlobalOptions
        func run() async throws {
            try await send(RecordingStatusCommand()) {
                "\($0.state.rawValue)  \(String(format: "%.1f", $0.duration))s"
            }
        }
    }

    struct Export: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Trim a video or convert it to mp4, mov or GIF.", "裁剪视频，或转换为 mp4、mov、GIF。"),
        )

        @Argument(
            help: ArgumentHelp(text("Video to read.", "输入视频。")),
            completion: .file(extensions: ["mp4", "mov", "m4v"]),
        )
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
