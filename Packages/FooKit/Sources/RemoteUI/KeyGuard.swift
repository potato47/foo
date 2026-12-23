import Foundation

/// Ignores the keyboard until it has been quiet for a moment.
///
/// A panel can appear while the user types somewhere else. What was meant for
/// the other app must not answer the question.
struct KeyGuard {
    static let quietTime: TimeInterval = 0.5

    private var lastKey: TimeInterval
    private var isOpen = false

    /// Times are in seconds since the system started, as in `NSEvent`.
    init(from time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastKey = time
    }

    /// Asking again about the same key gives the same result.
    mutating func accepts(at time: TimeInterval) -> Bool {
        if !isOpen {
            isOpen = time - lastKey >= Self.quietTime
            lastKey = max(lastKey, time)
        }
        return isOpen
    }
}
