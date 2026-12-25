import ArgumentParser
import FooProtocol
import Foundation

/// AI models, with the accounts that the user has set up in Foo.
struct AI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ai",
        abstract: text("Use AI models with the accounts in Foo.", "通过 Foo 中的账户使用 AI 模型。"),
        discussion: text(
            """
            Accounts and the default model are in Foo › Settings › AI. Requests may cost money.

              foo ai ask "Explain QUIC in one sentence"
              git diff | foo ai ask "Write a commit message" --file -
              foo ai stream < request.json
            """,
            """
            账户和默认模型在 Foo ›“设置”›“AI”中设置，请求可能产生费用。

              foo ai ask "用一句话解释 QUIC"
              git diff | foo ai ask "写一条提交日志" --file -
              foo ai stream < request.json
            """,
        ),
        subcommands: [Ask.self, Stream.self, Models.self],
    )

    // MARK: ask

    enum Reasoning: String, ExpressibleByArgument, CaseIterable, Encodable {
        case off, minimal, low, medium, high, xhigh, max
    }

    struct Ask: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("Ask a model and print its answer.", "向模型提问，并输出回答。"),
            discussion: text(
                "The text appears while it is written. With --json, the whole message follows at the end, with its cost.",
                "回答边生成边输出。使用 --json 时，在结束后输出完整的消息，包括用量和费用。",
            ),
        )

        @Argument(help: ArgumentHelp(text("The question, or - for standard input.", "问题，- 表示标准输入。")))
        var question: String

        @Option(name: .shortAndLong, help: ArgumentHelp(
            text(
                "Send an image or a text file as well, or - for standard input. Can be repeated.",
                "同时发送图片或文本文件，- 表示标准输入。可重复使用。",
            ),
            valueName: "path",
        ))
        var file: [String] = []

        @Option(name: .shortAndLong, help: ArgumentHelp(
            text("Model from `foo ai models`.", "模型，见 `foo ai models`。"), valueName: "provider/model",
        ))
        var model: String?

        @Option(help: ArgumentHelp(text("Instructions for the model.", "给模型的系统提示词。")))
        var system: String?

        @Option(help: ArgumentHelp(text("How much the model thinks first.", "思考的强度。")))
        var reasoning: Reasoning?

        @Option(help: ArgumentHelp(
            text("Give up after this many seconds.", "超过指定秒数后放弃。"), valueName: "seconds",
        ))
        var timeout: Double?

        @OptionGroup var options: GlobalOptions

        func validate() throws {
            if ([question] + file).count(where: { $0 == "-" }) > 1 {
                throw ValidationError(text(
                    "Standard input can be used only once.", "标准输入只能使用一次。",
                ))
            }
            if question.allSatisfy(\.isWhitespace) {
                throw ValidationError(text("The question is empty.", "问题为空。"))
            }
            if let timeout, !(timeout > 0 && timeout <= 86400) {
                throw ValidationError(text(
                    "--timeout must be more than 0 and at most 86400.",
                    "--timeout 必须大于 0，且不超过 86400。",
                ))
            }
        }

        func run() async throws {
            let question = try question == "-" ? AIQuestion.string(AIQuestion.standardInput(), name: "-") : question
            let request = try AIQuestion(
                model: model, system: system, question: question,
                files: file.map { try AIQuestion.Part(file: $0) }, reasoning: reasoning, timeout: timeout,
            )
            var message: JSONValue?, endsLine = true
            let isJSON = options.json
            try await stream(request.json(), asJSON: isJSON) { event in
                switch try AIEvent(event) {
                case let .text(text) where !isJSON:
                    endsLine = text.hasSuffix("\n")
                    FileHandle.standardOutput.write(Data(text.utf8))
                case let .done(value): message = value
                default: break
                }
            } atEnd: {
                if !endsLine { FileHandle.standardOutput.write(Data("\n".utf8)) }
            }
            if isJSON {
                try Console.printJSON(message)
                return
            }
            if case let .object(message) = message, message["stopReason"] == .string("length") {
                Console.note(text(
                    "The answer is not complete, because it has reached the limit of the model.",
                    "回答不完整，已达到模型的长度上限。",
                ))
            }
        }
    }

    // MARK: stream

    /// Without `--json`, because the output is always JSON.
    struct Stream: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: text("Send a whole conversation and print events.", "发送完整的对话，并逐行输出事件。"),
            discussion: text(
                """
                Reads one JSON object from standard input:

                  {"model": "<provider>/<model>",
                   "context": {"systemPrompt": "…", "messages": [{"role": "user", "content": "…"}], "tools": [
                     {"name": "weather", "description": "…", "parameters": {"type": "object", "properties": {}}}]},
                   "options": {"reasoning": "low", "maxTokens": 1000}, "timeout": 60}

                “model”, “systemPrompt”, “tools”, “options” and “timeout” can be left out. The options are reasoning, maxTokens, \
                temperature, sessionId, toolChoice and cacheRetention.

                Prints one JSON object per line. Text is in “delta” of text_delta. The last one is done, with the \
                whole “message”, or error. When its “reason” is toolUse, run the tools, then send the conversation \
                again with that message and one {"role": "toolResult", "toolCallId": "…", "toolName": "…", \
                "content": "…"} for each call. “usage” has the tokens, the cache and the cost. The format is that of pi-ai: https://docs.earendil.com/pi/latest/ai
                """,
                """
                从标准输入读取一个 JSON 对象：

                  {"model": "<服务商>/<模型>",
                   "context": {"systemPrompt": "…", "messages": [{"role": "user", "content": "…"}], "tools": [
                     {"name": "weather", "description": "…", "parameters": {"type": "object", "properties": {}}}]},
                   "options": {"reasoning": "low", "maxTokens": 1000}, "timeout": 60}

                “model”“systemPrompt”“tools”“options”和“timeout”（秒）可以省略。可用的选项有 reasoning、maxTokens、temperature、\
                sessionId、toolChoice 和 cacheRetention。

                每行输出一个 JSON 对象，文字在 text_delta 的“delta”中。最后一个是 done（“message”为完整的消息）或 error。\
                “reason”为 toolUse 时，请执行其中的工具，再把这条消息和每个调用的 {"role": "toolResult", \
                "toolCallId": "…", "toolName": "…", "content": "…"} 加入对话，重新发送。\
                “usage”为 token、缓存和费用。\
                格式与 pi-ai 相同：https://docs.earendil.com/pi/latest/ai
                """,
            ),
        )

        func run() async throws {
            try await stream(AIQuestion.standardInput(), asJSON: false) { event in
                FileHandle.standardOutput.write(event + Data("\n".utf8))
            }
        }
    }

    // MARK: models

    struct Models: FooSubcommand {
        static let configuration = CommandConfiguration(
            abstract: text("List the models that can be used.", "列出可以使用的模型。"),
            discussion: text(
                "The default model has an asterisk. --json also has the longest answer, the levels of thinking and the prices.",
                "默认模型带有星号。--json 还包括最大输出、可用的思考深度和价格。",
            ),
        )
        @OptionGroup var options: GlobalOptions

        func run() async throws {
            try await send(AIModelsCommand()) { answer in
                if answer.models.isEmpty { Console.note(text(
                    "There is no account yet. Add one in Foo › Settings › AI.",
                    "还没有账户，请在 Foo ›“设置”›“AI”中添加。",
                )) }
                return answer.models.isEmpty ? nil : Console.table(answer.models.map { model in
                    [
                        model.id == answer.defaultModel ? "*" : " ", model.id, model.name,
                        model.contextWindow.map(AIModel.format(tokens:)) ?? "",
                        model.reasoning.contains { $0 != "off" } ? text("thinks", "思考") : "",
                        model.readsImages ? text("images", "图片") : "",
                    ]
                })
            }
        }
    }
}

private extension AsyncParsableCommand {
    /// `atEnd` runs before an error is printed as well.
    func stream(
        _ request: Data, asJSON isJSON: Bool,
        onEvent: (Data) throws -> Void, atEnd: () -> Void = {},
    ) async throws {
        // The app would only see a broken message.
        guard request.count < Frame.maximumLength * 3 / 4 else {
            throw ValidationError(text(
                "The request is too large. With all files, it may have about 12 MB.",
                "请求过大，连同所有文件不能超过约 12 MB。",
            ))
        }
        let command: AIStreamCommand
        do {
            command = try AIStreamCommand(json: request)
        } catch {
            throw ValidationError(text(
                "The request is not valid JSON, or “model” or “timeout” is wrong.",
                "请求不是有效的 JSON，或者“model”或“timeout”有误。",
            ))
        }
        try await reportingErrors(asJSON: isJSON) {
            defer { atEnd() }
            _ = try await AppLocator.client().send(command, onEvent: onEvent)
        }
    }
}

/// What `ask` needs from the events of pi-ai.
enum AIEvent: Equatable {
    case text(String)
    case done(JSONValue)
    case other

    init(_ json: Data) throws {
        struct Event: Decodable {
            let type: String
            let delta: String?
            let message: JSONValue?
        }
        let event = try JSONDecoder().decode(Event.self, from: json)
        self = switch (event.type, event.delta, event.message) {
        case let ("text_delta", delta?, _): .text(delta)
        case let ("done", _, message?): .done(message)
        default: .other
        }
    }
}

/// A question in the format of `foo ai stream`.
struct AIQuestion: Encodable {
    enum Part: Encodable, Equatable {
        case text(String)
        case image(Data, type: String)

        private enum CodingKeys: CodingKey { case type, text, data, mimeType }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case let .text(text):
                try container.encode("text", forKey: .type)
                try container.encode(text, forKey: .text)
            case let .image(data, type):
                try container.encode("image", forKey: .type)
                try container.encode(data.base64EncodedString(), forKey: .data)
                try container.encode(type, forKey: .mimeType)
            }
        }

        /// `-` is standard input.
        init(file: String) throws {
            guard file != "-" else {
                try self.init(AIQuestion.standardInput(), name: "-")
                return
            }
            let data: Data
            do {
                data = try Data(contentsOf: URL(filePath: Paths.absolute(file)))
            } catch {
                throw ValidationError(error.localizedDescription)
            }
            try self.init(data, name: (file as NSString).lastPathComponent)
        }

        /// The content decides, because standard input has no name.
        init(_ data: Data, name: String) throws {
            if let type = Self.imageType(of: data) {
                self = .image(data, type: type)
                return
            }
            let content = try AIQuestion.string(data, name: name)
            self = .text(name == "-" ? "<input>\n\(content)\n</input>" : "<file name=\"\(name)\">\n\(content)\n</file>")
        }

        /// The formats that models accept.
        private static func imageType(of data: Data) -> String? {
            let start = data.prefix(12)
            if start.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
            if start.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
            if start.starts(with: Data("GIF8".utf8)) { return "image/gif" }
            if start.starts(with: Data("RIFF".utf8)), start.suffix(4) == Data("WEBP".utf8) { return "image/webp" }
            return nil
        }
    }

    private struct Message: Encodable {
        let role = "user"
        let content: [Part]
    }

    private struct Context: Encodable {
        let systemPrompt: String?
        let messages: [Message]
    }

    private struct Options: Encodable {
        let reasoning: AI.Reasoning?
    }

    private let model: String?
    private let context: Context
    private let options: Options
    private let timeout: Double?

    init(
        model: String?, system: String?, question: String, files: [Part],
        reasoning: AI.Reasoning? = nil, timeout: Double? = nil,
    ) {
        self.model = model
        context = Context(systemPrompt: system, messages: [Message(content: files + [.text(question)])])
        options = Options(reasoning: reasoning)
        self.timeout = timeout
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        // Base64 contains many slashes.
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try encoder.encode(self)
    }

    static func standardInput() throws -> Data {
        // Reading from a terminal would look as if nothing happened.
        let data = isatty(STDIN_FILENO) == 1 ? Data() : FileHandle.standardInput.readDataToEndOfFile()
        guard !data.isEmpty else { throw ValidationError(text("Standard input is empty.", "标准输入为空。")) }
        return data
    }

    static func string(_ data: Data, name: String) throws -> String {
        guard let string = String(data: data, encoding: .utf8) else {
            throw ValidationError(text(
                "“\(name)” is neither text in UTF-8 nor a PNG, JPEG, GIF or WebP image.",
                "“\(name)”既不是 UTF-8 文本，也不是 PNG、JPEG、GIF 或 WebP 图片。",
            ))
        }
        return string
    }
}
