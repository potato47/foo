@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import Testing

/// Sources in a temporary folder, one like in the network and one of the user.
final class MarketBench {
    let plugins: PluginBench
    let secrets = MemoryStorage()
    let files: TemporaryFolder
    let store: PluginStore
    let sources: MarketSources
    let module: PluginsModule
    private(set) var openedSettings = 0
    private var versions: [String: [[String: Any]]] = [:]

    var market: PluginMarket {
        module.market
    }

    var index: URL {
        files.url.appending(path: "web/index.json")
    }

    var folder: String {
        files.url.appending(path: "mine").path
    }

    init(foo: PluginVersion = "0.6.0") throws {
        plugins = try PluginBench()
        files = try TemporaryFolder()
        store = plugins.store(foo: foo)
        sources = MarketSources(storage: secrets, foo: foo, schemes: ["file"])
        var open: () -> Void = {}
        module = PluginsModule(store: store, sources: sources) { open() }
        try module.register(with: plugins.router, settings: plugins.settings())
        open = { [unowned self] in openedSettings += 1 }
    }

    static func manifest(
        _ id: String, _ version: String, foo: String = "0.6.0", permissions: [String] = [],
        requires: [String: String] = [:], program _: String = PluginBench.program,
    ) -> [String: Any] {
        [
            "id": id, "name": id.uppercased(), "version": version, "description": "About \(id)",
            "command": ["perl", "main.pl"], "permissions": permissions,
            "requires": requires.merging(["foo": foo]) { $1 },
        ]
    }

    static func zip(_ folder: URL, to file: URL, keepsParent: Bool = false) async throws {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        )
        let process = try SidecarProcess(.init(
            executable: "/usr/bin/ditto",
            arguments: ["-ck"] + (keepsParent ? ["--keepParent"] : []) + [folder.path, file.path],
            folder: folder, output: file.appendingPathExtension("log"),
        ))
        try #require(await process.waitForExit() == .status(0))
    }

    /// Adds a version to the index in the network. `change` makes a mistake.
    func publish(
        _ manifest: [String: Any], program: String = PluginBench.program, change: (URL) throws -> Void = { _ in },
        entry: [String: Any] = [:],
    ) async throws {
        let id = try #require(manifest["id"] as? String), version = try #require(manifest["version"] as? String)
        let name = "\(id)-\(version)"
        try files.write(manifest, to: "build/\(name)/plugin.json")
        try files.write(program, to: "build/\(name)/main.pl")
        try change(files.url.appending(path: "build/\(name)"))
        let file = files.url.appending(path: "web/\(name).zip")
        try await Self.zip(files.url.appending(path: "build/\(name)"), to: file)
        try await versions[id, default: []].append([
            "manifest": manifest, "url": "\(name).zip", "sha256": FileDownload.hash(of: file),
            "size": Data(contentsOf: file).count,
        ].merging(entry) { $1 })
        try files.write([
            "format": 1, "name": "Web", "plugins": versions.keys.sorted().map { ["id": $0, "versions": versions[$0]!] },
        ], to: "web/index.json")
    }

    /// Writes a plugin into the folder of the user.
    func write(_ manifest: [String: Any], program: String = PluginBench.program) throws {
        let id = try #require(manifest["id"] as? String)
        try files.write(manifest, to: "mine/\(id)/plugin.json")
        try files.write(program, to: "mine/\(id)/main.pl")
    }

    /// Installs like the user.
    func install(_ id: String, from source: MarketSource) async throws {
        try await market.installer.perform(market.planner.install(id, from: source.id))
    }

    /// Updates like the user, who has agreed to everything.
    func update(_ ids: String...) async throws {
        try await market.perform(market.updating(ids))
    }

    /// Nothing may be left, neither a plugin nor a file that was waiting.
    func expectNothing(_ location: SourceLocation = #_sourceLocation) throws {
        #expect(store.installed.isEmpty && store.trust(in: "a").origin == nil, sourceLocation: location)
        let waiting = try? FileManager.default.contentsOfDirectory(
            atPath: plugins.support.url.appending(path: "PluginDownloads").path,
        )
        #expect(waiting?.isEmpty != false, sourceLocation: location)
    }
}

struct MarketCatalogTests {
    private func read(
        _ changes: [String: Any] = [:],
        version: [String: Any] = [:],
        count: Int = 1,
    ) throws -> MarketCatalog {
        let release = [
            "manifest": MarketBench.manifest("a", "1.0.0"), "url": "a.zip", "size": 10,
            "sha256": String(repeating: "0", count: 64),
        ].merging(version) { $1 }
        let file = [
            "format": 1, "name": "Web",
            "plugins": Array(repeating: ["id": "a", "versions": [release], "stars": 5] as [String: Any], count: count),
        ].merging(changes) { $1 }
        return try MarketCatalog(
            index: JSONSerialization.data(withJSONObject: file), from: URL(string: "https://example.com/x/index.json")!,
            foo: "0.6.0",
        )
    }

    @Test func `reads an index`() throws {
        let catalog = try read(), plugin = try #require(catalog["a"])
        #expect(catalog.name == "Web" && plugin.name == "A" && plugin.releases.map(\.version) == ["1.0.0"])
        #expect(try plugin.releases[0].package == .archive(
            #require(URL(string: "https://example.com/x/a.zip")), sha256: String(repeating: "0", count: 64),
            size: 10,
        ))
    }

    /// As the script of a repository writes it, with members that Foo does not know.
    @Test func `reads an index from A repository`() throws {
        let json = #"""
        { "format": 1, "name": "Plugins", "plugins": [{
          "id": "timer", "homepage": "https://github.com/potato47/foo-plugins/tree/main/plugins/timer",
          "versions": [{
            "manifest": {
              "id": "timer", "name": "倒计时", "version": "2.0.0", "description": "在状态栏中倒计时", "symbol": "timer",
              "command": ["bun", "main.ts"], "permissions": ["ui"], "requires": { "foo": "0.6.0" }
            },
            "url": "https://github.com/potato47/foo-plugins/releases/download/v1/timer-2.0.0.zip",
            "sha256": "07af6b7d1f00175b95552af41a8c63737386f3bb43512a8f46af0079309afc10", "size": 2481,
            "content": "82c8a154adf8d8582841f60b3ee9a1440c77b8a9e8dd8e80b975c0dbb6370e1a"
          }]
        }] }
        """#
        let catalog = try MarketCatalog(
            index: Data(json.utf8),
            from: #require(URL(string: "https://example.com/index.json")),
            foo: "0.6.0",
        )
        #expect(catalog["timer"]?.best(for: "0.6.0")?.manifest?.permissions == [.ui])
    }

    @Test func `refuses an index with A mistake`() throws {
        #expect(throws: FooError.self) { try read(["format": 2]) }
        #expect(throws: FooError.self) { try read(["name": ""]) }
        #expect(throws: FooError.self) { try read(["plugins": [["id": "a", "versions": [Any]()]]]) }
        #expect(throws: FooError.self) { try read(count: 2) }
        var plain = MarketBench.manifest("a", "1.0.0")
        plain["version"] = nil
        var timeless = MarketBench.manifest("a", "1.0.0")
        timeless["requires"] = nil
        let wrong: [[String: Any]] = [
            ["url": "http://example.com/a.zip"], ["url": "file:///a.zip"], ["sha256": "abc"], ["size": 0],
            ["size": MarketCatalog.maximumPackageSize + 1], ["manifest": MarketBench.manifest("b", "1.0.0")],
            ["manifest": plain], ["manifest": timeless],
        ]
        for version in wrong {
            #expect { try read(version: version) } throws: { $0.localizedDescription.contains("“a”") }
        }
        #expect(throws: FooError.self) {
            try MarketCatalog(
                index: Data("[]".utf8),
                from: #require(URL(string: "https://example.com")),
                foo: "0.6.0",
            )
        }
    }

    /// It is no mistake that this Foo does not know everything yet.
    @Test func `keeps versions for another Foo`() throws {
        let manifest = MarketBench.manifest("a", "2.0.0", foo: "0.8.0", permissions: ["future"])
        let release = try #require(read(version: ["manifest": manifest])["a"]?.releases.first)
        #expect(release.manifest == nil && release.obstacle(in: "0.6.0") == .needsFoo("0.8.0"))
        // Nobody can change what has been published for an earlier Foo.
        let old = MarketBench.manifest("a", "0.1.0", foo: "0.5.0", permissions: ["past"])
        let past = try #require(read(version: ["manifest": old])["a"]?.releases.first)
        #expect(past.manifest == nil && past.obstacle(in: "0.6.0") != nil)
        #expect(throws: FooError.self) {
            try read(version: ["manifest": MarketBench.manifest("a", "2.0.0", permissions: ["future"])])
        }
    }

    @Test func `reads A folder of the user`() throws {
        let files = try TemporaryFolder()
        try files.write(MarketBench.manifest("a", "1.0.0"), to: "one/plugin.json")
        try files.write(MarketBench.manifest("a", "1.0.0"), to: "two/plugin.json")
        try files.write("{", to: "broken/plugin.json")
        try files.write("", to: "other/file")
        let catalog = try MarketCatalog(folder: files.url, foo: "0.6.0")
        #expect(catalog.plugins.map(\.id) == ["a"] && catalog.problems.count == 2)
        #expect(throws: FooError.self) { try MarketCatalog(folder: files.url.appending(path: "one"), foo: "0.6.0") }
        #expect(throws: (any Error).self) { try MarketCatalog(folder: files.url.appending(path: "no"), foo: "0.6.0") }
    }
}

struct MarketPlannerTests {
    /// Every plugin comes from "s". `installed` contains names and versions.
    private func planner(
        _ offers: [[String: Any]], installed: [[String: Any]] = [], on: Set<String> = [], foo: PluginVersion = "0.6.0",
    ) throws -> MarketPlanner {
        func data(_ manifest: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: manifest)
        }
        let releases = try offers.map { manifest in
            try MarketCatalog.Release(
                manifest: data(manifest), id: nil, foo: foo, package: .folder(URL(filePath: "/")),
            )
        }
        let ids = try offers.map { try MarketCatalog.Release.Identity(manifest: data($0)).id }
        let plugins = try Dictionary(grouping: zip(ids, releases), by: \.0).map { id, entries in
            try MarketCatalog.Plugin(id: id, homepage: nil, releases: entries.map(\.1))
        }
        let manifests = try installed.map { try PluginManifest(data: data($0), foo: foo) }
        return MarketPlanner(
            installed: manifests, taken: Set(manifests.map(\.id)), on: on,
            origins: Dictionary(uniqueKeysWithValues: manifests.map {
                ($0.id, .init(source: "s", place: "", version: $0.version, digest: ""))
            }),
            catalogs: ["s": MarketCatalog(name: "S", plugins: plugins)], foo: foo,
        )
    }

    private func plugin(
        _ id: String,
        _ version: String,
        _ requires: [String: String] = [:],
        foo: String = "0.6.0",
    ) -> [String: Any] {
        MarketBench.manifest(id, version, foo: foo, requires: requires)
    }

    private func versions(_ plan: MarketPlan) -> [String] {
        plan.steps.map { "\($0.id) \($0.release.version)" }
    }

    @Test func `chooses the latest version that works`() throws {
        let planner = try planner([
            plugin("a", "1.0.0"), plugin("a", "1.1.0"), plugin("a", "2.0.0-beta.1"), plugin("a", "3.0.0", foo: "0.9.0"),
            plugin("b", "1.0.0", foo: "0.9.0"),
        ])
        #expect(try versions(planner.install("a", from: "s")) == ["a 1.1.0"])
        #expect(try versions(planner.install("a", "2.0.0-beta.1", from: "s")) == ["a 2.0.0-beta.1"])
        #expect { try planner.install("a", "3.0.0", from: "s") } throws: { $0.localizedDescription.contains("0.9.0") }
        #expect { try planner.install("b", from: "s") } throws: { $0.localizedDescription.contains("0.9.0") }
        #expect(throws: FooError.self) { try planner.install("a", "1.5.0", from: "s") }
        #expect(throws: FooError.self) { try planner.install("none", from: "s") }
    }

    @Test func `brings along what A plugin needs`() throws {
        let offers = [
            plugin("a", "1.0.0", ["b": "1.0.0", "c": "1.0.0"]), plugin("b", "1.3.0", ["c": "1.1.0", "a": "1.0.0"]),
            plugin("b", "2.0.0"), plugin("c", "1.0.0"), plugin("c", "1.2.0"),
        ]
        #expect(try versions(planner(offers).install("a", from: "s")) == ["a 1.0.0", "b 1.3.0", "c 1.2.0"])
        // One that is there and fits stays as it is.
        #expect(try versions(planner(offers, installed: [plugin("c", "1.1.0")]).install("a", from: "s"))
            == ["a 1.0.0", "b 1.3.0"])
        #expect(try versions(planner(offers, installed: [plugin("c", "1.0.0")]).install("a", from: "s"))
            == ["a 1.0.0", "b 1.3.0", "c 1.2.0"])

        // The same name from somewhere else may be another plugin.
        var other = try planner(offers, installed: [plugin("c", "1.0.0")])
        other.origins["c"] = nil
        #expect(throws: FooError.self) { try other.install("a", from: "s") }
        #expect(throws: FooError.self) { try planner([plugin("a", "1.0.0", ["b": "1.0.0"])]).install("a", from: "s") }
        // Two plugins that need different versions of a third one.
        #expect(throws: FooError.self) {
            try planner([
                plugin("a", "1.0.0", ["b": "1.0.0", "c": "2.0.0"]), plugin("b", "1.0.0", ["c": "1.0.0"]),
                plugin("c", "1.0.0"), plugin("c", "2.0.0"),
            ]).install("a", from: "s")
        }
    }

    @Test func `only goes forward`() throws {
        let offers = [plugin("a", "1.0.0"), plugin("a", "1.1.0"), plugin("a", "1.2.0-beta.1")]
        let old = try planner(offers, installed: [plugin("a", "1.0.0")])
        #expect(old.update(for: "a")?.version == "1.1.0")
        #expect(try old.install("a", from: "s").steps.isEmpty)
        let new = try planner(offers, installed: [plugin("a", "1.1.0")])
        #expect(new.update(for: "a") == nil)
        #expect(throws: FooError.self) { try new.update(["a"]) }
        #expect(throws: FooError.self) { try new.install("a", "1.0.0", from: "s") }
        #expect(try versions(new.reinstall("a")) == ["a 1.1.0"])
        // Whoever has a preview gets the next one.
        #expect(try planner(offers, installed: [plugin("a", "1.2.0-alpha")]).update(for: "a")?
            .version == "1.2.0-beta.1")
        var elsewhere = old
        elsewhere.origins["a"] = nil
        #expect(elsewhere.update(for: "a") == nil)
        #expect(throws: FooError.self) { try elsewhere.install("a", from: "s") }
    }

    @Test func `says what would stop`() throws {
        let installed = [
            plugin("lib", "1.0.0"),
            plugin("a", "1.0.0", ["lib": "1.0.0"]),
            plugin("b", "1.0.0", ["lib": "1.0.0"]),
        ]
        let planner = try planner(
            [plugin("lib", "2.0.0"), plugin("a", "1.1.0", ["lib": "2.0.0", "new": "1.0.0"]), plugin("new", "1.0.0")],
            installed: installed, on: ["lib", "a", "b"],
        )
        let plan = try planner.update(["lib"])
        // There is a version of A for the new one, but none of B.
        #expect(versions(plan) == ["lib 2.0.0", "a 1.1.0", "new 1.0.0"])
        #expect(plan.stopped == ["b": .version("LIB", needed: "1.0.0", found: "2.0.0")])
        #expect(plan.needed == ["new"])
        #expect(planner.dependents(of: "lib") == ["A", "B"] && planner.dependents(of: "a").isEmpty)

        // All at once must not fail because of one of them, and stops nothing.
        #expect(throws: FooError.self) { try planner.updateAll() }
        let more = try self.planner(
            [plugin("lib", "2.0.0"), plugin("a", "1.1.0", ["lib": "1.0.0"]), plugin("b", "1.1.0", ["lib": "1.0.0"])],
            installed: installed, on: ["lib", "a", "b"],
        )
        #expect(throws: FooError.self) { try more.update(["a", "lib"]) }
        #expect(try versions(more.updateAll()) == ["a 1.1.0", "b 1.1.0"])

        var off = planner
        off.on = []
        #expect(try off.update(["lib"]).stopped.isEmpty)
        #expect(off.missing(toRun: "a").map(\.id) == ["a", "lib"])
    }
}

struct PluginPackageTests {
    private let files: TemporaryFolder

    init() throws {
        files = try TemporaryFolder()
        try files.write("a", to: "p/a")
        try files.write("b", to: "p/sub/b")
    }

    private var folder: URL {
        files.url.appending(path: "p")
    }

    private func link(_ name: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: folder.appending(path: name).path, withDestinationPath: target,
        )
    }

    @Test func `notices every change`() async throws {
        var known: Set = try await [PluginPackage.digest(of: folder)]
        func expectChange(_ location: SourceLocation = #_sourceLocation) async throws {
            #expect(try await known.insert(PluginPackage.digest(of: folder)).inserted, sourceLocation: location)
        }
        try files.write("c", to: "p/a")
        try await expectChange()
        try files.write("", to: "p/sub/new")
        try await expectChange()
        chmod(folder.appending(path: "a").path, 0o755)
        try await expectChange()
        try link("link", to: "sub/b")
        try await expectChange()
        // The Finder is not somebody who changes a plugin.
        try files.write("x", to: "p/.DS_Store")
        #expect(try await known.contains(PluginPackage.digest(of: folder)))
    }

    @Test(arguments: ["/etc/hosts", "../secret", "none", "sub/up/../secret"])
    func `refuses links to something else`(target: String) async throws {
        try files.write("s", to: "secret")
        // `sub/up/..` looks like a place inside, but is the folder above.
        try link("sub/up", to: "..")
        try link("link", to: target)
        await #expect(throws: FooError.self) { try await PluginPackage.digest(of: folder) }
    }

    @Test func `copies, locks and moves`() async throws {
        try files.write("x", to: "p/.git/config")
        let copy = files.url.appending(path: "copy"), place = files.url.appending(path: "place")
        try await PluginPackage.copy(folder, to: copy)
        #expect(files.text("copy/sub/b") == "b" && files.text("copy/.git/config").isEmpty)
        let digest = try await PluginPackage.digest(of: copy)
        #expect(try await PluginPackage.digest(of: folder, asCopy: true) == digest)
        try PluginPackage.setLocked(true, copy)
        try PluginPackage.move(copy, to: place)
        #expect(try await PluginPackage.digest(of: place) == digest)
        for name in ["place/new", "place/sub/new", "place/a"] {
            #expect(throws: (any Error).self, "\(name)") { try files.write("x", to: name) }
        }
        try PluginPackage.remove(place)
        #expect(!FileManager.default.fileExists(atPath: place.path))
    }
}

struct MarketSourcesTests {
    @Test func `remembers the sources`() async throws {
        let bench = try MarketBench()
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        try bench.write(MarketBench.manifest("b", "1.0.0"))
        let web = try await bench.sources.add(bench.index.absoluteString),
            mine = try await bench.sources.add(bench.folder)
        #expect(bench.sources.name(of: web) == "Web" && bench.sources.name(of: mine) == "mine")
        await #expect(throws: FooError.self) { try await bench.sources.add(bench.folder) }
        for wrong in ["", "http://example.com/index.json", "example.com", "/no/such/folder", "file:///no/index.json"] {
            await #expect(throws: (any Error).self, "\(wrong)") { try await bench.sources.add(wrong) }
        }
        let again = MarketSources(storage: bench.secrets, foo: "0.6.0", schemes: ["file"])
        #expect(again.all == [web, mine])
        try again.remove(web)
        #expect(again.all == [mine])
    }

    @Test func `keeps the last catalog when A source fails`() async throws {
        let bench = try MarketBench()
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let web = try await bench.sources.add(bench.index.absoluteString)
        try bench.files.write("{", to: "web/index.json")
        await bench.sources.refresh(olderThan: 60)
        #expect(bench.sources.contents[web.id]?.problem == nil)
        await bench.sources.refresh()
        #expect(bench.sources.contents[web.id]?.problem != nil && bench.sources.catalog(web.id)?["a"] != nil)
        try bench.files.write(String(repeating: " ", count: MarketCatalog.maximumIndexSize + 1), to: "web/index.json")
        await bench.sources.refresh()
        #expect(bench.sources.contents[web.id]?.problem?.contains("5") == true)
    }

    /// Foo asks no server that the user has not chosen.
    @Test func `begins without any`() {
        #expect(MarketSources(storage: MemoryStorage()).all.isEmpty)
    }
}

struct PluginInstallerTests {
    private let bench: MarketBench
    private var store: PluginStore {
        bench.store
    }

    init() throws {
        bench = try MarketBench()
    }

    @Test func `installs from both kinds of sources`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0", requires: ["lib": "1.0.0"]))
        try await bench.publish(MarketBench.manifest("lib", "1.0.0"))
        try bench.write(MarketBench.manifest("b", "1.0.0"))
        let web = try await bench.sources.add(bench.index.absoluteString),
            mine = try await bench.sources.add(bench.folder)
        try await bench.install("a", from: web)
        try await bench.install("b", from: mine)
        #expect(store.installed.map(\.id) == ["a", "b", "lib"] && store.on.isEmpty)
        #expect(store.origin(of: "lib")?.source == web.id && store.origin(of: "b")?.source == mine.id)

        // Together with what it needs.
        let question = bench.market.turningOn("a")
        #expect(question.entries.map(\.id) == ["a", "lib"] && question.warnings.isEmpty)
        #expect(question.entries.map(\.place) == ["Web", "Web"])
        try await bench.market.perform(question)
        #expect(store.on == ["a", "lib"])
        try await #require(store.services["a"]).firstStart()
        try store.enable("b")
        try await #require(store.services["b"]).firstStart()

        // The original is not touched, and a new version of it is an update.
        #expect(bench.market.updates.isEmpty)
        try bench.write(MarketBench.manifest("b", "1.0.0"), program: PluginBench.program + "\n# New")
        await bench.market.check()
        #expect(bench.market.updates.isEmpty)
        #expect(await bench.market.hasUnversionedChanges("b"))
        #expect(await !bench.market.hasUnversionedChanges("a"))
        try bench.write(MarketBench.manifest("b", "1.1.0"), program: PluginBench.program + "\n# New")
        await bench.market.check()
        #expect(bench.market.updates.mapValues(\.version) == ["b": "1.1.0"])
        try await bench.update("b")
        #expect(store.manifest("b")?.version == "1.1.0" && store.on.contains("b"))
        #expect(bench.plugins.support.text("Plugins/b/main.pl").hasSuffix("# New"))
        try await #require(store.services["b"]).firstStart()
        await store.stop()
    }

    @Test func `leaves nothing behind when something is wrong`() async throws {
        let web = URL(filePath: "/etc")
        try await bench.publish(
            MarketBench.manifest("hash", "1.0.0"),
            entry: ["sha256": String(repeating: "0", count: 64)],
        )
        try await bench.publish(MarketBench.manifest("size", "1.0.0"), entry: ["size": 5])
        try await bench.publish(MarketBench.manifest("link", "1.0.0"), change: { folder in
            try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: web)
        })
        // The user would read something else than what runs.
        try await bench.publish(MarketBench.manifest("other", "1.0.0"), change: { folder in
            let manifest = MarketBench.manifest("other", "1.0.0", permissions: ["app"])
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appending(path: "plugin.json"))
        })
        try await bench.publish(MarketBench.manifest("gone", "1.0.0"), entry: ["url": "none.zip"])
        // One that is fine, but needs one that is not.
        try await bench.publish(MarketBench.manifest("a", "1.0.0", requires: ["hash": "1.0.0"]))
        let source = try await bench.sources.add(bench.index.absoluteString)
        for id in ["hash", "size", "link", "other", "gone", "a"] {
            await #expect(throws: (any Error).self, "\(id)") { try await bench.install(id, from: source) }
            try bench.expectNothing()
        }
        #expect(!bench.market.installer.isBusy)
    }

    @Test func `never replaces A folder of the user`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        let plan = try bench.market.planner.install("a", from: source.id)
        // The folder has the name of the other plugin, but not its id.
        try bench.plugins.support.write(MarketBench.manifest("mine", "1.0.0"), to: "Plugins/a/plugin.json")
        await #expect(throws: FooError.self) { try await bench.market.installer.perform(plan) }
        store.reload()
        await #expect(throws: FooError.self) { try await bench.install("a", from: source) }
        #expect(store.installed.map(\.manifest?.id) == ["mine"] && store.origin(of: "a") == nil)
    }

    @Test func `does one thing at A time and can be cancelled`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        let task = Task { try await bench.install("a", from: source) }
        try await wait { bench.market.installer.isBusy }
        await #expect(throws: FooError.self) { try await bench.install("a", from: source) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        try bench.expectNothing()
    }

    @Test func `goes back when the new version does not start`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        try await bench.publish(MarketBench.manifest("b", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        try await bench.install("a", from: source)
        let service = try store.enable("a")
        try await service.firstStart()

        try await bench.publish(MarketBench.manifest("a", "1.1.0"), program: "exit 3")
        await bench.market.check()
        await #expect { try await bench.update("a") } throws: { $0.localizedDescription.contains("3") }
        #expect(store.manifest("a")?.version == "1.0.0" && store.origin(of: "a")?.version == "1.0.0")
        #expect(store.on == ["a"] && service.state == .stopped)
        try await #require(store.services["a"]).firstStart()
        #expect(bench.market.updates["a"]?.version == "1.1.0")
        await store.stop()
    }

    @Test func `asks again when an update wants more`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        try await bench.install("a", from: source)
        try store.enable("a")
        try await bench.publish(MarketBench.manifest("a", "1.1.0", permissions: ["app"]))
        await bench.market.check()
        let question = try bench.market.updating(["a"])
        #expect(question.entries.map(\.isNew) == [true] && question.entries.map(\.isOn) == [true])
        #expect(question.entries[0].replaced == "1.0.0")
        // Without an answer of the user, it does not run.
        try await bench.market.installer.perform(bench.market.planner.update(["a"]))
        #expect(store.on.isEmpty && store.changed == ["a"] && store.active.isEmpty)
        await store.stop()
    }

    @Test func `says what the user can do`() async throws {
        for id in ["a", "b", "c"] {
            try await bench.publish(MarketBench.manifest(id, "1.0.0"))
        }
        try await bench.publish(MarketBench.manifest("later", "1.0.0", foo: "0.9.0"))
        try await bench.publish(MarketBench.manifest("preview", "1.0.0-beta.1"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        try await bench.install("a", from: source)
        try await bench.install("b", from: source)
        try bench.write(MarketBench.manifest("c", "1.0.0"))
        _ = try store.install(URL(filePath: bench.folder).appending(path: "c"))
        try await bench.publish(MarketBench.manifest("b", "1.1.0", requires: ["d": "1.0.0"]))
        try await bench.publish(MarketBench.manifest("d", "1.0.0"))
        await bench.market.check()
        func offer(_ id: String) throws -> PluginMarket.Offer {
            try bench.market.offer(#require(bench.sources.catalog(source.id)?[id]), from: source)
        }
        #expect(try offer("a") == .installed && offer("b") == .update && offer("c") == .elsewhere)
        #expect(try offer("d") == .install)
        for id in ["later", "preview"] {
            guard case .unavailable = try offer(id) else {
                Issue.record("\(id)")
                continue
            }
        }

        // Nothing starts that was off, neither the plugin nor what it needs now.
        try await bench.update("b")
        #expect(store.on.isEmpty && store.taken == ["a", "b", "c", "d"])
        let question = bench.market.turningOn("b")
        // What the user has read is no longer there.
        try await bench.market.installer.uninstall(#require(store.installed.first { $0.id == "d" }))
        await #expect(throws: FooError.self) { try await bench.market.perform(question) }
        #expect(store.on.isEmpty && !bench.market.turningOn("b").warnings.isEmpty)
        #expect(store.owner(of: store.installed[0]) == .foo && store.owner(of: store.installed[2]) == .link)
        await store.stop()
    }

    /// Any program can write to the folder, and the user has agreed to something else.
    @Test func `does not run files that somebody has changed`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        try await bench.install("a", from: source)
        try store.enable("a")
        try await #require(store.services["a"]).firstStart()
        let file = store.place(of: "a").appending(path: "main.pl")
        chmod(file.path, 0o644)
        try Data("print 1".utf8).write(to: file)
        let service = try #require(store.services["a"])
        await service.restart()
        try await wait { if case .failed = service.state { true } else { false } }
        #expect(bench.plugins.starts("a").count == 1)

        try await bench.market.perform(bench.market.reinstalling("a"))
        try await #require(store.services["a"]).firstStart()

        // Without the origin, the user has to agree again.
        bench.plugins.origins.data = nil
        await store.stop()
        let later = bench.plugins.store()
        #expect(later.on.isEmpty && later.changed == ["a"])
    }

    @Test func `installs A single file`() async throws {
        try bench.files.write(MarketBench.manifest("a", "1.0.0"), to: "repository-main/plugin.json")
        try bench.files.write(PluginBench.program, to: "repository-main/main.pl")
        let file = bench.files.url.appending(path: "a.zip")
        try await MarketBench.zip(bench.files.url.appending(path: "repository-main"), to: file, keepsParent: true)
        #expect(try await bench.market.installer.install(archive: file) == "a")
        // The original stays.
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(store.origin(of: "a")?.source == nil && store.origin(of: "a")?.place == file.path)
        try store.enable("a")
        try await #require(store.services["a"]).firstStart()
        await #expect(throws: FooError.self) { try await bench.market.installer.install(archive: file) }
        #expect(throws: FooError.self) { try bench.market.planner.reinstall("a") }
        await store.stop()

        try bench.files.write("x", to: "empty/file")
        let empty = bench.files.url.appending(path: "empty.zip")
        try await MarketBench.zip(bench.files.url.appending(path: "empty"), to: empty)
        await #expect(throws: FooError.self) { try await bench.market.installer.install(archive: empty) }
        await #expect(throws: (any Error).self) {
            try await bench.market.installer.install(archive: bench.files.url.appending(path: "empty/file"))
        }
    }

    @Test func `removes only what belongs to Foo`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        try await bench.install("a", from: source)
        try bench.write(MarketBench.manifest("b", "1.0.0"))
        let project = URL(filePath: bench.folder).appending(path: "b")
        _ = try store.install(project)
        for id in ["a", "b"] {
            let service = try store.enable(id)
            try await service.firstStart()
            let plugin = try #require(store.installed.first { $0.id == id })
            try await bench.market.installer.uninstall(plugin)
            #expect(service.state == .stopped)
        }
        #expect(store.installed.isEmpty && store.on.isEmpty && store.origin(of: "a") == nil)
        #expect(FileManager.default.fileExists(atPath: project.appending(path: "main.pl").path))
        let data = PluginStorage(of: "a", in: bench.plugins.support.url).data
        #expect(FileManager.default.fileExists(atPath: data.path))
        // A plugin with the same name is off again.
        try await bench.install("a", from: source)
        #expect(store.on.isEmpty && store.changed.isEmpty)
    }
}

struct MarketCommandTests {
    private let bench: MarketBench
    private var router: RemoteRouter {
        bench.plugins.router
    }

    init() throws {
        bench = try MarketBench()
    }

    @Test func `leads the user to the installed plugins`() async throws {
        bench.module.actions.page = .market
        try await #require(bench.module.commands.last).action()
        #expect(bench.openedSettings == 1 && bench.module.actions.page == .installed)
    }

    @Test func `searches and installs`() async throws {
        try await bench.publish(MarketBench.manifest("a", "1.0.0", requires: ["lib": "1.0.0"]))
        try await bench.publish(MarketBench.manifest("lib", "1.0.0"))
        try await bench.publish(MarketBench.manifest("later", "1.0.0", foo: "0.9.0"))
        try bench.write(MarketBench.manifest("a", "1.5.0"))
        try await bench.sources.add(bench.index.absoluteString)
        try await bench.sources.add(bench.folder)
        #expect(try await router.send(PluginSearchCommand(text: nil)).map(\.id) == ["a", "later", "lib", "a"])
        let found = try await router.send(PluginSearchCommand(text: "about LATER"))
        #expect(found.map(\.version) == [nil] && found[0].problem?.contains("0.9.0") == true)

        await #expect { try await router.send(PluginInstallCommand(plugin: "a")) } throws: {
            $0.localizedDescription.contains("Web, mine")
        }
        let added = try await router.send(PluginInstallCommand(plugin: "a", source: "Web"))
        #expect(added.map(\.id) == ["a", "lib"] && added.allSatisfy { $0.state == .off && $0.source == "Web" })
        #expect(try await router.send(PluginInstallCommand(plugin: "a", source: "Web")).map(\.id) == ["a"])
        #expect(try await router.send(PluginSearchCommand(text: "lib")).map(\.installed) == ["1.0.0"])
        for command in [
            PluginInstallCommand(plugin: "a", source: "none"), .init(plugin: "none"), .init(
                plugin: "a",
                source: "mine",
            ),
            .init(plugin: "lib", version: "1"), .init(url: "http://example.com/a.zip"),
            .init(path: "/no/such/file.zip"),
        ] {
            await #expect(throws: RemoteError.self) { try await router.send(command) }
        }
        for json in ["{}", #"{"plugin":"a","path":"/a"}"#, #"{"path":"/a","version":"1.0.0"}"#] {
            let command = try PluginInstallCommand(json: Data(json.utf8))
            await #expect(throws: RemoteError.self, "\(json)") { try await router.send(command) }
        }
        #expect(PluginInstallCommand(url: "https://me:secret@example.com/a.zip?key=1").auditDetail == "example.com")

        _ = try await router.send(PluginUninstallCommand(plugin: "a"))
        #expect(bench.store.installed.map(\.id) == ["lib"])
        await #expect(throws: RemoteError.self) { try await router.send(PluginUninstallCommand(plugin: "a")) }
    }

    @Test func `says when A source cannot be read`() async throws {
        // Neither when there is none.
        await #expect(throws: RemoteError.self) { try await router.send(PluginSearchCommand(text: nil)) }
        #expect(throws: FooError.self) { try bench.module.market.source(of: "a", named: nil) }
        try await bench.publish(MarketBench.manifest("a", "1.0.0"))
        let source = try await bench.sources.add(bench.index.absoluteString)
        #expect(try await router.send(PluginSearchCommand(text: "nothing")).isEmpty)
        // As after a start without a network.
        try bench.sources.setEnabled(false, source)
        try bench.sources.setEnabled(true, source)
        try bench.files.write("{", to: "web/index.json")
        await #expect(throws: RemoteError.self) { try await router.send(PluginSearchCommand(text: nil)) }
    }

    /// A folder of the user can be changed by any program, which could otherwise
    /// make use of what the user has allowed.
    @Test func `leaves what is on to the user`() async throws {
        for id in ["a", "b"] {
            try bench.write(MarketBench.manifest(id, "1.0.0"))
        }
        let source = try await bench.sources.add(bench.folder)
        for id in ["a", "b"] {
            try await bench.install(id, from: source)
        }
        let service = try bench.store.enable("a")
        try await service.firstStart()
        #expect(try await router.send(PluginUpdateCommand(plugin: nil)) == .init(updated: [], waiting: []))
        for id in ["a", "b"] {
            try bench.write(MarketBench.manifest(id, "1.1.0"))
        }
        let answer = try await router.send(PluginUpdateCommand(plugin: nil))
        #expect(answer.updated.map(\.id) == ["b"] && answer.updated[0].version == "1.1.0")
        #expect(answer.waiting.map(\.id) == ["a"] && answer.waiting[0].update == "1.1.0")
        #expect(bench.openedSettings == 1 && service.isReady)
        await #expect { try await router.send(PluginInstallCommand(plugin: "a", version: "1.1.0")) } throws: {
            ($0 as? RemoteError)?.code == .notAllowed
        }
        #expect(bench.store.manifest("a")?.version == "1.0.0")
        // Nobody else may add a source either.
        #expect(!router.names.contains { $0.contains("source") })
        await bench.store.stop()
    }
}
