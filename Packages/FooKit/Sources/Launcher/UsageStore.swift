import FooCore
import FooProtocol
import Foundation
import OSLog

/// Remembers what was opened from the search field, only on this Mac.
final class UsageStore {
    struct Usage: Codable, Equatable {
        /// The number of times, where older ones count less.
        var weight: Double
        var date: Date

        func weight(at now: Date) -> Double {
            weight * pow(0.5, max(0, now.timeIntervalSince(date)) / UsageStore.halfLife)
        }
    }

    private nonisolated static let halfLife: TimeInterval = 14 * 86400

    private let url: URL
    private var usages: [String: Usage] = [:]
    private let logger = Logger(category: "launcher")

    init(url: URL = AppIdentity.current.supportDirectory.appending(path: "launcher.json")) {
        self.url = url
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            usages = try WireFormat.decoder().decode([String: Usage].self, from: data)
        } catch {
            logger.error("Usage is unreadable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// How often and how recently something was opened. Zero means never.
    func weight(of id: String, at now: Date = .now) -> Double {
        usages[id]?.weight(at: now) ?? 0
    }

    func record(_ id: String, at now: Date = .now) {
        usages[id] = Usage(weight: weight(of: id, at: now) + 1, date: now)
        // Apps that are gone and things used once long ago are forgotten.
        usages = usages.filter { $0.value.weight(at: now) > 0.02 }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            )
            try WireFormat.encoder().encode(usages).write(to: url, options: .atomic)
        } catch {
            logger.error("Cannot save usage: \(error.localizedDescription, privacy: .public)")
        }
    }
}
