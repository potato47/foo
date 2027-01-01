import Foundation

/// Lets one after another take its turn, in the order they came: questions on the
/// screen, or texts that are read aloud.
public final class TurnQueue {
    private var isBusy = false
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

    public init() {}

    public func run<Value>(_ body: () async throws -> Value) async throws -> Value {
        try await enter()
        defer { leave() }
        return try await body()
    }

    private func enter() async throws {
        try Task.checkCancellation()
        guard isBusy else {
            isBusy = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiting.append((id, $0)) }
        } onCancel: {
            Task { @MainActor in self.giveUp(id) }
        }
    }

    /// The next one takes over without a gap in which another could enter.
    private func leave() {
        if waiting.isEmpty {
            isBusy = false
        } else {
            waiting.removeFirst().continuation.resume()
        }
    }

    private func giveUp(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
