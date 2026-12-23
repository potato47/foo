import CoreServices
import FooCore
import Foundation

/// An installed app.
nonisolated struct InstalledApp: Equatable {
    let url: URL
    /// The name the Finder shows, in the language of the system.
    let name: String
    /// Other names, such as "WeChat" for 微信 and "iCal" for Calendar.
    let aliases: [String]
    let lastUsed: Date?
    let texts: [SearchText]

    init(url: URL, name: String, aliases: [String] = [], lastUsed: Date? = nil) {
        self.url = url
        self.name = name
        self.aliases = aliases
        self.lastUsed = lastUsed
        self.texts = ([name] + aliases).map(SearchText.init)
    }

    /// Reads the names from Spotlight, or from the file where it has none.
    init(url: URL) {
        let item = MDItemCreateWithURL(nil, url as CFURL)
        func value<Value>(_ key: CFString) -> Value? {
            item.flatMap { MDItemCopyAttribute($0, key) } as? Value
        }
        let fileName = url.deletingPathExtension().lastPathComponent
        let displayName: String = value(kMDItemDisplayName) ?? FileManager.default.displayName(atPath: url.path)
        let name = Self.withoutExtension(displayName)
        let alternates: [String] = value("kMDItemAlternateNames" as CFString) ?? []
        var aliases: [String] = []
        for alias in [fileName] + alternates.map(Self.withoutExtension)
            where alias != name && !aliases.contains(alias) {
            aliases.append(alias)
        }
        self.init(url: url, name: name, aliases: aliases, lastUsed: value(kMDItemLastUsedDate))
    }

    private static func withoutExtension(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// The installed apps.
final class AppIndex {
    nonisolated static let folders = [
        "/Applications", "/System/Applications", "/System/Library/CoreServices/Applications",
        NSHomeDirectory() + "/Applications",
    ].map { URL(filePath: $0, directoryHint: .isDirectory) }
    nonisolated static let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")

    private(set) var apps: [InstalledApp] = []
    private var loading: Task<Void, Never>?
    private var lastFullLoad = Date.distantPast

    /// Looks for new and removed apps. Reading the names takes a moment, so
    /// known apps are read again only once an hour.
    func refresh() async {
        if let loading { return await loading.value }
        let isFull = lastFullLoad.timeIntervalSinceNow < -3600
        let known = isFull ? [:] : Dictionary(apps.map { ($0.url, $0) }) { first, _ in first }
        let task = Task {
            apps = await Task.detached(priority: .userInitiated) {
                (Self.scan(Self.folders) + [Self.finder]).map { known[$0] ?? InstalledApp(url: $0) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }.value
            if isFull { lastFullLoad = .now }
            loading = nil
        }
        loading = task
        await task.value
    }

    /// The apps in these folders and up to two levels below them.
    nonisolated static func scan(_ folders: [URL], depth: Int = 2) -> [URL] {
        folders.flatMap { folder -> [URL] in
            let contents = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey],
            )
            return (contents ?? []).flatMap { url -> [URL] in
                // Safari is marked as hidden, so only the name can decide.
                if url.lastPathComponent.hasPrefix(".") { return [] }
                if url.pathExtension == "app" { return [url] }
                guard depth > 0, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                    return []
                }
                return scan([url], depth: depth - 1)
            }
        }
    }
}
