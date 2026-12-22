import AppKit

public extension NSMenuItem {
    /// A menu item that runs a closure.
    static func action(
        _ title: String, symbol: String? = nil, key: String = "", handler: @escaping () -> Void,
    ) -> NSMenuItem {
        let target = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
        item.target = target
        // The target of a menu item is weak.
        item.representedObject = target
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }
}

private final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() {
        handler()
    }
}
