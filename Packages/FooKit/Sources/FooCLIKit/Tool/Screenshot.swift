import ArgumentParser
import FooProtocol
import Foundation

struct Screenshot: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("Take screenshots, read text and pick colors.", "截图、识别文字和取色。"),
        discussion: text(
            """
            Without --output, --copy, --pin or --ocr an image is saved to the folder from the settings.

              foo tool screenshot area --copy
              foo tool screenshot screen -o - | magick - -resize 50% small.png
              foo tool screenshot area --rect 0,0,800,600 -o ~/Desktop/corner.png
              foo tool screenshot ocr receipt.png
            """,
            """
            不带 --output、--copy、--pin、--ocr 时，图片保存到设置中的文件夹。

              foo tool screenshot area --copy
              foo tool screenshot screen -o - | magick - -resize 50% small.png
              foo tool screenshot area --rect 0,0,800,600 -o ~/Desktop/corner.png
              foo tool screenshot ocr receipt.png
            """,
        ),
        subcommands: [
            Area.self, Window.self, Screen.self, Scroll.self, OCR.self, PickColor.self, Pin.self,
            Windows<ScreenshotAPI>.self, Displays<ScreenshotAPI>.self, History<ScreenshotAPI>.self,
        ],
    )

    // MARK: Images

    struct ImageOptions: ParsableArguments {
        @Option(help: ArgumentHelp(text("Seconds to wait first.", "延时秒数。")))
        var delay: Double = 0

        @Option(
            name: .shortAndLong,
            help: ArgumentHelp(text("Output file, or - for standard output.", "输出文件，- 表示标准输出。")),
        )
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

        func validate() throws {
            if !(0 ... 3600).contains(delay) { throw ValidationError(text(
                "--delay must be between 0 and 3600.",
                "--delay 必须在 0 到 3600 之间。",
            )) }
        }
    }

    struct Area: CaptureSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Capture an area.", "截取区域。"))

        @Option(help: ArgumentHelp(
            text(
                "Area in points from the top left of the main display. No selection is shown.",
                "区域，以主显示器左上角为原点，单位为点。指定后不再框选。",
            ),
            valueName: "x,y,w,h",
        ))
        var rect: String?

        @OptionGroup var image: ImageOptions
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await capture(rect.map { try .area(Arguments.rect($0)) } ?? .selectArea)
        }
    }

    struct Window: CaptureSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Capture a window.", "截取窗口。"))

        @Option(help: ArgumentHelp(
            text("Window number from `foo tool screenshot windows`.", "窗口编号，见 `foo tool screenshot windows`。"),
            valueName: "id",
        ))
        var window: UInt32?

        @OptionGroup var image: ImageOptions
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await capture(window.map { .window($0) } ?? .selectWindow)
        }
    }

    struct Screen: CaptureSubcommand {
        static let configuration = CommandConfiguration(abstract: text("Capture a display.", "截取整个屏幕。"))

        @Option(help: ArgumentHelp(
            text("Display number from `foo tool screenshot displays`.", "显示器编号，见 `foo tool screenshot displays`。"),
            valueName: "id",
        ))
        var display: UInt32?

        @OptionGroup var image: ImageOptions
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await capture(.screen(display))
        }
    }

    struct Scroll: CaptureSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Capture content that is longer than the screen.",
            "滚动截取长内容。",
        ))

        @Option(help: ArgumentHelp(
            text(
                "Area in points from the top left of the main display. No selection is shown.",
                "区域，以主显示器左上角为原点，单位为点。指定后不再框选。",
            ),
            valueName: "x,y,w,h",
        ))
        var rect: String?

        @OptionGroup var image: ImageOptions
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await capture(.scroll(rect.map(Arguments.rect)))
        }
    }

    // MARK: Text, colors, pinned images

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
            let path = try isStandardInput ? Paths.standardInput().path(percentEncoded: false) : file
                .map(Paths.absolute)
            defer { if isStandardInput, let path { try? FileManager.default.removeItem(atPath: path) } }
            try await send(RecognizeTextCommand(path: path)) { $0.combined }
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

    struct Pin: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Pin an image above all windows.",
            "把图片贴在所有窗口上方。",
        ))

        @Argument(help: ArgumentHelp(text("Image to pin.", "要贴的图片。")), completion: .file())
        var file: String

        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await send(PinCommand(path: Paths.absolute(file))) { _ in nil }
        }
    }
}

/// A command that takes a screenshot. They differ only in what they capture.
protocol CaptureSubcommand: FooSubcommand {
    var image: Screenshot.ImageOptions { get }
}

extension CaptureSubcommand {
    func validate() throws {
        if image.output == "-", options.json || image.ocr {
            throw ValidationError(text(
                "-o - cannot be combined with --json or --ocr.",
                "-o - 不能与 --json 或 --ocr 同时使用。",
            ))
        }
    }

    func capture(_ target: CaptureCommand.Target) async throws {
        var command = CaptureCommand(target: target)
        command.delay = image.delay
        command.format = image.format
        command.copies = image.copy
        command.pins = image.pin
        command.recognizesText = image.ocr
        command.annotates = image.annotate
        command.showsCursor = image.cursor
        command.includesShadow = image.shadow

        guard image.output == "-" else {
            command.output = image.output.map(Paths.absolute)
            try await send(command) { image.ocr ? $0.text : $0.path }
            return
        }
        let file = FileManager.default.temporaryDirectory
            .appending(path: "foo-\(UUID().uuidString).\((image.format ?? .png).fileExtension)")
        defer { try? FileManager.default.removeItem(at: file) }
        command.output = file.path(percentEncoded: false)
        command.isTransient = true
        try await send(command) { _ in nil }
        try FileHandle.standardOutput.write(contentsOf: Data(contentsOf: file))
    }
}
