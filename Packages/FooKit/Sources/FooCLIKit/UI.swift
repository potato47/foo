import ArgumentParser
import FooProtocol
import Foundation

/// User interface for scripts and other apps. Each kind is a subcommand.
struct UI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ui",
        abstract: text("Show something to the user, or ask, from any program.", "从任何程序向用户显示提醒或提问。"),
        discussion: text(
            """
            Shows a panel above all windows and waits for the answer. Several questions appear one after another.
            Exit status: 0 answered, 1 no answer before --timeout, 3 cancelled.

              foo ui alert "The backup is finished"
              foo ui confirm "Deploy to production?" --button Deploy --destructive && ./deploy.sh
              name=$(foo ui input "Name of the branch")
              git branch --format='%(refname:short)' | foo ui choose "Switch to"
            """,
            """
            在所有窗口上方显示面板，并等待回答。多个问题会依次显示。
            退出码：0 已回答，1 超过 --timeout 仍未回答，3 用户取消。

              foo ui alert "备份已完成"
              foo ui confirm "部署到生产环境？" --button 部署 --destructive && ./deploy.sh
              name=$(foo ui input "分支名称")
              git branch --format='%(refname:short)' | foo ui choose "切换到"
            """,
        ),
        subcommands: [Alert.self, Confirm.self, Input.self, Choose.self],
    )

    struct QuestionOptions: ParsableArguments {
        @Argument(help: ArgumentHelp(text("The question.", "问题。")))
        var message: String

        @Option(help: ArgumentHelp(text("More text below the question.", "问题下方的说明。")))
        var detail: String?

        @Option(help: ArgumentHelp(
            text(
                "Give up after this many seconds. Waiting for other questions counts.",
                "超过指定秒数后放弃，包括等待其他问题的时间。",
            ),
            valueName: "seconds",
        ))
        var timeout: Double?

        func validate() throws {
            if message.allSatisfy(\.isWhitespace) {
                throw ValidationError(text("The question is empty.", "问题不能为空。"))
            }
            if let timeout, !(timeout > 0 && timeout <= 86400) {
                throw ValidationError(text(
                    "--timeout must be more than 0 and at most 86400.",
                    "--timeout 必须大于 0，且不超过 86400。",
                ))
            }
        }

        var question: Question {
            Question(message, detail: detail, source: Caller.info.name, timeout: timeout)
        }
    }

    // MARK: alert, confirm

    struct Alert: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Show a message and wait until it is closed.", "显示提醒，并等待用户关闭。"),
        )

        @OptionGroup var question: QuestionOptions

        @Option(help: ArgumentHelp(text("Title of the button.", "按钮的标题。"), valueName: "title"))
        var button: String?

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if let button, button.allSatisfy(\.isWhitespace) {
                throw ValidationError(text("A button needs a title.", "按钮需要标题。"))
            }
        }

        func run() async throws {
            var command = ConfirmCommand(question: question.question)
            command.buttons = [button].compactMap(\.self)
            command.canCancel = false
            try await send(command) { _ in nil }
        }
    }

    struct Confirm: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Ask for a confirmation.", "请用户确认。"),
            discussion: text(
                "Prints the title of the button that was pressed. Cancel prints nothing, and the exit status is 3.",
                "输出所按按钮的标题。取消时没有输出，退出码为 3。",
            ),
        )

        @OptionGroup var question: QuestionOptions

        @Option(name: .customLong("button"), help: ArgumentHelp(
            text("Title of a button, the main one first. Up to 4.", "按钮标题，主按钮在前，最多 4 个。"),
            valueName: "title",
        ))
        var buttons: [String] = []

        @Option(help: ArgumentHelp(text("Title of the cancel button.", "取消按钮的标题。"), valueName: "title"))
        var cancelButton: String?

        @Flag(help: ArgumentHelp(text(
            "The main button cannot be undone. Return then cancels.",
            "主按钮的操作无法撤销。此时按回车为取消。",
        )))
        var destructive = false

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            let titles = buttons + [cancelButton].compactMap(\.self)
            if titles.contains(where: { $0.allSatisfy(\.isWhitespace) }) {
                throw ValidationError(text("A button needs a title.", "按钮需要标题。"))
            }
            if Set(titles).count < titles.count {
                throw ValidationError(text("Two buttons have the same title.", "按钮的标题不能重复。"))
            }
            if buttons.count > 4 {
                throw ValidationError(text("There can be up to 4 buttons.", "最多 4 个按钮。"))
            }
        }

        func run() async throws {
            var command = ConfirmCommand(question: question.question)
            command.buttons = buttons
            command.cancelButton = cancelButton
            command.isDestructive = destructive
            try await send(command) { $0.button }
        }
    }

    // MARK: input

    struct Input: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Ask for text and print it.", "请用户输入文字并输出。"),
        )

        @OptionGroup var question: QuestionOptions

        @Option(name: .customLong("default"), help: ArgumentHelp(
            text("Text that is already in the field.", "预先填入的文字。"),
            valueName: "text",
        ))
        var initialText: String?

        @Option(help: ArgumentHelp(text("Hint in the empty field.", "输入框为空时的提示。"), valueName: "text"))
        var placeholder: String?

        @Flag(help: ArgumentHelp(text(
            "Allow several lines. Command-Return finishes.",
            "可输入多行，按 ⌘↩ 完成。",
        )))
        var multiline = false

        @Flag(help: ArgumentHelp(text("Hide the text, for passwords.", "隐藏输入的内容，用于密码。")))
        var secure = false

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if secure, multiline || initialText != nil {
                throw ValidationError(text(
                    "--secure cannot be combined with --multiline or --default.",
                    "--secure 不能与 --multiline 或 --default 同时使用。",
                ))
            }
        }

        func run() async throws {
            var command = InputCommand(question: question.question)
            command.style = secure ? .secure : multiline ? .multiline : .line
            command.text = initialText ?? ""
            command.placeholder = placeholder ?? ""
            try await send(command) { $0.text }
        }
    }

    // MARK: choose

    struct Choose: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Let the user choose from a list.", "请用户从列表中选择。"),
            discussion: text(
                "Prints one choice per line. Without choices, they are read from standard input, one per line.",
                "每行输出一个选中项。不带选项时，从标准输入读取，每行一个。",
            ),
        )

        @OptionGroup var question: QuestionOptions

        @Argument(help: ArgumentHelp(text("What the user can choose.", "供选择的内容。")))
        var choices: [String] = []

        @Option(help: ArgumentHelp(
            text("A choice that is selected at first. Repeat it with --multiple.", "预先选中的一项。配合 --multiple 可重复使用。"),
            valueName: "choice",
        ))
        var selected: [String] = []

        @Flag(help: ArgumentHelp(text(
            "Allow several choices. Command-Return finishes.",
            "可选择多项，按 ⌘↩ 完成。",
        )))
        var multiple = false

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if selected.count > 1, !multiple {
                throw ValidationError(text(
                    "Several --selected need --multiple.",
                    "使用多个 --selected 时需要 --multiple。",
                ))
            }
            if !choices.isEmpty { try checkSelected(in: choices) }
        }

        private func checkSelected(in choices: [String]) throws {
            if let unknown = selected.first(where: { !choices.contains($0) }) {
                throw ValidationError(text("“\(unknown)” is not one of the choices.", "选项中没有“\(unknown)”。"))
            }
        }

        func run() async throws {
            let choices = try choices.isEmpty ? Self.standardInput() : choices
            try checkSelected(in: choices)
            var command = ChooseCommand(question: question.question, choices: choices)
            command.selected = selected
            command.allowsMultiple = multiple
            try await send(command) { $0.values.isEmpty ? nil : $0.values.joined(separator: "\n") }
        }

        private static func standardInput() throws -> [String] {
            // Reading from a terminal would look as if nothing happened.
            let lines = isatty(STDIN_FILENO) == 1
                ? [] : self.lines(of: FileHandle.standardInput.readDataToEndOfFile())
            guard !lines.isEmpty else {
                throw ValidationError(text(
                    "Name the choices, or pass them to standard input, one per line.",
                    "请列出选项，或从标准输入传入，每行一个。",
                ))
            }
            return lines
        }

        static func lines(of data: Data) -> [String] {
            String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
                .filter { !$0.allSatisfy(\.isWhitespace) }
        }
    }
}
