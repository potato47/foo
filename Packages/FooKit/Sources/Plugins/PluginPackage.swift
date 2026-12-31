import CryptoKit
import Darwin
import FooCore
import Foundation

/// The files of a plugin that Foo copies. Nobody changes them afterwards, so
/// that the plugin stays what the user has agreed to.
nonisolated enum PluginPackage {
    /// The Finder creates it whenever it likes.
    private static let finderFile = ".DS_Store"
    /// Of no use for a plugin, and often large.
    private static let leftOut: Set = [finderFile, ".git", "__MACOSX"]

    private enum Kind {
        case file(isExecutable: Bool), folder, link
    }

    /// Everything in a folder, in the same order everywhere. The paths are relative.
    private static func walk(
        _ folder: URL, without ignored: Set<String>, _ visit: (_ path: String, URL, Kind) throws -> Void,
    ) throws {
        func walk(_ folder: URL, _ prefix: String) throws {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            for name in names.sorted() where !ignored.contains(name) {
                let url = folder.appending(path: name, directoryHint: .notDirectory), path = prefix + name
                var info = stat()
                guard lstat(url.path(percentEncoded: false), &info) == 0 else { throw POSIXError(.EIO) }
                switch info.st_mode & S_IFMT {
                case S_IFREG: try visit(path, url, .file(isExecutable: info.st_mode & 0o100 != 0))
                case S_IFLNK: try visit(path, url, .link)
                case S_IFDIR:
                    try visit(path, url, .folder)
                    try walk(url, path + "/")
                default: throw POSIXError(.EFTYPE)
                }
            }
        }
        try walk(folder, "")
    }

    /// Changes with every name and every content. Fails for links to something
    /// outside. `asCopy` leaves out what `copy` does.
    @concurrent static func digest(of folder: URL, asCopy: Bool = false) async throws -> String {
        guard let root = realPath(folder) else { throw POSIXError(.ENOENT) }
        var links: [String] = []
        var hash = SHA256()
        func add(_ kind: String, _ path: String, _ content: String) {
            // The lengths keep one list of files from looking like another one.
            hash.update(data: Data("\(kind) \(path.utf8.count) \(path) \(content.utf8.count) \(content)\n".utf8))
        }
        try walk(folder, without: asCopy ? leftOut : [finderFile]) { path, url, kind in
            try Task.checkCancellation()
            switch kind {
            case .folder: add("folder", path, "")
            case let .file(isExecutable):
                let content = try Data(contentsOf: url, options: .mappedIfSafe)
                add(isExecutable ? "program" : "file", path, SHA256.hash(data: content).description)
            case .link:
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))
                // What it leads to counts, not what the text looks like.
                guard !target.hasPrefix("/"), let real = realPath(url), real.hasPrefix(root + "/") else {
                    links.append(path)
                    return
                }
                add("link", path, target)
            }
        }
        if let link = links.first {
            throw await FooError.invalid(tr("“\(link)” is a link to something outside of the plugin."))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func realPath(_ url: URL) -> String? {
        guard let path = realpath(url.path(percentEncoded: false), nil) else { return nil }
        defer { free(path) }
        return String(cString: path)
    }

    /// `target` must not exist yet.
    @concurrent static func copy(_ folder: URL, to target: URL) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        try walk(folder, without: leftOut) { path, url, kind in
            try Task.checkCancellation()
            let place = target.appending(path: path)
            if case .folder = kind {
                try manager.createDirectory(at: place, withIntermediateDirectories: false)
            } else {
                try manager.copyItem(at: url, to: place)
            }
        }
    }

    /// Without a lock, some programs would leave files beside their own, such as
    /// `__pycache__`, and the plugin would no longer be the same.
    static func setLocked(_ isLocked: Bool, _ folder: URL) throws {
        func set(_ url: URL, _ mode: mode_t) throws {
            guard chmod(url.path(percentEncoded: false), mode) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        }
        // Before what is inside, which could not be reached otherwise.
        if !isLocked { try set(folder, 0o755) }
        try walk(folder, without: []) { _, url, kind in
            switch kind {
            case .folder: try set(url, 0o755)
            case let .file(isExecutable): try set(url, (isExecutable ? 0o555 : 0o444) | (isLocked ? 0 : 0o200))
            case .link: break
            }
        }
        guard isLocked else { return }
        try walk(folder, without: []) { _, url, kind in
            if case .folder = kind { try set(url, 0o555) }
        }
        try set(folder, 0o555)
    }

    /// Moves a locked folder. macOS wants to write to it for this.
    static func move(_ folder: URL, to target: URL) throws {
        let isLocked = access(folder.path(percentEncoded: false), W_OK) != 0
        if isLocked { chmod(folder.path(percentEncoded: false), 0o755) }
        try FileManager.default.moveItem(at: folder, to: target)
        if isLocked { chmod(target.path(percentEncoded: false), 0o555) }
    }

    static func remove(_ folder: URL) throws {
        try setLocked(false, folder)
        try FileManager.default.removeItem(at: folder)
    }

    /// The folder with `plugin.json` in an unpacked archive. Many archives
    /// contain one folder with everything, for example those of GitHub.
    static func root(in unpacked: URL) throws -> URL {
        let manager = FileManager.default
        func hasManifest(_ folder: URL) -> Bool {
            manager.fileExists(atPath: folder.appending(path: "plugin.json").path(percentEncoded: false))
        }
        if hasManifest(unpacked) { return unpacked }
        let inside = try manager.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { !leftOut.contains($0.lastPathComponent) }
        if inside.count == 1, try inside[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            return inside[0]
        }
        return unpacked
    }
}
