import AppKit
import FooCore
import FooUI
import Observation
import Updates

/// The menu bar menus. They are visible only while a window is open, but their
/// key equivalents are needed in every text field.
enum MainMenu {
    static func install() {
        withObservationTracking {
            NSApp.mainMenu = make()
        } onChange: {
            // Rebuild after the language has changed.
            Task { @MainActor in install() }
        }
    }

    private static func make() -> NSMenu {
        let menu = NSMenu()
        let updates: [NSMenuItem] = Updater.isEnabled
            ? [.action(tr("Check for Updates…")) { Updater.shared.checkForUpdates() }] : []
        menu.addItem(submenu(AppInfo.name, [
            .action(tr("About Foo")) { SettingsWindow.show(.about) },
        ] + updates + [
            .separator(),
            .action(tr("Settings…"), key: ",") { SettingsWindow.show() },
            .separator(),
            item(tr("Hide Foo"), #selector(NSApplication.hide), "h"),
            item(tr("Hide Others"), #selector(NSApplication.hideOtherApplications), "h", [.command, .option]),
            item(tr("Show All"), #selector(NSApplication.unhideAllApplications)),
            .separator(),
            item(tr("Quit Foo"), #selector(NSApplication.terminate), "q"),
        ]))
        menu.addItem(submenu(tr("File"), [
            .action(tr("Open…"), key: "o") { AppDelegate.shared.registry.run("preview.open") },
            .separator(),
            item(tr("Close Window"), #selector(NSWindow.performClose), "w"),
        ]))
        menu.addItem(submenu(tr("Edit"), [
            item(tr("Undo"), Selector(("undo:")), "z"),
            item(tr("Redo"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(tr("Cut"), #selector(NSText.cut), "x"),
            item(tr("Copy"), #selector(NSText.copy(_:)), "c"),
            item(tr("Paste"), #selector(NSText.paste), "v"),
            item(tr("Select All"), #selector(NSText.selectAll), "a"),
        ]))
        let window = submenu(tr("Window"), [
            item(tr("Minimize"), #selector(NSWindow.performMiniaturize), "m"),
            item(tr("Zoom"), #selector(NSWindow.performZoom)),
        ])
        menu.addItem(window)
        NSApp.windowsMenu = window.submenu
        return menu
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(title: title)
        item.submenu?.items = items
        return item
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
