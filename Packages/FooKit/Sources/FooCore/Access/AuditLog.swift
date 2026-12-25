import FooProtocol
import Foundation
import Observation
import OSLog

/// One call of the command line tool.
public nonisolated struct AuditEntry: Codable, Identifiable, Equatable, Sendable {
    public enum Credential: String, Codable, Sendable { case none, token, plugin, invalid }

    public let id: UUID
    /// When the request arrived.
    public let date: Date
    public let command: String
    public let detail: String?
    public let credential: Credential
    public let tokenID: UUID?
    /// The name at that time, so that it is still known after the token is gone.
    /// For a plugin, this is its own name.
    public let tokenName: String?
    public let caller: CallerInfo?
    /// Nil after a success.
    public let error: RemoteError.Code?
    /// In seconds.
    public let duration: Double
}

/// Remembers who has called the command line tool, only on this Mac.
///
/// There is one file for each day with one JSON object per line, so that a call
/// only appends to a file, and other tools can read it.
@Observable
public final class AuditLog {
    public static let shared = AuditLog(folder: AppIdentity.current.supportDirectory.appending(path: "Audit"))
    /// How long the files are kept.
    public nonisolated static let days = 30

    /// Oldest first. Empty until `load`, because only the settings show it.
    public private(set) var entries: [AuditEntry] = []

    public let folder: URL
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var currentFile: URL?
    @ObservationIgnored private let logger = Logger(category: "audit")

    public init(folder: URL, limit: Int = 5000) {
        self.folder = folder
        self.limit = limit
    }

    public func record(_ entry: AuditEntry) {
        do {
            let file = folder.appending(path: "\(Self.day(of: entry.date)).jsonl")
            if file != currentFile {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700],
                )
                prune(now: entry.date)
                currentFile = file
            }
            try append(WireFormat.encoder().encode(entry) + Data("\n".utf8), to: file)
        } catch {
            logger.error("Cannot record a call: \(error.localizedDescription, privacy: .public)")
        }
        guard isLoaded else { return }
        entries.append(entry)
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    /// Reads the latest calls. Lines that cannot be read are skipped.
    public func load() {
        guard !isLoaded else { return }
        isLoaded = true
        var loaded: [AuditEntry] = []
        for file in files.reversed() where loaded.count < limit {
            guard let data = try? Data(contentsOf: file) else { continue }
            let decoder = WireFormat.decoder()
            loaded = data.split(separator: UInt8(ascii: "\n")).suffix(limit - loaded.count)
                .compactMap { try? decoder.decode(AuditEntry.self, from: $0) } + loaded
        }
        entries = loaded
    }

    public func clear() {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
        entries = []
        currentFile = nil
    }

    /// The last call with each token that is still in the list.
    public var lastUses: [UUID: Date] {
        entries.reduce(into: [:]) { dates, entry in
            if let id = entry.tokenID { dates[id] = entry.date }
        }
    }

    // MARK: Files

    /// Oldest first.
    private var files: [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func prune(now: Date) {
        guard let oldest = Calendar.current.date(byAdding: .day, value: -Self.days, to: now) else { return }
        for file in files where file.deletingPathExtension().lastPathComponent < Self.day(of: oldest) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func day(of date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    private func append(_ data: Data, to file: URL) throws {
        let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
    }
}
