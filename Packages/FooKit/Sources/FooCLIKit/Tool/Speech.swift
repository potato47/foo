import ArgumentParser
import FooProtocol
import Foundation

struct Speech: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: text("Read text aloud.", "朗读文本。"),
        subcommands: [Say.self, Stop.self, Voices.self],
    )

    struct Say: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Read a text aloud and wait until it ends.", "朗读文本，念完后返回。"),
            discussion: text(
                """
                Several texts are read one after another. Ctrl-C stops this one, and `foo tool speech stop` all of them.
                The voice and the speed are in Foo › Settings › Speech.

                  foo tool speech say "The build is finished"
                  foo tool speech say --no-wait "I need your help"
                """,
                """
                多段文本会依次朗读。按 Ctrl-C 停止这一段，`foo tool speech stop` 停止全部。
                音色和语速在 Foo ›“设置”›“朗读”中设置。

                  foo tool speech say "构建完成"
                  foo tool speech say --no-wait "需要你来确认"
                """,
            ),
        )

        @Argument(help: ArgumentHelp(
            text("The text, or - for standard input.", "文本，- 表示标准输入。"), valueName: "text",
        ))
        var content: String

        @Option(help: ArgumentHelp(
            text(
                "Voice from `foo tool speech voices`. Chosen for the language of the text if left out.",
                "音色，见 `foo tool speech voices`。省略时按文本的语言选择。",
            ),
            valueName: "id",
        ))
        var voice: String?

        @Option(help: ArgumentHelp(text("Speed from 0.5 to 2. 1 is normal.", "语速，0.5 到 2，1 为正常。")))
        var rate: Double?

        @Option(help: ArgumentHelp(text("Volume from 0 to 1.", "音量，0 到 1。")))
        var volume = 1.0

        @Flag(help: ArgumentHelp(text("Return at once.", "立即返回，不等念完。")))
        var noWait = false

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if let rate, !SpeakCommand.rates.contains(rate) {
                throw ValidationError(text("--rate must be from 0.5 to 2.", "--rate 必须在 0.5 到 2 之间。"))
            }
            if !SpeakCommand.volumes.contains(volume) {
                throw ValidationError(text("--volume must be from 0 to 1.", "--volume 必须在 0 到 1 之间。"))
            }
        }

        func run() async throws {
            var command = try SpeakCommand(text: content == "-" ? Self.standardInput() : content)
            (command.voice, command.rate, command.volume, command.waits) = (voice, rate, volume, !noWait)
            try await send(command) { _ in nil }
        }

        private static func standardInput() throws -> String {
            guard let content = try String(data: AIQuestion.standardInput(), encoding: .utf8) else {
                throw ValidationError(text("Standard input is not text in UTF-8.", "标准输入不是 UTF-8 文本。"))
            }
            return content
        }
    }

    struct Stop: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Stop reading, also what still waits.", "停止朗读，包括还在排队的。"),
        )
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await send(StopSpeakingCommand()) { _ in nil }
        }
    }

    struct Voices: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("List the voices on this Mac.", "列出这台 Mac 上的音色。"),
            discussion: text(
                "Better ones can be downloaded in System Settings › Accessibility › Spoken Content.",
                "更好的音色可在“系统设置”›“辅助功能”›“朗读内容”中下载。",
            ),
        )
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await send(VoicesCommand()) { voices in
                Console.table(voices.map { [$0.language, $0.name, $0.quality.rawValue, $0.id] })
            }
        }
    }
}
