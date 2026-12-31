import FooCore
import Foundation
import Observation

/// A place with plugins: the address of an `index.json`, or a folder of the user.
nonisolated struct MarketSource: Codable, Hashable, Identifiable {
    /// The one of Foo itself. Its plugins are in a repository of their own, and
    /// every release contains the whole index, like the feed with the updates of
    /// Foo. A website would depend on a domain that may expire.
    static let official = Self(id: "https://github.com/potato47/foo-plugins/releases/latest/download/index.json")

    /// An address, or an absolute path.
    let id: String
    var isEnabled = true

    var isFolder: Bool {
        id.hasPrefix("/")
    }

    var url: URL {
        isFolder ? URL(filePath: id, directoryHint: .isDirectory) : URL(string: id)!
    }
}

/// The sources of the user and what they offer.
///
/// Only the settings window adds one, because a source decides which code will
/// run. They are in the keychain, because any program can write to a file.
@Observable
final class MarketSources {
    struct Contents {
        var catalog: MarketCatalog?
        /// Why the last attempt has failed. The catalog of an earlier one stays.
        var problem: String?
        var isLoading = false
        var date: Date?
    }

    private(set) var all: [MarketSource] = [.official]
    private(set) var contents: [String: Contents] = [:]

    @ObservationIgnored private let saved: PluginSecrets<[MarketSource]>
    @ObservationIgnored private let foo: PluginVersion
    @ObservationIgnored private let schemes: Set<String>
    @ObservationIgnored private var loading: [String: Task<Void, Never>] = [:]

    /// `schemes` is only different in tests, which need no network.
    init(storage: any SecretStorage, foo: PluginVersion = .foo, schemes: Set<String> = ["https"]) {
        saved = PluginSecrets(storage, empty: [.official])
        self.foo = foo
        self.schemes = schemes
        load()
    }

    /// Again when the keychain was locked before.
    func load() {
        saved.load()
        if let value = saved.value, value != all { all = value }
    }

    var enabled: [MarketSource] {
        all.filter(\.isEnabled)
    }

    subscript(_ id: String) -> MarketSource? {
        all.first { $0.id == id }
    }

    func name(of source: MarketSource) -> String {
        contents[source.id]?.catalog?.name
            ?? (source == .official ? tr("Plugins of Foo") : source.isFolder
                ? source.url.lastPathComponent : source.url.host() ?? source.id)
    }

    func catalog(_ id: String) -> MarketCatalog? {
        contents[id]?.catalog
    }

    // MARK: Changes of the user

    /// An address or an absolute path. Reads it first, so that a mistake shows at once.
    @discardableResult func add(_ text: String) async throws -> MarketSource {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: MarketSource
        if text.hasPrefix("/") {
            source = MarketSource(id: URL(filePath: text).resolvingSymlinksInPath().path)
        } else {
            guard let url = URL(string: text), schemes.contains(url.scheme ?? ""), url.user() == nil,
                  url.scheme == "file" || url.host()?.isEmpty == false else {
                throw FooError.invalid(tr("“\(text)” is not an address with https."))
            }
            source = MarketSource(id: url.absoluteString)
        }
        guard self[source.id] == nil else { throw FooError.invalid(tr("This source has already been added.")) }
        let catalog = try await read(source)
        try change { $0.append(source) }
        contents[source.id] = Contents(catalog: catalog, date: .now)
        return source
    }

    func remove(_ source: MarketSource) throws {
        guard source.id != MarketSource.official.id else { return }
        try change { all in all.removeAll { $0.id == source.id } }
        contents[source.id] = nil
    }

    func setEnabled(_ isEnabled: Bool, _ source: MarketSource) throws {
        try change { all in
            for index in all.indices where all[index].id == source.id {
                all[index].isEnabled = isEnabled
            }
        }
        if !isEnabled { contents[source.id] = nil }
    }

    private func change(_ body: (inout [MarketSource]) -> Void) throws {
        try saved.change(body)
        all = saved.value ?? all
    }

    // MARK: Contents

    /// Reads all sources again. `age` leaves out those that were read less than
    /// this many seconds ago. Folders cost nothing, and change while the user works.
    func refresh(
        olderThan age: TimeInterval = 0, where isWanted: (MarketSource) -> Bool = { _ in true },
    ) async {
        load()
        let tasks = enabled.filter { source in
            guard isWanted(source) else { return false }
            guard !source.isFolder, let date = contents[source.id]?.date else { return true }
            return -date.timeIntervalSinceNow >= age
        }.map { refresh($0) }
        for task in tasks {
            await task.value
        }
    }

    /// Several callers share one attempt.
    @discardableResult func refresh(_ source: MarketSource) -> Task<Void, Never> {
        if let task = loading[source.id] { return task }
        contents[source.id, default: Contents()].isLoading = true
        let task = Task {
            let result: Result<MarketCatalog, any Error>
            do { result = try await .success(read(source)) } catch { result = .failure(error) }
            loading[source.id] = nil
            // The user may have removed it in the meantime.
            guard self[source.id]?.isEnabled == true, var contents = contents[source.id] else { return }
            contents.isLoading = false
            switch result {
            case let .success(catalog): (contents.catalog, contents.problem, contents.date) = (catalog, nil, .now)
            case let .failure(error): contents.problem = error.localizedDescription
            }
            self.contents[source.id] = contents
        }
        loading[source.id] = task
        return task
    }

    private func read(_ source: MarketSource) async throws -> MarketCatalog {
        if source.isFolder { return try MarketCatalog(folder: source.url, foo: foo) }
        let file = FileManager.default.temporaryDirectory.appending(path: "foo-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try await FileDownload(url: source.url, sha256: nil, maximumSize: MarketCatalog.maximumIndexSize)
            .fetch(to: file)
        return try MarketCatalog(index: Data(contentsOf: file), from: source.url, foo: foo, schemes: schemes)
    }
}
