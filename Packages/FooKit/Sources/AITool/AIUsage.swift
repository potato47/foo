import FooCore
import Foundation
import Observation
import OSLog

/// What the requests of the last 30 days have used, by day and model.
///
/// Only numbers. Nobody can tell from them what was asked, or by whom.
@Observable
final class AIUsage {
    /// The part of a message of pi-ai that counts.
    nonisolated struct Tokens: Codable, Equatable {
        /// Without what comes from the cache or goes into it.
        var input = 0
        var output = 0
        var cacheRead = 0
        var cacheWrite = 0
    }

    nonisolated struct Total: Codable, Equatable {
        var requests = 0
        var tokens = Tokens()
        /// In US dollars.
        var cost = 0.0

        /// The part of what was sent that the provider had already read. Nil before the first request.
        var cacheHitRate: Double? {
            let sent = tokens.input + tokens.cacheRead + tokens.cacheWrite
            return sent > 0 ? Double(tokens.cacheRead) / Double(sent) : nil
        }

        static func += (total: inout Total, other: Total) {
            total.requests += other.requests
            total.tokens.input += other.tokens.input
            total.tokens.output += other.tokens.output
            total.tokens.cacheRead += other.tokens.cacheRead
            total.tokens.cacheWrite += other.tokens.cacheWrite
            total.cost += other.cost
        }
    }

    private struct Entry: Codable {
        let day: Date
        let model: String
        var total: Total
    }

    /// The last event of a request.
    private struct Event: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                struct Cost: Decodable { let total: Double }
                let input, output, cacheRead, cacheWrite: Int
                let cost: Cost
            }

            let provider, model: String
            let usage: Usage
        }

        let message: Message?
        /// A failure can cost money as well.
        let error: Message?
    }

    nonisolated static let days = 30

    private var entries: [Entry] = []
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let logger = Logger(category: "ai")

    init(file: URL) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            entries = try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            logger.error("The usage is unreadable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The most used model comes first.
    func totals(now: Date = .now) -> [(model: String, total: Total)] {
        let first = Self.firstDay(now)
        return Dictionary(grouping: entries.filter { $0.day >= first }, by: \.model)
            .map { model, entries in (model, entries.reduce(into: Total()) { $0 += $1.total }) }
            .sorted { ($0.total.requests, $1.model) > ($1.total.requests, $0.model) }
    }

    /// Looks at every event, but only the last one of a request counts.
    func record(event: String, now: Date = .now) {
        // Most of them are pieces of an answer, and there are many.
        guard event.hasPrefix(#"{"type":"done""#) || event.hasPrefix(#"{"type":"error""#),
              let event = try? JSONDecoder().decode(Event.self, from: Data(event.utf8)),
              let message = event.message ?? event.error else { return }
        let usage = message.usage
        let total = Total(
            requests: 1, tokens: .init(
                input: usage.input, output: usage.output, cacheRead: usage.cacheRead, cacheWrite: usage.cacheWrite,
            ), cost: usage.cost.total,
        )
        let day = Calendar.current.startOfDay(for: now)
        let model = "\(message.provider)/\(message.model)"
        if let index = entries.firstIndex(where: { $0.day == day && $0.model == model }) {
            entries[index].total += total
        } else {
            entries.removeAll { $0.day < Self.firstDay(now) }
            entries.append(Entry(day: day, model: model, total: total))
        }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private static func firstDay(_ now: Date) -> Date {
        let today = Calendar.current.startOfDay(for: now)
        return Calendar.current.date(byAdding: .day, value: 1 - days, to: today) ?? today
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700],
            )
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        } catch {
            logger.error("Cannot save the usage: \(error.localizedDescription, privacy: .public)")
        }
    }
}
