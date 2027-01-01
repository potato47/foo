import FooCore
import FooUI
import Foundation
import Observation

/// What the view of a file can do for the keyboard and the toolbar.
protocol PreviewViewer: AnyObject {
    /// Returns whether it knows the action.
    func perform(_ action: PreviewAction) -> Bool
}

/// The files of one window and which of them is shown.
@Observable
final class PreviewSession {
    struct Row: Identifiable, Equatable {
        let entry: FileEntry
        let depth: Int
        let isExpanded: Bool
        var id: URL {
            entry.url
        }
    }

    private(set) var roots: [FileEntry] = []
    private(set) var current: FileEntry
    /// Nil until the start of the file has been read.
    private(set) var kind: FileKind?
    /// Changes when the file does.
    private(set) var version = 0
    private var children: [URL: [FileEntry]] = [:]
    private var expanded: Set<URL> = []

    var showsSidebar = false {
        didSet { if showsSidebar, !oldValue { Task { await loadSiblings() } } }
    }

    /// Below the content, such as the size of an image.
    var details: [String] = []
    /// Set while an image is shown. 1 is the actual size.
    var zoom: Double?
    /// The speed of video and sound.
    var speed: Float = 1
    /// Shows Markdown as it is written.
    var showsSource = false

    @ObservationIgnored weak var viewer: (any PreviewViewer)?
    /// Reading the folder of a single file may make macOS ask the user, so it
    /// waits until somebody wants to see the other files.
    @ObservationIgnored private var needsSiblings = false
    @ObservationIgnored private var siblingFolder: URL?
    @ObservationIgnored private var detection: Task<Void, Never>?

    init(_ urls: [URL]) {
        current = FileEntry(urls[0])
        open(urls)
    }

    // MARK: Files

    /// Replaces everything in the window.
    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        roots = urls.map(FileEntry.init)
        children = [:]
        expanded = []
        siblingFolder = nil
        needsSiblings = roots.count == 1 && !roots[0].isFolder
        showsSidebar = !needsSiblings
        if roots.count == 1, roots[0].isFolder { expand(roots[0].url) }
        select(roots[0])
    }

    func select(_ entry: FileEntry) {
        if entry != current || kind == nil { show(entry) }
    }

    /// Selects a file that a folder shows.
    func enter(_ entry: FileEntry) {
        if current.isFolder { expand(current.url) }
        select(entry)
    }

    private func show(_ entry: FileEntry) {
        current = entry
        kind = nil
        details = []
        zoom = nil
        showsSource = false
        version += 1
        detection?.cancel()
        detection = Task {
            let kind = await Self.kind(of: entry.url)
            if !Task.isCancelled { self.kind = kind }
        }
    }

    @concurrent private nonisolated static func kind(of url: URL) async -> FileKind {
        FileKind(of: url)
    }

    /// The list as it is on screen.
    var rows: [Row] {
        var rows: [Row] = []
        func add(_ entries: [FileEntry], depth: Int) {
            for entry in entries {
                let isExpanded = entry.isFolder && expanded.contains(entry.url)
                rows.append(Row(entry: entry, depth: depth, isExpanded: isExpanded))
                if isExpanded { add(children[entry.url] ?? [], depth: depth + 1) }
            }
        }
        add(roots, depth: 0)
        return rows
    }

    func row(_ url: URL) -> Row? {
        rows.first { $0.id == url }
    }

    /// The place of the current file. Unknown while the other files are.
    var position: (index: Int, count: Int)? {
        guard !needsSiblings else { return nil }
        let files = rows.filter { !$0.entry.isFolder }
        return files.firstIndex { $0.id == current.url }.map { ($0 + 1, files.count) }
    }

    /// Shows the next file, and after the last one the first.
    func step(by offset: Int) async {
        await loadSiblings()
        let rows = rows
        let files = rows.indices.filter { !rows[$0].entry.isFolder }
        guard !files.isEmpty else { return }
        let here = rows.firstIndex { $0.id == current.url } ?? 0
        let next = offset > 0
            ? files.first { $0 > here } ?? files[0]
            : files.last { $0 < here } ?? files[files.count - 1]
        select(rows[next].entry)
    }

    func toggle(_ url: URL) {
        if expanded.contains(url) { collapse(url) } else { expand(url) }
    }

    func collapse(_ url: URL) {
        expanded.remove(url)
    }

    func expand(_ url: URL) {
        guard expanded.insert(url).inserted else { return }
        Task { await load(url) }
    }

    private func load(_ folder: URL) async {
        do {
            children[folder] = try await FolderListing.entries(of: folder)
        } catch {
            expanded.remove(folder)
            Toast.showError(error.localizedDescription)
        }
    }

    func loadSiblings() async {
        guard needsSiblings else { return }
        needsSiblings = false
        let file = current
        let folder = file.url.deletingLastPathComponent().plain
        do {
            let files = try await FolderListing.entries(of: folder).filter { !$0.isFolder }
            guard current == file else { return }
            siblingFolder = folder
            // It may be hidden.
            roots = files.contains { $0.url == file.url } ? files : [file] + files
        } catch {
            Toast.showError(error.localizedDescription)
        }
    }

    /// Files may have changed while another app was in front.
    func refresh() async {
        for folder in children.keys {
            if let entries = try? await FolderListing.entries(of: folder) { children[folder] = entries }
        }
        if let siblingFolder, let entries = try? await FolderListing.entries(of: siblingFolder) {
            let files = entries.filter { !$0.isFolder }
            roots = files.contains { $0.url == current.url } ? files : [current] + files
        }
        let latest = FileEntry(current.url)
        guard latest != current else { return }
        // A folder shows its new content by itself.
        if latest.isFolder { current = latest } else { show(latest) }
    }

    func entries(of folder: URL) -> [FileEntry]? {
        children[folder]
    }

    /// For the view of a folder that is not expanded.
    func loadEntries(of folder: URL) async {
        guard children[folder] == nil else { return }
        await load(folder)
    }

    /// Whether another request for these files should come back to this window.
    func matches(_ urls: [URL]) -> Bool {
        let paths = urls.map { $0.plain.resolvingSymlinksInPath() }
        if paths.count == 1, !roots.contains(where: \.isFolder) || roots.count == 1 {
            return current.url.resolvingSymlinksInPath() == paths[0]
                || (roots.count == 1 && roots[0].url.resolvingSymlinksInPath() == paths[0])
        }
        return roots.map { $0.url.resolvingSymlinksInPath() } == paths
    }

    // MARK: Keyboard

    /// Returns whether the action did something.
    func perform(_ action: PreviewAction) -> Bool {
        if viewer?.perform(action) == true { return true }
        switch action {
        case let .step(offset):
            if current.isFolder, let row = row(current.url), row.isExpanded != (offset > 0) {
                toggle(current.url)
            } else {
                Task { await step(by: offset) }
            }
        case let .file(offset): Task { await step(by: offset) }
        default: return false
        }
        return true
    }

    /// Stops what is playing, because the window closes.
    func close() {
        detection?.cancel()
        _ = viewer?.perform(.stop)
    }
}
