import AppKit

// Prints the process that owns the frontmost ordinary window of all apps.

let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[CFString: Any]] ?? []
let window = list.first { $0[kCGWindowLayer] as? Int == NSWindow.Level.normal.rawValue }
print(window?[kCGWindowOwnerPID] as? Int ?? 0)
