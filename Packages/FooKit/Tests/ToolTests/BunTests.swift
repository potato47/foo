@testable import Bun
import Darwin
@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import Testing

extension BunRuntime {
    /// Cannot be downloaded either.
    static func missing(in folder: URL) -> BunRuntime {
        BunRuntime(
            release: .init(version: "1", url: URL(filePath: "/no/such/file"), sha256: "", size: 1, team: nil),
            folder: folder.appending(path: "Runtime"),
        )
    }

    /// The Bun of the developer, so that the tests download nothing.
    static func installed(in folder: URL) throws -> BunRuntime {
        let path = PluginEnvironment.defaultPath + ":\(NSHomeDirectory())/.bun/bin"
        let program = try #require(PluginEnvironment.executable("bun", in: folder, path: path))
        let place = folder.appending(path: "Runtime/bun-1")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: place.appending(path: "bun"), withDestinationURL: URL(filePath: program),
        )
        return missing(in: folder)
    }
}

struct BunRuntimeTests {
    private let folder: TemporaryFolder
    private let archive: URL

    init() async throws {
        folder = try TemporaryFolder()
        archive = folder.url.appending(path: "bun.zip")
        // Runs Perl, like the programs of `PluginBench`.
        try folder.write("#!/bin/sh\nexec /usr/bin/perl \"$@\"\n", to: "bun-test/bun")
        chmod(folder.url.appending(path: "bun-test/bun").path(percentEncoded: false), 0o755)
        let process = try SidecarProcess(.init(
            executable: "/usr/bin/ditto",
            arguments: ["-ck", "--keepParent", folder.url.appending(path: "bun-test").path, archive.path],
            folder: folder.url, output: folder.url.appending(path: "log"),
        ))
        try #require(await process.waitForExit() == .status(0))
    }

    private func runtime(_ version: String, sha256: String? = nil, team: String? = nil) async throws -> BunRuntime {
        let hash = try await FileDownload.hash(of: archive)
        return BunRuntime(
            release: .init(version: version, url: archive, sha256: sha256 ?? hash, size: 1, team: team),
            folder: folder.url.appending(path: "Runtime"),
        )
    }

    private var installed: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "Runtime").path).sorted()
        }
    }

    @Test func `keeps only the version that it needs`() async throws {
        let first = try await runtime("1")
        #expect(first.state == .missing)
        async let one = first.executable(), two = first.executable()
        let paths = try await [one, two]
        #expect(paths[0] == paths[1] && FileManager.default.isExecutableFile(atPath: paths[0]))
        #expect(first.state == .ready)
        let again = try await runtime("1")
        #expect(again.state == .ready)

        let second = try await runtime("2")
        #expect(second.state == .missing)
        _ = try await second.executable()
        #expect(try installed == ["bun-2"])

        try second.remove()
        #expect(try second.state == .missing && installed.isEmpty)
        _ = try await second.executable()
        #expect(try second.state == .ready && installed == ["bun-2"])
    }

    @Test func `goes on until nobody waits for the download`() async throws {
        let runtime = try await runtime("1")
        let first = Task { try await runtime.executable() }, second = Task { try await runtime.executable() }
        try await wait { runtime.state != .missing }
        first.cancel()
        await #expect { try await first.value } throws: { FooError.isCancellation($0) }
        _ = try await second.value
        #expect(runtime.state == .ready)

        try runtime.remove()
        let third = Task { try await runtime.executable() }
        try await wait { runtime.state != .missing }
        third.cancel()
        _ = await third.result
        // Somebody new does not get the download that is just ending.
        _ = try await runtime.executable()
        #expect(try runtime.state == .ready && installed == ["bun-1"])
    }

    @Test func `refuses another file`() async throws {
        let runtime = try await runtime("1", sha256: String(repeating: "0", count: 64))
        await #expect(throws: FooError.self) { try await runtime.executable() }
        guard case .failed = runtime.state else { return #expect(Bool(false)) }
        #expect(try installed.isEmpty)
    }

    /// Any program of the user can write to the folder.
    @Test func `refuses A program of somebody else`() async throws {
        await #expect(throws: FooError.self) { try await runtime("1", team: "7FRXF46ZSN").executable() }
        #expect(try installed.isEmpty)
    }

    @Test func `the version of this Foo is complete`() {
        let release = BunRuntime().release
        #expect(release.sha256.count == 64 && release.team != nil && release.size > 1_000_000)
        #expect(release.url.absoluteString.contains("bun-v\(release.version)/"))
    }

    // MARK: Plugins

    @Test func `plugins get it without installing anything`() async throws {
        let bench = try PluginBench(), bun = try await runtime("1")
        try bench.write("a", name: "A", command: ["bun", "-e", PluginBench.program])
        try bench.write("b", name: "B")
        let store = bench.store(bun: bun)
        try store.enable("b")
        #expect(bun.currentUsers.isEmpty && bun.state == .missing)

        let service = try store.enable("a")
        #expect(bun.currentUsers == ["A"])
        try await service.firstStart()
        #expect(bun.state == .ready)
        try store.disable("a")
        #expect(bun.currentUsers.isEmpty)
        await store.stop()
    }

    @Test func `A plugin says why there is no Bun`() async throws {
        let bench = try PluginBench()
        try bench.write("a", command: ["bun", "-e", PluginBench.program])
        // Not the reason of the program, because it has never run.
        let store = bench.store(), service = try store.enable("a")
        await #expect(throws: FooError.self) { try await service.firstStart() }
        try await wait { if case .failed = service.state { true } else { false } }
        #expect(bench.starts("a").isEmpty)

        // A program with a wrong hash does not get better by downloading it again.
        let other = try PluginBench(), bun = try await runtime("1", sha256: "")
        try other.write("a", command: ["bun", "-e", PluginBench.program])
        let second = other.store(bun: bun), broken = try second.enable("a")
        try await wait { if case .failed = broken.state { true } else { false } }
        #expect(broken.crash == nil)
        await store.stop()
        await second.stop()
    }
}
