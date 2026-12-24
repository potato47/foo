import AppKit

public extension NSWindow {
    private static let captured = NSHashTable<NSWindow>.weakObjects()

    /// Whether screenshots and recordings show this window like those of other
    /// apps, because its content belongs to the user. Foo leaves out the others of
    /// its own.
    var appearsInCaptures: Bool {
        get { Self.captured.contains(self) }
        set { if newValue { Self.captured.add(self) } else { Self.captured.remove(self) } }
    }

    /// The visible windows that appear in captures, with their sheets.
    static var windowsInCaptures: Set<CGWindowID> {
        let windows = captured.allObjects.filter(\.isVisible).flatMap { [$0] + $0.sheets }
        return Set(windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
    }
}
