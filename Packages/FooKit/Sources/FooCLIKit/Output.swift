import ArgumentParser
import FooProtocol
import Foundation

struct GlobalOptions: ParsableArguments {
    @Flag(help: ArgumentHelp(text("Print the result as JSON.", "以 JSON 输出结果。")))
    var json = false
}

/// A subcommand that sends a request to the app.
protocol FooSubcommand: AsyncParsableCommand {
    var options: GlobalOptions { get }
}

extension FooSubcommand {
    /// Sends a request and prints the answer, as JSON or in words.
    @discardableResult
    func send<Command: RemoteCommand>(
        _ command: Command, print describe: (Command.Response) -> String?,
    ) async throws -> Command.Response {
        try await reportingErrors(asJSON: options.json) {
            let response = try await AppLocator.client().send(command)
            if options.json {
                try Console.printJSON(response)
            } else if let description = describe(response) {
                print(description)
            }
            return response
        }
    }
}

extension AsyncParsableCommand {
    /// Prints what goes wrong and ends with the exit status that belongs to it.
    func reportingErrors<Result>(
        asJSON isJSON: Bool, _ body: () async throws -> Result,
    ) async throws -> Result {
        do {
            return try await body()
        } catch let error as RemoteError {
            if isJSON {
                try Console.printJSON(ResponseEnvelope<Acknowledgement>(error: error))
            } else if error.code != .cancelled {
                Console.error(error.message)
            }
            throw ExitCode(error.exitStatus)
        } catch {
            Console.error(error.localizedDescription)
            throw ExitCode(RemoteError(.unavailable, "").exitStatus)
        }
    }
}

enum Console {
    static func printJSON(_ value: some Encodable) throws {
        try print(String(decoding: WireFormat.encoder(pretty: true).encode(value), as: UTF8.self))
    }

    static func error(_ message: String) {
        note("foo: \(message)")
    }

    /// Messages must not mix with results in a pipeline.
    static func note(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }

    /// Columns padded to the same width. Chinese characters take two cells.
    static func table(_ rows: [[String]]) -> String {
        lines(rows).joined(separator: "\n")
    }

    /// The same as `table`, one for each row.
    static func lines(_ rows: [[String]]) -> [String] {
        guard let columns = rows.map(\.count).max() else { return [] }
        let widths = (0 ..< columns).map { column in rows.map { $0.count > column ? width($0[column]) : 0 }.max() ?? 0 }
        return rows.map { row in
            row.enumerated().map { index, cell in
                index == row.count - 1 ? cell : cell + String(repeating: " ", count: widths[index] - width(cell) + 2)
            }.joined()
        }
    }

    private static func width(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1.properties.isEmojiPresentation || isWide($1.value) ? 2 : 1) }
    }

    private static func isWide(_ value: UInt32) -> Bool {
        (0x1100 ... 0x115F).contains(value) || (0x2E80 ... 0xA4CF).contains(value) || (0xAC00 ... 0xD7A3)
            .contains(value)
            || (0xF900 ... 0xFAFF).contains(value) || (0xFE30 ... 0xFE6F).contains(value) || (0xFF00 ... 0xFF60)
            .contains(value)
            || (0x20000 ... 0x3FFFD).contains(value)
    }
}

enum Paths {
    /// The app has another working directory, so it needs absolute paths.
    static func absolute(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(filePath: expanded, relativeTo: .currentDirectory()).standardizedFileURL.path(percentEncoded: false)
    }

    /// Copies standard input to a temporary file.
    static func standardInput() throws -> URL {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard !data.isEmpty else { throw ValidationError(text("Standard input is empty.", "标准输入为空。")) }
        let url = FileManager.default.temporaryDirectory.appending(path: "foo-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }
}
