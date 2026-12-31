import CryptoKit
import FooProtocol
import Foundation

/// A file from the network or from the disk, for everything that Foo gets by itself.
public struct FileDownload {
    let url: URL
    /// Nil when nobody knows it in advance.
    let sha256: String?
    /// In bytes.
    let maximumSize: Int?

    public init(url: URL, sha256: String?, maximumSize: Int? = nil) {
        self.url = url
        self.sha256 = sha256
        self.maximumSize = maximumSize
    }

    public static var unreadable: FooError {
        .failed(tr("The downloaded file cannot be unpacked."))
    }

    /// Returns a new folder in `work` with what this zip file contains. `work` has
    /// to be on the volume of the final place, so that moving is a single step,
    /// and whoever has created it removes it. `progress` gets values from 0 to 1.
    public func unpack(in work: URL, progress: @escaping (Double) -> Void = { _ in }) async throws -> URL {
        let archive = work.appending(path: "archive.zip")
        try await fetch(to: archive, progress: progress)
        let unpacked = work.appending(path: "unpacked", directoryHint: .isDirectory)
        let process = try SidecarProcess(.init(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", archive.path(percentEncoded: false), unpacked.path(percentEncoded: false)],
            folder: work, output: work.appending(path: "log"),
        ))
        let exit = await withTaskCancellationHandler { await process.waitForExit() } onCancel: {
            Task { await process.stop() }
        }
        try Task.checkCancellation()
        guard exit == .status(0), FileManager.default.fileExists(atPath: unpacked.path(percentEncoded: false)) else {
            throw Self.unreadable
        }
        return unpacked
    }

    public func fetch(to place: URL, progress: @escaping (Double) -> Void = { _ in }) async throws {
        let observer = DownloadObserver()
        let watcher = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(200))
                // The time may be up just before the end. The state must then stay what it is.
                try Task.checkCancellation()
                // The server may say nothing about the size, or something wrong.
                if let maximumSize, observer.received > maximumSize { observer.cancel() }
                progress(observer.fraction)
            }
        }
        defer { watcher.cancel() }
        let tooLarge = maximumSize.map { size in
            FooError
                .failed(
                    tr(
                        "The file is larger than \(size.formatted(.byteCount(style: .file).locale(Localization.shared.locale))).",
                    ),
                )
        }
        let file: URL, response: URLResponse
        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            (file, response) = try await URLSession.shared.download(for: request, delegate: observer)
        } catch {
            if let maximumSize, let tooLarge, observer.received > maximumSize { throw tooLarge }
            throw error
        }
        try FileManager.default.moveItem(at: file, to: place)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw FooError.failed(tr("The server answered with status \(status)."))
        }
        let size = try FileManager.default.attributesOfItem(atPath: place.path(percentEncoded: false))[.size] as? Int
        if let maximumSize, let tooLarge, let size, size > maximumSize { throw tooLarge }
        if let sha256, try await Self.hash(of: place) != sha256 {
            throw FooError.failed(tr("The downloaded file is not the expected one."))
        }
    }

    @concurrent public static func hash(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Knows how far a download is, and keeps it from leaving HTTPS.
private final nonisolated class DownloadObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?

    var fraction: Double {
        lock.withLock { task?.progress.fractionCompleted ?? 0 }
    }

    var received: Int {
        lock.withLock { Int(task?.countOfBytesReceived ?? 0) }
    }

    func cancel() {
        lock.withLock { task }?.cancel()
    }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { self.task = task }
    }

    /// Without a new request, the answer is the redirection itself, which fails.
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
    ) async -> URLRequest? {
        request.url?.scheme == "https" ? request : nil
    }
}
