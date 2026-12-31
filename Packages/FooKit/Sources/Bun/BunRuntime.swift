import CryptoKit
import FooCore
import FooProtocol
import Foundation
import Observation
import OSLog
import Security

/// The Bun of Foo, for every part that runs programs in TypeScript.
///
/// It is ten times as large as Foo, so it is downloaded when something needs it
/// for the first time. Each version of Foo names exactly one in `bun.json`.
@Observable
public final class BunRuntime {
    public nonisolated struct Release: Decodable {
        public let version: String
        let url: URL
        let sha256: String
        /// Of the download, in bytes.
        let size: Int
        /// The program has to be signed by this team. Checked before each start,
        /// because any program of the user can write to the folder, and what
        /// runs with it may get the keys for AI models.
        let team: String?
    }

    public enum State: Equatable {
        case missing
        /// From 0 to 1.
        case downloading(Double)
        case ready
        case failed(String)
    }

    public let release: Release
    public private(set) var state: State

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var download: Task<Void, any Error>?
    /// How many callers wait for the download.
    @ObservationIgnored private var waiting = 0
    @ObservationIgnored private var users: [() -> [String]] = []
    @ObservationIgnored private let logger = Logger(category: "bun")

    public convenience init() {
        // The file is part of the app.
        let file = Bundle.module.url(forResource: "bun", withExtension: "json")!
        let release = try! JSONDecoder().decode(Release.self, from: Data(contentsOf: file))
        self.init(release: release, folder: AppIdentity.current.runtimeDirectory)
    }

    /// Everything in `folder` belongs to the runtime.
    init(release: Release, folder: URL) {
        self.release = release
        self.folder = folder
        state = .missing
        if FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false)) { state = .ready }
    }

    var program: URL {
        folder.appending(path: "bun-\(release.version)/bun")
    }

    /// The size of the download, for the user.
    public var size: String {
        release.size.formatted(.byteCount(style: .file).locale(Localization.shared.locale))
    }

    // MARK: Users

    /// `names` returns what needs Bun at the moment, as the settings show it.
    public func addUser(_ names: @escaping () -> [String]) {
        users.append(names)
    }

    var currentUsers: [String] {
        users.flatMap { $0() }
    }

    // MARK: Program

    /// The path of the program. Downloads it first if necessary.
    public func executable() async throws -> String {
        if state == .ready {
            do {
                try await Self.checkSignature(of: program, team: release.team)
                return program.path(percentEncoded: false)
            } catch {
                logger.error("Replacing the runtime: \(error.localizedDescription, privacy: .public)")
            }
        }
        try await install()
        return program.path(percentEncoded: false)
    }

    /// Several callers share one download. It ends when the last of them leaves.
    private func install() async throws {
        while let download, download.isCancelled {
            _ = await download.result
        }
        let task = download ?? Task { try await run() }
        download = task
        waiting += 1
        defer {
            waiting -= 1
            if waiting == 0 { task.cancel() }
        }
        // Waiting for the value alone would not end when the caller is cancelled.
        while download == task {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await task.value
    }

    /// Something that needs it later downloads it again.
    func remove() throws {
        guard state == .ready else { return }
        try FileManager.default.removeItem(at: program.deletingLastPathComponent())
        state = .missing
    }

    private func run() async throws {
        defer { download = nil }
        state = .downloading(0)
        do {
            try await fetch()
            state = .ready
        } catch {
            state = Task.isCancelled ? .missing : .failed(error.localizedDescription)
            throw Task.isCancelled ? FooError.cancelled : error
        }
    }

    private func fetch() async throws {
        let manager = FileManager.default
        // On the same volume as the final place, so that moving is a single step.
        let work = folder.appending(path: "download-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }

        let archive = work.appending(path: "bun.zip")
        let observer = ProgressObserver()
        let progress = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(200))
                // The time may be up just before the end. The state must then stay what it is.
                try Task.checkCancellation()
                state = .downloading(observer.fraction)
            }
        }
        defer { progress.cancel() }
        let (file, response) = try await URLSession.shared.download(from: release.url, delegate: observer)
        try manager.moveItem(at: file, to: archive)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw FooError.failed(tr("The server answered with status \(status)."))
        }
        guard try await Self.hash(of: archive) == release.sha256 else {
            throw FooError.failed(tr("The downloaded file is not the expected one."))
        }

        let unpacked = work.appending(path: "unpacked", directoryHint: .isDirectory)
        let unpacking = try SidecarProcess(.init(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", archive.path(percentEncoded: false), unpacked.path(percentEncoded: false)],
            folder: work, output: work.appending(path: "log"),
        ))
        // The archive contains one folder with the program.
        let contents = await unpacking.waitForExit() == .status(0)
            ? (try? manager.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)) ?? [] : []
        guard let result = contents.first(where: {
            manager.isExecutableFile(atPath: $0.appending(path: "bun").path(percentEncoded: false))
        }) else { throw FooError.failed(tr("The downloaded file cannot be unpacked.")) }
        try await Self.checkSignature(of: result.appending(path: "bun"), team: release.team)
        try Task.checkCancellation()

        // Also removes other versions.
        for old in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where old.lastPathComponent != work.lastPathComponent {
            try manager.removeItem(at: old)
        }
        try manager.moveItem(at: result, to: program.deletingLastPathComponent())
    }

    @concurrent static func hash(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @concurrent private static func checkSignature(of program: URL, team: String?) async throws {
        guard let team else { return }
        var code: SecStaticCode?, requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
        else { throw await FooError.failed(tr("The downloaded program has no valid signature.")) }
    }
}

/// Makes the progress of a download available.
private final nonisolated class ProgressObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var progress: Progress?

    var fraction: Double {
        lock.withLock { progress?.fractionCompleted ?? 0 }
    }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { progress = task.progress }
    }
}
