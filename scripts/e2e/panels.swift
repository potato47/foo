import AppKit

// Prints how many questions of `foo ui` a process shows.
// Usage: panels PROCESS

let process = CommandLine.arguments.dropFirst().first.flatMap { Int($0) }
let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
print(list.count { window in
    window[kCGWindowOwnerPID] as? Int == process
        && window[kCGWindowLayer] as? Int == NSWindow.Level.modalPanel.rawValue
})
