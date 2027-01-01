import ArgumentParser
import FooProtocol

struct Preview: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("Look at files and folders.", "查看文件和文件夹。"),
        subcommands: [Open.self],
    )

    struct Open: FooSubcommand {
        static let configuration = CommandConfiguration(abstract: text(
            "Show images, video, sound, code, documents or folders in a window.",
            "在窗口中显示图片、视频、音频、代码、文档或文件夹。",
        ))

        @Argument(
            help: ArgumentHelp(text("Files or folders. All of them share a window.", "文件或文件夹，共用一个窗口。")),
            completion: .file(),
        )
        var files: [String]

        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await send(OpenPreviewCommand(paths: files.map(Paths.absolute))) { _ in nil }
        }
    }
}
