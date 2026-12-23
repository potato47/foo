import AppKit
import FooCore
import FooUI
import Observation
import SwiftUI
import Updates

/// The menu bar icon and the panel below it.
final class StatusItemController: NSObject {
    private let registry: CommandRegistry
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: FloatingPanel?
    private var monitors: [Any] = []
    private var isShowingMenu = false

    init(registry: CommandRegistry) {
        self.registry = registry
        super.init()
        item.autosaveName = "Foo"
        item.expandedInterfaceDelegate = self
        item.button?.imagePosition = .imageLeading
        item.button?.setAccessibilityTitle(AppInfo.name)
        updateButton()

        let clicks: NSEvent.EventTypeMask = [.rightMouseDown, .leftMouseDown]
        NSEvent.addLocalMonitorForEvents(matching: clicks) { [unowned self] event in
            guard event.window != nil, event.window === item.button?.window else { return event }
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            showMenu()
            return nil
        }
    }

    // MARK: Icon

    /// Shows a running recording with its time instead of the icon.
    private func updateButton() {
        withObservationTracking {
            guard let button = item.button else { return }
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
    private func showMenu() {
        close()
        let menu = NSMenu()
        for module in registry.modules where !module.commands.isEmpty {
            for command in module.commands {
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

        guard let button = item.button else { return }
        isShowingMenu = true
        button.highlight(true)
        // Returns when the menu has closed.
        let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: CGPoint(x: button.bounds.minX, y: bottom), in: button)
        button.highlight(false)
        isShowingMenu = false
        item.expandedInterfaceSession?.cancel()
    }

    // MARK: Panel

    /// Closes the panel, for example because a command starts.
    func close() {
        // First, because ending the session fades the panel out, and a
        // screenshot would show it.
        dismissPanel(animated: false)
        item.expandedInterfaceSession?.cancel()
    }

    /// Shows the panel without a click on the icon.
    func show() {
        showPanel()
    }

    func toggle() {
        if panel == nil { showPanel() } else { close() }
    }

    /// The frame of the icon, or nil while macOS hides it because the menu bar
    /// is full.
    private var visibleFrame: (frame: CGRect, screen: NSScreen)? {
        guard let window = item.button?.window, let screen = window.screen,
              window.occlusionState.contains(.visible), screen.frame.contains(window.frame) else { return nil }
        return (window.frame, screen)
    }

    private func showPanel() {
        guard panel == nil else { return }
        let panel = FloatingPanel(level: .popUpMenu, acceptsKeyboard: true)
        panel.appearsInScreenshots = true
        let anchor = visibleFrame
        guard let screen = anchor?.screen ?? NSScreen.withPointer else { return }
        let anchorFrame = anchor?.frame
            ?? CGRect(x: screen.visibleFrame.maxX, y: screen.visibleFrame.maxY, width: 0, height: 0)

        // The content changes its height, for example when a recording starts.
        // The top edge stays below the menu bar.
        let place = { [weak panel] (size: CGSize) in
            guard let panel else { return }
            let margin = PanelView.margin
            let limits = screen.visibleFrame
            let x = min(
                max(anchorFrame.midX - size.width / 2, limits.minX + 8 - margin),
                limits.maxX - 8 + margin - size.width,
            )
            let top = min(anchorFrame.minY, limits.maxY) - 6 + margin
            panel.setFrame(CGRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        }
        panel.setContent(PanelView(registry: registry, close: { [weak self] in self?.close() }, didResize: place))
        place(panel.frame.size)
        panel.setAccessibilityTitle(AppInfo.name)
        self.panel = panel
        panel.fadeIn(duration: 0.12)
        watchForDismissal()
    }

    private func dismissPanel(animated: Bool) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let panel else { return }
        self.panel = nil
        if animated { panel.fadeOut() } else { panel.orderOut(nil) }
    }

    /// Escape and clicks anywhere else close the panel, like a menu.
    private func watchForDismissal() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close() }
        let inside = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53, event.window === panel else { return event }
                close()
                return nil
            }
            // The system handles a click on the icon itself.
            if event.window !== panel, event.window !== item.button?.window { close() }
            return event
        }
        monitors = [outside, inside].compactMap(\.self)
    }
}

extension StatusItemController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_: NSStatusItem, didBegin _: NSStatusItemExpandedInterfaceSession) {
        // macOS also begins a session for a secondary click.
        guard !isShowingMenu else { return }
        showPanel()
    }

    func statusItemDidEndExpandedInterfaceSession(_: NSStatusItem, animated: Bool) {
        dismissPanel(animated: animated)
    }
}
