import FooCore
import FooProtocol
import Foundation
import Observation

/// Something the search field can open. Where it comes from does not matter to
/// the list, so other sources can be added.
struct LauncherItem: Identifiable {
    enum Icon: Equatable {
        case file(URL)
        case symbol(String)
    }

    let id: String
    let kind: SearchMatch.Kind
    let title: String
    /// Shown at the end of the row, such as the tool of a command.
    let detail: String
    let icon: Icon
    var shortcut: String?
    let texts: [SearchText]
    var lastUsed: Date?
    /// It goes back to a window that is already open.
    var hasOpenWindow = false
    let open: @MainActor () async throws -> Void

    var file: URL? {
        if case let .file(url) = icon { url } else { nil }
    }

    init(_ app: InstalledApp, detail: String, open: @escaping @MainActor () async throws -> Void) {
        id = app.url.path
        kind = .app
        title = app.name
        self.detail = detail
        icon = .file(app.url)
        texts = app.texts
        lastUsed = app.lastUsed
        self.open = open
    }

    init(
        command id: String, title: String, detail: String, symbol: String, shortcut: String? = nil,
        hasOpenWindow: Bool = false, open: @escaping @MainActor () async throws -> Void,
    ) {
        self.id = id
        kind = .command
        self.title = title
        self.detail = detail
        icon = .symbol(symbol)
        self.shortcut = shortcut
        self.hasOpenWindow = hasOpenWindow
        // The identifier makes the English words work in every language.
        texts = [title, id].map(Self.searchText)
        self.open = open
    }

    /// Commands are listed again each time the field opens. Reading pinyin is
    /// too slow for that, and their few names rarely change.
    private static var searchTexts: [String: SearchText] = [:]

    private static func searchText(_ name: String) -> SearchText {
        if let known = searchTexts[name] { return known }
        let text = SearchText(name)
        searchTexts[name] = text
        return text
    }
}

enum LauncherSearch {
    /// The best matches first. An empty query lists the open windows, and then
    /// what was used last.
    static func results(
        for query: String, in items: [LauncherItem], limit: Int, weight: (_ id: String) -> Double,
    ) -> [LauncherItem] {
        let characters = SearchText.query(query)
        let isEmpty = query.allSatisfy(\.isWhitespace)
        let ranked = items.enumerated().compactMap { position, item -> (
            item: LauncherItem,
            score: Double,
            position: Int,
        )? in
            let usage = weight(item.id)
            if isEmpty {
                if item.hasOpenWindow { return (item, .infinity, position) }
                return usage > 0 || item.lastUsed != nil ? (item, usage, position) : nil
            }
            let scores = item.texts.enumerated().compactMap { index, text in
                // The visible name counts a little more than other names.
                Matcher.score(characters, in: text).map { index == 0 ? $0 : $0 - 5 }
            }
            guard let best = scores.max() else { return nil }
            // Something opened often moves up by one kind of match, not more. An
            // open window counts the same, so that it does not hide better matches.
            return (item, best + (item.hasOpenWindow ? 5 : min(usage, 5)) * 3, position)
        }
        return ranked.sorted { first, second in
            if first.score != second.score { return first.score > second.score }
            let dates = (first.item.lastUsed ?? .distantPast, second.item.lastUsed ?? .distantPast)
            if dates.0 != dates.1 { return dates.0 > dates.1 }
            return first.position < second.position
        }.prefix(max(0, limit)).map(\.item)
    }
}

/// The state of the open search field.
@Observable
final class LauncherModel {
    static let limit = 8

    var query = "" {
        didSet { if query != oldValue { update(keepsSelection: false) } }
    }

    private(set) var results: [LauncherItem] = []
    var selection = 0
    /// The item below the pointer.
    var hovered: String?
    /// Shows the numbers for ⌘1 to ⌘8.
    var showsNumbers = false

    @ObservationIgnored var items: [LauncherItem] = [] {
        didSet { update(keepsSelection: true) }
    }

    @ObservationIgnored private let weight: (String) -> Double

    init(weight: @escaping (String) -> Double) {
        self.weight = weight
    }

    var selected: LauncherItem? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    /// Starts again with an empty field, because the panel is used many times.
    func reset(with items: [LauncherItem]) {
        query = ""
        showsNumbers = false
        hovered = nil
        self.items = items
        selection = 0
    }

    /// Moves through the list and continues at the other end.
    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + offset + results.count) % results.count
    }

    private func update(keepsSelection: Bool) {
        let previous = keepsSelection ? selected?.id : nil
        results = LauncherSearch.results(for: query, in: items, limit: Self.limit, weight: weight)
        selection = results.firstIndex { $0.id == previous } ?? 0
    }
}
