import FooCore
import FooProtocol
import Foundation
import Observation

extension SettingKey where Value == Bool {
    static let checksPluginUpdates = SettingKey("plugins.checksForUpdates", default: true)
}

/// Brings together what is installed and what the sources offer.
@Observable
final class PluginMarket {
    let store: PluginStore
    let sources: MarketSources
    let installer: PluginInstaller
    @ObservationIgnored private var checks: Task<Void, Never>?

    init(store: PluginStore, sources: MarketSources) {
        self.store = store
        self.sources = sources
        installer = PluginInstaller(store: store)
    }

    var planner: MarketPlanner {
        MarketPlanner(
            installed: store.installed.compactMap(\.manifest), taken: store.taken, on: store.on,
            origins: store.taken.reduce(into: [:]) { $0[$1] = store.origin(of: $1) },
            catalogs: sources.contents.compactMapValues(\.catalog), foo: store.foo,
        )
    }

    /// The later versions of what is installed, by the id of the plugin.
    var updates: [String: MarketCatalog.Release] {
        let planner = planner
        return planner.taken.reduce(into: [:]) { $0[$1] = planner.update(for: $1) }
    }

    /// Looks for updates now and then. Asks only the sources of plugins that are
    /// installed, so that Foo stays silent for everybody else.
    func startChecking(_ settings: SettingsStore, every day: Duration = .seconds(24 * 60 * 60)) {
        checks = checks ?? Task { [weak self] in
            // The Mac may sleep in between, so this looks at the clock more often.
            while !Task.isCancelled {
                guard let self else { return }
                if settings[.checksPluginUpdates] { await check(olderThan: day / .seconds(1)) }
                try? await Task.sleep(for: day / 24)
            }
        }
    }

    func check(olderThan age: TimeInterval = 0) async {
        let used = Set(store.taken.compactMap { store.origin(of: $0)?.source })
        await sources.refresh(olderThan: age) { used.contains($0.id) }
    }

    /// What the user knows the origin by.
    func place(of origin: PluginOrigins.Origin) -> String {
        origin.source.flatMap { sources[$0] }.map(sources.name) ?? origin.source ?? origin.place
    }

    /// The files of a folder have changed, but not its version.
    func hasUnversionedChanges(_ id: String) async -> Bool {
        guard let origin = store.origin(of: id), let source = origin.source.flatMap({ sources[$0] }), source.isFolder,
              let release = sources.catalog(source.id)?[id]?.releases.first, release.version == origin.version,
              case let .folder(folder) = release.package else { return false }
        // As a copy of it would be.
        return await (try? PluginPackage.digest(of: folder, asCopy: true)) != origin.digest
    }

    enum Offer: Equatable {
        case install, update, installed
        /// Something else has this id.
        case elsewhere
        case unavailable(String)
    }

    /// What the user can do with a plugin of a source.
    func offer(_ plugin: MarketCatalog.Plugin, from source: MarketSource) -> Offer {
        if store.taken.contains(plugin.id) {
            guard store.origin(of: plugin.id)?.source == source.id else { return .elsewhere }
            return planner.update(for: plugin.id) == nil ? .installed : .update
        }
        if plugin.best(for: store.foo) != nil { return .install }
        let latest = plugin.releases.first { !$0.version.isPreview }
        // The details offer previews.
        return .unavailable(latest?.obstacle(in: store.foo)?.explanation ?? tr("There are only previews so far."))
    }

    // MARK: Command line

    /// The user begins without any, which is not the same as finding nothing.
    private var noSource: String? {
        sources.enabled.isEmpty
            ? tr("There is no source of plugins. Only the user can add one, in Foo › Settings › Plugins › Market.") :
            nil
    }

    /// What the sources offer, for `foo plugin search`.
    func search(_ text: String) throws -> [PluginListing] {
        if let noSource { throw FooError.failed(noSource) }
        return sources.enabled.flatMap { source -> [PluginListing] in
            (sources.catalog(source.id)?.plugins ?? []).filter { $0.matches(text) }.map { plugin in
                let best = plugin.best(for: store.foo)
                let latest = plugin.releases.first { !$0.version.isPreview } ?? plugin.releases[0]
                return PluginListing(
                    id: plugin.id, name: plugin.name, description: plugin.manifest?.description,
                    version: best?.version.description,
                    installed: store.taken.contains(plugin.id)
                        ? (store.manifest(plugin.id)?.version ?? store.origin(of: plugin.id)?.version)?
                        .description : nil,
                    problem: best == nil ? latest.obstacle(in: store.foo)?.explanation : nil,
                    source: sources.name(of: source),
                )
            }
        }
    }

    /// Why some of them cannot be read.
    func problems(of sources: [MarketSource]) -> [String] {
        sources.compactMap { source in
            self.sources.contents[source.id]?.problem.map { "\(self.sources.name(of: source)): \($0)" }
        }
    }

    /// Finds the source of a plugin. `name` is what a caller calls it.
    func source(of id: String, named name: String?) throws -> MarketSource {
        // Invalid like an unknown name, so that scripts see the same with and without sources.
        if let noSource { throw FooError.invalid(noSource) }
        let candidates = sources.enabled.filter { name == nil || $0.id == name || sources.name(of: $0) == name }
        if let name, candidates.isEmpty { throw FooError.invalid(tr("There is no source “\(name)”.")) }
        let found = candidates.filter { sources.catalog($0.id)?[id] != nil }
        guard let source = found.first else {
            let lines = [tr("No source has a plugin “\(id)”.")] + problems(of: candidates)
            throw FooError.invalid(lines.joined(separator: "\n"))
        }
        guard found.count == 1 else {
            let names = found.map { sources.name(of: $0) }.joined(separator: ", ")
            throw FooError.invalid(tr("Several sources have a plugin “\(id)”: \(names)"))
        }
        return source
    }
}

extension MarketCatalog.Plugin {
    func matches(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        let content = [id, name, manifest?.description ?? ""].joined(separator: "\n")
        return words.allSatisfy { content.localizedStandardContains($0) }
    }
}
