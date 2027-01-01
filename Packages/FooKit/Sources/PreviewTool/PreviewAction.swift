import AppKit

/// What a key does in the window.
enum PreviewAction: Equatable {
    /// Goes to another file, or opens and closes a folder in the list.
    case step(Int)
    /// Goes to another file in any case.
    case file(Int)
    case close, stop
    case togglePlay
    /// In seconds.
    case seek(Double)
    case frame(Int)
    case zoomIn, zoomOut, actualSize, fit
    case find, findNext, findPrevious
    /// Hides the find bar. Without one, Escape closes the window.
    case dismiss

    /// `characters` are without modifiers, so that they follow the keyboard layout.
    init?(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags, isMedia: Bool) {
        let command = modifiers == .command
        switch (keyCode, characters) {
        case (123, _), (124, _):
            let offset = keyCode == 123 ? -1 : 1
            if command {
                self = .file(offset)
            } else if modifiers.isEmpty {
                self = isMedia ? .seek(Double(offset) * 5) : .step(offset)
            } else {
                return nil
            }
        case (49, _) where modifiers.isEmpty: self = isMedia ? .togglePlay : .close
        case (53, _) where modifiers.isEmpty: self = .dismiss
        case (_, ",") where modifiers.isEmpty && isMedia: self = .frame(-1)
        case (_, ".") where modifiers.isEmpty && isMedia: self = .frame(1)
        case (_, "=") where command, (_, "+") where modifiers.contains(.command): self = .zoomIn
        case (_, "-") where command: self = .zoomOut
        case (_, "0") where command: self = .actualSize
        case (_, "9") where command: self = .fit
        case (_, "f") where command: self = .find
        case (_, "g") where command: self = .findNext
        case (_, "g") where modifiers == [.command, .shift], (_, "G") where modifiers == [.command, .shift]:
            self = .findPrevious
        default: return nil
        }
    }
}
