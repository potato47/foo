import AppKit
import FooCore
import FooUI
import Observation
import SwiftUI

/// The settings window, with a flat two-column layout and inline page headers.
enum SettingsWindow {
    /// The pages of the app itself. Tools add their own.
    enum Page: String, CaseIterable {
        case general, shortcuts, commandLine, permissions, about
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
            weak var settingsWindow: NSWindow?
            let view = SettingsView(registry: AppDelegate.shared.registry) { title in
                settingsWindow?.title = title
            }
            let window = NSWindow.hosting(view, title: view.title, size: CGSize(width: 820, height: 600))
            settingsWindow = window
            window.minSize = CGSize(width: 700, height: 480)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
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

private struct SidebarGroup: Identifiable {
    let id: String
    let title: String?
    let panes: [SettingsPane]
}

private struct SettingsView: View {
    let registry: CommandRegistry
    let onTitleChange: (String) -> Void
    @State private var navigation = SettingsNavigation.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var title: String {
        activePane?.title ?? tr("Settings")
    }

    private var groups: [SidebarGroup] {
        typealias Page = SettingsWindow.Page
        let modulePanes = registry.modules.compactMap(\.settingsPane)
        let tools = modulePanes.filter { $0.group == .tools }
        let extensions = modulePanes.filter { $0.group == .extensions }
        return [
            SidebarGroup(id: "top", title: nil, panes: [
                SettingsPane(id: Page.general.rawValue, title: tr("General"), symbol: "gearshape") {
                    GeneralPane()
                },
            ]),
            SidebarGroup(id: "tools", title: tr("Tools"), panes: tools),
            SidebarGroup(id: "extensions", title: tr("Extensions"), panes: extensions),
            SidebarGroup(id: "more", title: tr("More"), panes: [
                SettingsPane(id: Page.shortcuts.rawValue, title: tr("Keyboard Shortcuts"), symbol: "keyboard") {
                    ShortcutsPane()
                },
                SettingsPane(id: Page.commandLine.rawValue, title: tr("Command Line"), symbol: "terminal") {
                    CommandLinePane()
                },
                SettingsPane(id: Page.permissions.rawValue, title: tr("Permissions"), symbol: "hand.raised") {
                    PermissionsPane()
                },
                SettingsPane(id: Page.about.rawValue, title: tr("About"), symbol: "info.circle") {
                    AboutPane()
                },
            ]),
        ]
        .filter { !$0.panes.isEmpty }
    }

    private var activePane: SettingsPane? {
        let all = groups.flatMap(\.panes)
        return all.first { $0.id == navigation.selection } ?? all.first
    }

    var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        let groups = groups
        let pane = activePane
        HStack(spacing: 0) {
            sidebar(groups: groups, selectedID: pane?.id, palette: palette)
            Rectangle()
                .fill(palette.divider)
                .frame(width: 1 / max(displayScale, 1))
            Group { pane?.content() }
                .id(pane?.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(registry)
        // Mission Control, Window menu, and e2e tests still read NSWindow.title.
        .onChange(of: pane?.title, initial: true) { _, newTitle in
            if let newTitle { onTitleChange(newTitle) }
        }
    }

    private func sidebar(groups: [SidebarGroup], selectedID: String?, palette: SettingsPalette) -> some View {
        VStack(spacing: 0) {
            // Leaves clear space for the window traffic lights and dragging.
            WindowDragHandle()
                .frame(height: 40)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            if let title = group.title {
                                Text(verbatim: title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 5)
                            }
                            ForEach(group.panes) { pane in
                                SidebarRow(
                                    pane: pane,
                                    isSelected: pane.id == selectedID,
                                    palette: palette,
                                ) {
                                    navigation.selection = pane.id
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(palette.sidebar)
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let palette: SettingsPalette
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 16, weight: .regular))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.primary)
                    .frame(width: 22, alignment: .center)
                Text(verbatim: pane.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .background(
                isSelected ? palette.selection : isHovered ? palette.hover : .clear,
                in: .rect(cornerRadius: 10),
            )
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
