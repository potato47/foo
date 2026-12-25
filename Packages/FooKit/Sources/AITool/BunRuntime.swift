import CryptoKit
import FooCore
import Foundation
import Observation
import OSLog
import Security

/// The version of Bun that runs the sidecar.
///
/// It is ten times as large as Foo, so it is downloaded when AI models are
/// turned on. Each version of Foo names exactly one in `sidecar/runtime.json`.
@Observable
final class BunRuntime {
    nonisolated struct Release: Decodable {
        let version: String
        let url: URL
        let sha256: String
        /// Of the download, in bytes.
        let size: Int
        /// The program has to be signed by this team. Checked before each start,
        /// because any program of the user can write to the folder, and the
        /// sidecar gets the keys.
        let team: String?
    }

    enum State: Equatable {
        case missing
        /// From 0 to 1.
        case downloading(Double)
        case ready
        case failed(String)
    }

    let release: Release
    private(set) var state: State

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var download: Task<Void, any Error>?
    @ObservationIgnored private let logger = Logger(category: "ai")

    /// Everything in `folder` belongs to the runtime.
    init(release: Release, folder: URL) {
        self.release = release
        self.folder = folder
        state = .missing
        if FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false)) { state = .ready }
    }

    private var program: URL {
        folder.appending(path: "bun-\(release.version)/bun")
    }

    /// The path of the program. Downloads it first if necessary.
    func executable() async throws -> String {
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

    /// Several callers share one download, which goes on when one of them leaves.
    func install() async throws {
        let task = download ?? Task { try await run() }
        download = task
        try await task.value
    }

    func cancel() {
        download?.cancel()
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
