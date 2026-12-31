import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import Testing

struct PluginVersionTests {
    @Test func `sorts versions`() throws {
        // The order in the example of semver.org.
        let versions: [PluginVersion] = [
            "0.9.10", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2",
            "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.2.0", "1.10.0", "2.0.0",
        ]
        #expect(versions.shuffled().sorted() == versions)
        #expect(try JSONDecoder().decode([PluginVersion].self, from: JSONEncoder().encode(versions)) == versions)
    }

    @Test(arguments: [
        "",
        "1",
        "1.0",
        "1.0.0.0",
        "v1.0.0",
        "01.0.0",
        "1.0.0-",
        "1.0.0-a..b",
        "1.0.0+1",
        "1.0.0 ",
        "-1.0.0",
    ])
    func `rejects other texts`(text: String) {
        #expect(PluginVersion(text) == nil)
    }

    @Test func `knows what still works`() {
        for (version, needed, isFine) in [
            ("1.2.0", "1.2.0", true), ("1.9.0", "1.2.0", true), ("1.1.9", "1.2.0", false), ("2.0.0", "1.2.0", false),
            ("0.3.4", "0.3.1", true), ("0.4.0", "0.3.1", false), ("1.2.0-beta.1", "1.2.0", false),
        ] as [(PluginVersion, PluginVersion, Bool)] {
            #expect(version.satisfies(needed) == isFine, "\(version) for \(needed)")
        }
    }
}

struct PluginCompatibilityTests {
    private func plugin(
        _ id: String, _ version: String? = "1.0.0", requires: [String: String] = [:],
    ) throws -> PluginManifest {
        var file: [String: Any] = ["id": id, "name": id.uppercased(), "command": ["./run"], "requires": requires]
        file["version"] = version
        return try PluginManifest(data: JSONSerialization.data(withJSONObject: file))
    }

    @Test func `compares with the version of Foo`() {
        func check(_ version: PluginVersion?, foo: PluginVersion) -> PluginObstacle? {
            PluginCompatibility.obstacle(requiring: version, foo: foo, oldest: "0.6.0")
        }
        #expect(check(nil, foo: "0.9.0") == nil)
        #expect(check("0.6.0", foo: "0.6.0") == nil)
        // A later version of Foo is fine until it raises the oldest one.
        #expect(check("0.6.0", foo: "2.0.0") == nil)
        #expect(check("0.7.0", foo: "0.6.9") == .needsFoo("0.7.0"))
        #expect(check("0.5.0", foo: "0.6.0") == .madeForFoo("0.5.0", current: "0.6.0"))
    }

    @Test func `finds what is missing`() throws {
        let plugins = try [
            plugin("a", requires: ["b": "1.0.0"]), plugin("b", "1.4.0"),
            plugin("c", requires: ["b": "2.0.0"]), plugin("d", requires: ["none": "1.0.0"]),
            plugin("e", requires: ["off": "1.0.0"]), plugin("off"),
            plugin("f", requires: ["g": "1.0.0"]), plugin("g", nil),
        ]
        let on: Set = ["a", "b", "c", "d", "e", "f", "g"]
        #expect(PluginCompatibility.obstacles(among: plugins, on: on, foo: "0.6.0", oldest: "0.6.0") == [
            "c": .version("B", needed: "2.0.0", found: "1.4.0"), "d": .missing("none"), "e": .off("OFF"),
            "f": .version("G", needed: "1.0.0", found: nil),
        ])
    }

    @Test func `passes A problem on`() throws {
        let plugins = try [
            plugin("a", requires: ["b": "1.0.0"]), plugin("b", requires: ["c": "1.0.0"]),
            plugin("c", requires: ["foo": "0.5.0"]),
            // These two only need each other.
            plugin("x", requires: ["y": "1.0.0"]), plugin("y", requires: ["x": "1.0.0"]),
        ]
        let found = PluginCompatibility.obstacles(
            among: plugins, on: Set(plugins.map(\.id)), foo: "0.6.0", oldest: "0.6.0",
        )
        #expect(found == ["a": .blocked("B"), "b": .blocked("C"), "c": .madeForFoo("0.5.0", current: "0.6.0")])
    }

    /// Its author has done nothing wrong.
    @Test func `says when A file is for A later version`() throws {
        func read(_ version: String) throws -> PluginManifest {
            try PluginManifest(data: Data(
                #"{"id":"a","name":"A","command":["a"],"permissions":["future"],"requires":{"foo":"\#(version)"}}"#
                    .utf8,
            ), foo: "0.6.0")
        }
        #expect { try read("0.8.0") } throws: { ($0 as? PluginManifest.NeedsFoo)?.version == "0.8.0" }
        #expect { try read("0.6.0") } throws: { $0 is FooError && $0.localizedDescription.contains("future") }
    }

    @Test func `waits until nothing is in the way`() async throws {
        let bench = try PluginBench()
        try bench.write("a", requires: ["b": "1.1.0", "foo": "0.6.0"])
        try bench.write("b")
        let store = bench.store()
        try store.setEnabled(true, #require(store.installed.first))
        // It is on, but does not run.
        #expect(store.on == ["a"] && store.active.isEmpty)
        #expect(store.obstacles["a"] == .version("Test", needed: "1.1.0", found: "1.0.0"))

        try bench.write("b", version: "1.2.0")
        store.reload()
        #expect(store.obstacles["a"] == .off("Test"))
        try store.enable("b")
        let service = try #require(store.services["a"])
        try await wait { service.isReady }

        // After an update of the other plugin, and of Foo.
        try bench.write("b", version: "2.0.0")
        store.reload()
        #expect(store.on == ["a", "b"] && store.active.keys.sorted() == ["b"])
        try await wait { service.state == .stopped }
        try bench.write("b", version: "1.2.0")
        await store.stop()
        let old = bench.store(foo: "0.5.0")
        #expect(old.obstacles == ["a": .needsFoo("0.6.0")] && old.on == ["a", "b"])
        await old.stop()
        // The answer of the user is still there.
        let new = bench.store()
        #expect(new.active.keys.sorted() == ["a", "b"])
        await new.stop()
    }

    @Test func `explains it to the command line`() async throws {
        let bench = try PluginBench()
        try bench.write("a", requires: ["b": "1.0.0"])
        try bench.write("later", permissions: ["future"], requires: ["foo": "99.0.0"])
        let store = bench.store(), module = PluginsModule(store: store)
        try module.register(with: bench.router, settings: bench.settings())
        try store.setEnabled(true, #require(store.installed.first { $0.id == "a" }))
        let status = try await bench.router.send(PluginStatusCommand())
        #expect(status.map(\.state) == [.incompatible, .incompatible])
        #expect(status[0].problem?.contains("“b”") == true && status[1].problem?.contains("99.0.0") == true)
        await #expect { try await bench.router.send(PluginRestartCommand(plugin: "a")) } throws: {
            $0.localizedDescription.contains("“b”")
        }
    }
}
