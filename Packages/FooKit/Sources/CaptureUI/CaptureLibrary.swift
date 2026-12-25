import AppKit
import CaptureEngine
import FooCore
import FooProtocol
import Observation
import OSLog

/// A screenshot or recording in the history.
public nonisolated struct CaptureItem: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case screenshot, recording }

    public let id: UUID
    public let kind: Kind
    public let url: URL
    public let date: Date
    public let width: Int
    public let height: Int
    public let duration: Double?
    /// Foo owns the file and may delete it. Files the user saved are never deleted.
    public let isTemporary: Bool

    public var entry: HistoryEntry {
        HistoryEntry(
            path: url.path(percentEncoded: false), date: date,
            width: width, height: height, duration: duration,
        )
    }
}

/// Remembers recent captures.
@Observable
public final class CaptureLibrary {
    public static let shared = CaptureLibrary(folder: AppIdentity.current.supportDirectory.appending(path: "History"))

    /// Newest first.
    public private(set) var items: [CaptureItem] = []

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let thumbnails = NSCache<NSURL, NSImage>()
    @ObservationIgnored private let logger = Logger(category: "library")

    private var indexURL: URL {
        folder.appending(path: "index.json")
    }

    public init(folder: URL) {
        self.folder = folder
        thumbnails.countLimit = 100
        guard let data = try? Data(contentsOf: indexURL) else { return }
        do {
            items = try WireFormat.decoder().decode([CaptureItem].self, from: data)
        } catch {
            logger.error("History is unreadable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Where a capture goes that the user has not saved.
    public func temporaryURL(name: String, fileExtension: String) throws -> URL {
        let files = folder.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        return FileNaming.availableURL(in: files, name: name, fileExtension: fileExtension)
    }

    @discardableResult
    public func add(
        kind: CaptureItem.Kind, url: URL, width: Int, height: Int, duration: Double? = nil, isTemporary: Bool,
    ) -> CaptureItem {
        let item = CaptureItem(
            id: UUID(), kind: kind, url: url, date: .now, width: width, height: height,
            duration: duration, isTemporary: isTemporary,
        )
        // Saving over an existing file replaces its entry.
        items.removeAll { $0.url == url }
        thumbnails.removeObject(forKey: url as NSURL)
        items.insert(item, at: 0)
        prune()
        save()
        return item
    }

    /// Removes an entry. Only temporary files are deleted with it.
    public func remove(_ item: CaptureItem) {
        items.removeAll { $0.id == item.id }
        discardFile(of: item)
        save()
    }

    public func clear() {
        items.forEach(discardFile)
        items = []
        save()
    }

    /// Applies the limits from the settings and forgets files that are gone.
    public func prune(now: Date = .now) {
        let settings = SettingsStore.shared
        let oldest = now.addingTimeInterval(-Double(settings[.historyDays]) * 86400)
        let limit = settings[.historyLimit]
        var kept: [CaptureItem] = []
        for item in items {
            let exists = FileManager.default.fileExists(atPath: item.url.path(percentEncoded: false))
            if exists, item.date >= oldest, kept.count < limit {
                kept.append(item)
            } else {
                discardFile(of: item)
            }
        }
        if kept != items {
            items = kept
            save()
        }
    }

    private func discardFile(of item: CaptureItem) {
        guard item.isTemporary else { return }
        // Never trust the index alone when deleting.
        let files = folder.appending(path: "Files").standardizedFileURL.pathComponents
        guard item.url.standardizedFileURL.pathComponents.starts(with: files) else { return }
        try? FileManager.default.removeItem(at: item.url)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try WireFormat.encoder().encode(items).write(to: indexURL, options: .atomic)
        } catch {
            logger.error("Cannot save history: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func thumbnail(for item: CaptureItem, maximumSize: Int = 320) async -> NSImage? {
        if let cached = thumbnails.object(forKey: item.url as NSURL) { return cached }
        let url = item.url
        let image: CGImage? = switch item.kind {
        case .screenshot: await Task.detached { ImageFile.thumbnail(of: url, maximumSize: maximumSize) }.value
        case .recording: await VideoFile.posterImage(of: url, maximumSize: CGFloat(maximumSize))
        }
        guard let image else { return nil }
        let result = NSImage(cgImage: image, size: CGSize(width: image.width / 2, height: image.height / 2))
        thumbnails.setObject(result, forKey: url as NSURL)
        return result
    }
}

public extension SettingKey where Value == Int {
    static var historyLimit: Self {
        .init("history.limit", default: 200, in: 1 ... 2000)
    }

    static var historyDays: Self {
        .init("history.days", default: 30, in: 1 ... 3650)
    }
}
