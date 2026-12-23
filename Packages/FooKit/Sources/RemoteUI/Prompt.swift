import SwiftUI

/// Something that waits for the user: its state, its content and its keys.
protocol Prompt: AnyObject {
    /// Shown between the question and the buttons.
    var content: AnyView? { get }
    /// From left to right.
    var buttons: [PromptButton] { get }
    func handle(_ key: PromptKey)
    /// Escape, or another key that closes a window.
    func cancel()
}

enum PromptKey {
    case up, down, left, right
    case submit
    /// Command-Return, where Return alone has another meaning.
    case commit
}

struct PromptButton: Identifiable {
    let id: Int
    let title: String
    /// The key that presses the button, if it is not Return.
    var shortcut: String?
    var isProminent = false
    var isDestructive = false
    let action: () -> Void
}
