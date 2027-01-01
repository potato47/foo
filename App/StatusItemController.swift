import AppKit
import FooCore
import FooUI
import Observation
import SwiftUI
import Updates

/// The menu bar icon of Foo, its panel and its menu.
final class StatusItemController {
    private let registry: CommandRegistry
    private let icon = StatusItemPanel(autosaveName: "Foo")

    init(registry: CommandRegistry, openFiles: @escaping ([URL]) -> Void) {
        self.registry = registry
        icon.didReceiveFiles = openFiles
        icon.content = .init(
            margin: PanelView.margin,
            menu: { [unowned self] in menu },
            panel: { [unowned self] in makePanel() },
        )
        icon.item.button?.setAccessibilityTitle(AppInfo.name)
        updateButton()
    }

    // MARK: Icon

    /// Shows a running recording with its time instead of the icon.
    private func updateButton() {
        withObservationTracking {
            guard let button = icon.item.button else { return }
            if let indicator = registry.modules.lazy.compactMap(\.statusIndicator).first {
                let color: NSColor = indicator.isPaused ? .secondaryLabelColor : .systemRed
                let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                    .applying(.init(paletteColors: [.white, color]))
                button.image = NSImage(systemSymbolName: indicator.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration)
                button.attributedTitle = NSAttributedString(string: " \(indicator.text)", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium),
                ])
                button.setAccessibilityValue(indicator.text)
            } else {
                button.image = MenuBarIcon.image
                button.title = ""
                button.setAccessibilityValue(nil)
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateButton() }
        }
    }

    // MARK: Menu

    /// The most important actions for a secondary click.
    private var menu: NSMenu {
        let menu = NSMenu()
        for commands in registry.modules.map({ $0.commands.filter(\.isInMenu) }) where !commands.isEmpty {
            for command in commands {
                let entry = NSMenuItem
                    .action(command.title, symbol: command.symbol) { [registry] in registry.run(command.id) }
                if let hotKey = registry
                    .hotKey(for: command) { entry.badge = NSMenuItemBadge(string: hotKey.displayText) }
                menu.addItem(entry)
            }
            menu.addItem(.separator())
        }
        if let version = Updater.shared.availableVersion {
            menu.addItem(.action(tr("Update to Foo \(version)…"), symbol: "arrow.down.circle") {
                Updater.shared.checkForUpdates()
            })
        }
        menu.addItem(.action(tr("Settings…"), symbol: "gearshape") { SettingsWindow.show() })
        menu.addItem(.action(tr("Quit Foo"), symbol: "power") { NSApp.terminate(nil) })
        return menu
    }

    // MARK: Panel

    /// Closes the panel, for example because a command starts.
    func close() {
        icon.close()
    }

    /// Shows the panel without a click on the icon.
    func show() {
        icon.show()
    }

    func toggle() {
        icon.toggle()
    }

    private func makePanel() -> FloatingPanel {
        let panel = FloatingPanel(level: .popUpMenu, acceptsKeyboard: true)
        panel.appearsInScreenshots = true
        // The content changes its height, for example when a recording starts.
        panel.setContent(PanelView(
            registry: registry,
            close: { [weak self] in self?.close() },
            didResize: { [weak self] in self?.icon.place($0) },
        ))
        panel.setAccessibilityTitle(AppInfo.name)
        return panel
    }
}
