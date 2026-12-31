import AppKit

public extension NSWindow {
    private static let captured = NSHashTable<NSWindow>.weakObjects()

    /// Whether screenshots and recordings show this window like those of other
    /// apps. Foo leaves out the others of its own, such as panels and the selection,
    /// which would be in the way.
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
