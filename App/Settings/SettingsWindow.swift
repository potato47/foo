import AppKit
import FooCore
import Observation
import SwiftUI

/// The settings window, with a sidebar like System Settings.
enum SettingsWindow {
    /// The pages of the app itself. Tools add their own.
    enum Page: String, CaseIterable {
        case general, appearance, shortcuts, commandLine, permissions, about
    }

    static func pages(in registry: CommandRegistry) -> [String] {
        Page.allCases.map(\.rawValue) + registry.modules.compactMap { $0.settingsPane?.id }
    }

    static func show(_ page: Page) {
        show(page: page.rawValue)
    }

    static func show(page: String? = nil) {
        if let page { SettingsNavigation.shared.selection = page }
        WindowCoordinator.shared.show(id: "settings") {
            let view = SettingsView(registry: AppDelegate.shared.registry)
            // The split view sets the title only when the page changes.
            let window = NSWindow.hosting(view, title: view.title, size: CGSize(width: 760, height: 560))
            window.minSize = CGSize(width: 680, height: 440)
            window.setFrameAutosaveName("Settings")
            window.collectionBehavior.insert(.fullScreenNone)
            return window
        }
    }
}

@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    var selection: String? = SettingsWindow.Page.general.rawValue
}

private struct SettingsView: View {
    let registry: CommandRegistry
    @State private var navigation = SettingsNavigation.shared

    var title: String {
        sections.joined().first { $0.id == SettingsNavigation.shared.selection }?.title ?? tr("Settings")
    }

    private var sections: [[SettingsPane]] {
        typealias Page = SettingsWindow.Page
        return [
            [
                SettingsPane(id: Page.general.rawValue, title: tr("General"), symbol: "gearshape.fill", tint: .gray) {
                    GeneralPane()
                },
                SettingsPane(
                    id: Page.appearance.rawValue,
                    title: tr("Appearance"),
                    symbol: "paintpalette.fill",
                    tint: .purple,
                ) {
                    AppearancePane()
                },
            ],
            registry.modules.compactMap(\.settingsPane),
            [
                SettingsPane(
                    id: Page.shortcuts.rawValue,
                    title: tr("Keyboard Shortcuts"),
                    symbol: "keyboard.fill",
                    tint: .orange,
                ) {
                    ShortcutsPane()
                },
                SettingsPane(
                    id: Page.commandLine.rawValue,
                    title: tr("Command Line"),
                    symbol: "terminal.fill",
                    tint: .black,
                ) {
                    CommandLinePane()
                },
                SettingsPane(
                    id: Page.permissions.rawValue,
                    title: tr("Permissions"),
                    symbol: "hand.raised.fill",
                    tint: .green,
                ) {
                    PermissionsPane()
                },
            ],
            [
                SettingsPane(id: Page.about.rawValue, title: tr("About"), symbol: "info.circle.fill", tint: .blue) {
                    AboutPane()
                },
            ],
        ]
    }

    var body: some View {
        let sections = sections
        NavigationSplitView {
            List(selection: $navigation.selection) {
                ForEach(sections.indices, id: \.self) { index in
                    Section {
                        ForEach(sections[index]) { pane in
                            Label {
                                Text(pane.title)
                            } icon: {
                                PaneIcon(symbol: pane.symbol, tint: pane.tint)
                            }
                            .tag(pane.id)
                        }
                    }
                }
            }
            // Outside of a SwiftUI scene, the column width alone is not respected.
            .frame(minWidth: 200)
            .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            let pane = sections.joined().first { $0.id == navigation.selection }
            Group { pane?.content() }
                .id(pane?.id)
                .navigationTitle(pane?.title ?? "")
        }
        .environment(registry)
    }
}

/// A white symbol on a colored tile, as in System Settings.
private struct PaneIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(tint.gradient, in: .rect(cornerRadius: 5.5))
    }
}
