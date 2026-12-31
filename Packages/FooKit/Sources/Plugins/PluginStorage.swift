import Foundation

/// The files that Foo keeps for a plugin.
nonisolated struct PluginStorage: Equatable {
    static let logLimit = 5_000_000

    /// Where the plugin keeps its own files.
    let data: URL
    /// Everything that its programs print for its author.
    let log: URL

    init(of id: String, in support: URL) {
        data = support.appending(path: "PluginData").appending(path: id, directoryHint: .isDirectory)
        log = support.appending(path: "PluginLogs").appending(path: "\(id).log")
    }

    /// Before a program starts.
    func prepare() throws {
        for folder in [data, log.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700],
            )
        }
        trimLog()
    }

    /// Programs append to the file, so they go on at the new end.
    func trimLog() {
        let path = log.path(percentEncoded: false)
        let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int
        if let size, size > Self.logLimit { truncate(path, 0) }
    }

    /// The last lines of what the programs have written.
    func logTail(lines: Int) throws -> String {
        let file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: log)
        } catch CocoaError.fileReadNoSuchFile {
            return ""
        }
        defer { try? file.close() }
        let limit: UInt64 = 1_000_000, size = try file.seekToEnd()
        try file.seek(toOffset: size > limit ? size - limit : 0)
        var text = try String(decoding: file.readToEnd() ?? Data(), as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }
}
