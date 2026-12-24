import AppKit

// Prints the process that owns the frontmost ordinary window of all apps. A window
// of PROCESS also counts when the user keeps it on top.
// Usage: front PROCESS

let process = CommandLine.arguments.dropFirst().first.flatMap { Int($0) }
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[CFString: Any]] ?? []
let window = list.first { window in
    let level = window[kCGWindowLayer] as? Int
    return level == NSWindow.Level.normal.rawValue
        || level == NSWindow.Level.floating.rawValue && window[kCGWindowOwnerPID] as? Int == process
}

print(window?[kCGWindowOwnerPID] as? Int ?? 0)
