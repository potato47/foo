import FooCore
import FooProtocol
import Foundation

/// What a source offers. An `index.json` from the network and a folder of the
/// user become the same, so that nothing else has to tell them apart.
struct MarketCatalog {
    enum Package: Equatable {
        case archive(URL, sha256: String, size: Int)
        /// Foo copies it.
        case folder(URL)
    }

    struct Release {
        let version: PluginVersion
        /// The version of Foo that it was made for.
        let foo: PluginVersion
        /// Nil when only another version of Foo understands it.
        let manifest: PluginManifest?
        let package: Package

        func obstacle(in foo: PluginVersion) -> PluginObstacle? {
            PluginCompatibility.obstacle(requiring: self.foo, foo: foo)
        }
    }

    struct Plugin: Identifiable {
        let id: String
        let homepage: URL?
        /// The latest one first. Never empty.
        let releases: [Release]

        init(id: String, homepage: URL?, releases: [Release]) throws {
            guard !releases.isEmpty else { throw FooError.invalid(tr("There is no version.")) }
            guard Set(releases.map(\.version)).count == releases.count else {
                throw FooError.invalid(tr("A version appears twice."))
            }
            self.id = id
            self.homepage = homepage
            self.releases = releases.sorted { $0.version > $1.version }
        }

        /// What describes the plugin best.
        var manifest: PluginManifest? {
            releases.first { !$0.version.isPreview && $0.manifest != nil }?.manifest
                ?? releases.lazy.compactMap(\.manifest).first
        }

        var name: String {
            manifest?.name ?? id
        }

        subscript(_ version: PluginVersion) -> Release? {
            releases.first { $0.version == version }
        }

        /// The latest release that works. Previews only for those who have asked for one.
        func best(
            for foo: PluginVersion, allowsPreviews: Bool = false,
            where isSuitable: (PluginVersion) -> Bool = { _ in true },
        ) -> Release? {
            releases.first {
                $0.manifest != nil && $0.obstacle(in: foo) == nil && (allowsPreviews || !$0.version.isPreview)
                    && isSuitable($0.version)
            }
        }
    }

    static let maximumIndexSize = 5_000_000
    static let maximumPackageSize = 100_000_000

    let name: String
    let plugins: [Plugin]
    /// What the author of a folder still has to repair.
    var problems: [String] = []

    init(name: String, plugins: [Plugin]) {
        (self.name, self.plugins) = (name, plugins)
    }

    subscript(_ id: String) -> Plugin? {
        plugins.first { $0.id == id }
    }

    // MARK: Network

    /// `address` is where the index comes from. Any mistake makes it unusable as
    /// a whole: whoever has generated it would not notice a missing plugin.
    /// `schemes` is only different in tests.
    init(index data: Data, from address: URL, foo: PluginVersion, schemes: Set<String> = ["https"]) throws {
        let file: Index
        do {
            file = try JSONDecoder().decode(Index.self, from: data)
        } catch let error as DecodingError {
            throw FooError.invalid(error.explanation(notJSON: tr("The index is not valid JSON.")))
        }
        guard file.format == 1 else { throw FooError.invalid(tr("The index needs a later version of Foo.")) }
        func link(_ text: String) throws -> URL {
            guard let url = URL(string: text, relativeTo: address)?.absoluteURL,
                  schemes.contains(url.scheme ?? "") else {
                throw FooError.invalid(tr("“\(text)” is not an address with https."))
            }
            return url
        }
        name = try file.name.notEmpty("name")
        plugins = try file.plugins.map { entry in
            do {
                let releases = try entry.versions.map { version in
                    guard version.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil else {
                        throw FooError.invalid(tr("“\("sha256")” has the wrong form."))
                    }
                    guard (1 ... Self.maximumPackageSize).contains(version.size) else {
                        throw FooError.invalid(tr("“\("size")” is not possible."))
                    }
                    return try Release(
                        manifest: WireFormat.encoder().encode(version.manifest), id: entry.id, foo: foo,
                        package: .archive(link(version.url), sha256: version.sha256, size: version.size),
                    )
                }
                return try Plugin(id: entry.id, homepage: entry.homepage.map(link), releases: releases)
            } catch {
                throw FooError.invalid(tr("“\(entry.id)” in the index: \(error.localizedDescription)"))
            }
        }
        guard Set(plugins.map(\.id)).count == plugins.count else {
            throw FooError.invalid(tr("The index names a plugin twice."))
        }
    }

    /// Members that nobody knows are fine, so that it can grow.
    private struct Index: Decodable {
        struct Entry: Decodable {
            let id: String
            let homepage: String?
            let versions: [Version]
        }

        struct Version: Decodable {
            /// The whole `plugin.json`, so that the user can read what a plugin
            /// may do before it is downloaded.
            let manifest: JSONValue
            /// Relative to the index.
            let url: String
            let sha256: String
            let size: Int
        }

        let format: Int
        let name: String
        let plugins: [Entry]
    }

    // MARK: Folder

    /// Each folder in it is a plugin. One with a mistake does not hide the others,
    /// because the user is still working on it.
    init(folder: URL, foo: PluginVersion) throws {
        let manager = FileManager.default
        func manifest(in folder: URL) -> URL {
            folder.appending(path: PluginManifest.fileName)
        }
        func exists(_ url: URL) -> Bool {
            manager.fileExists(atPath: url.path(percentEncoded: false))
        }
        guard !exists(manifest(in: folder)) else {
            throw FooError.invalid(tr("The folder is a plugin itself. Choose the one that contains it."))
        }
        name = folder.lastPathComponent
        var found: [Plugin] = [], problems: [String] = []
        let names = try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        for name in names.sorted() where !name.hasPrefix(".") {
            let folder = folder.appending(path: name, directoryHint: .isDirectory)
            guard exists(manifest(in: folder)) else { continue }
            do {
                let release = try Release(
                    manifest: Data(contentsOf: manifest(in: folder)), id: nil, foo: foo, package: .folder(folder),
                )
                let id = try Release.Identity(manifest: Data(contentsOf: manifest(in: folder))).id
                guard !found.contains(where: { $0.id == id }) else {
                    throw FooError.invalid(tr("Another plugin also has the id “\(id)”."))
                }
                try found.append(Plugin(id: id, homepage: nil, releases: [release]))
            } catch {
                problems.append("\(name): \(error.localizedDescription)")
            }
        }
        (plugins, self.problems) = (found, problems)
    }
}

extension MarketCatalog.Release {
    /// What also a version of Foo understands that is too old for the rest.
    struct Identity: Decodable {
        let id: String
        let version: String?
        let requires: [String: String]?

        init(manifest data: Data) throws {
            do {
                self = try JSONDecoder().decode(Self.self, from: data)
            } catch let error as DecodingError {
                throw FooError.invalid(error.explanation(notJSON: tr("plugin.json is not valid JSON.")))
            }
        }
    }

    /// `id` is what the index calls it.
    init(manifest data: Data, id: String?, foo: PluginVersion, package: MarketCatalog.Package) throws {
        let identity = try Identity(manifest: data)
        guard id == nil || identity.id == id else {
            throw FooError.invalid(tr("Its plugin.json has the id “\(identity.id)”."))
        }
        // Nobody could tell otherwise whether an update is one, and what it works with.
        guard let version = identity.version.flatMap(PluginVersion.init) else {
            throw FooError.invalid(tr("Its plugin.json needs a “\("version")”."))
        }
        guard let made = identity.requires?["foo"].flatMap(PluginVersion.init) else {
            throw FooError.invalid(tr("Its plugin.json needs “\("requires.foo")”."))
        }
        do {
            manifest = try PluginManifest(data: data, foo: foo)
        } catch where PluginCompatibility.obstacle(requiring: made, foo: foo) != nil {
            // Old versions stay in an index as they are, also when a permission has
            // another name today. They must not make the whole index unusable.
            manifest = nil
        }
        self.version = version
        self.foo = made
        self.package = package
    }
}
