import Foundation

nonisolated struct FileEntry: Identifiable, Hashable {
    let url: URL
    let isFolder: Bool
    var modified: Date?
    var size: Int?

    var id: URL {
        url
    }

    var name: String {
        url.lastPathComponent
    }

    init(_ url: URL) {
        // The same file always has the same address, whether or not it ends with a slash.
        self.url = url.plain
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .fileSizeKey]
        let values = try? self.url.resolvingSymlinksInPath().resourceValues(forKeys: keys)
        isFolder = values?.isDirectory == true && values?.isPackage != true
        modified = values?.contentModificationDate
        size = isFolder ? nil : values?.fileSize
    }
}

nonisolated enum FolderListing {
    /// The visible files, folders first. macOS may ask the user before it answers.
    @concurrent static func entries(of folder: URL) async throws -> [FileEntry] {
        let path = folder.path(percentEncoded: false)
        return try FileManager.default.contentsOfDirectory(atPath: path)
            .filter { !$0.hasPrefix(".") }
            .map { folder.appending(path: $0, directoryHint: .notDirectory) }
            .filter { (try? $0.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true }
            .map(FileEntry.init)
            .sorted { first, second in
                if first.isFolder != second.isFolder { return first.isFolder }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
    }
}

nonisolated extension URL {
    var plain: URL {
        var path = standardizedFileURL.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return URL(filePath: path, directoryHint: .notDirectory)
    }

    var modificationDate: Date? {
        let path = resolvingSymlinksInPath().path(percentEncoded: false)
        return try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
}
