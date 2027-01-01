import FooCore
import FooUI
import Launcher
import Plugins
import SwiftUI
import Updates

/// The panel below the menu bar icon: what is going on, the commands that the user
/// has chosen, and what the tools have to show.
struct PanelView: View {
    /// Space around the cards for the shadow of the glass.
    static let margin: CGFloat = 24

    let registry: CommandRegistry
    let close: () -> Void
    let didResize: (CGSize) -> Void

    var body: some View {
        GlassEffectContainer(spacing: PanelMetrics.spacing) {
            VStack(spacing: PanelMetrics.spacing) {
                search
                ForEach(registry.modules.indices, id: \.self) { registry.modules[$0].panelStatus }
                PanelCommands()
                ForEach(registry.modules.indices, id: \.self) { registry.modules[$0].panelSection }
                footer
            }
            .frame(width: PanelMetrics.width)
        }
        .padding(Self.margin)
        .environment(registry)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: didResize)
    }

    /// Opens the search field, which has all commands.
    @ViewBuilder private var search: some View {
        if let command = registry.command(LauncherModule.showCommand) {
            Button { registry.run(command.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: command.symbol)
                    Text(verbatim: command.title)
                    Spacer()
                    if let hotKey = registry.hotKey(for: command) {
                        Text(verbatim: hotKey.displayText).font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .panelGlass(in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(PanelButtonStyle())
            .accessibilityLabel(command.title)
        }
    }

    private var footer: some View {
        HStack {
            footerButton(tr("Settings…"), symbol: "gearshape") {
                close()
                SettingsWindow.show()
            }
            footerButton(tr("Plugins"), symbol: "puzzlepiece.extension") {
                registry.run(PluginsModule.manageCommand)
            }
            Spacer()
            if let version = Updater.shared.availableVersion {
                Button {
                    close()
                    Updater.shared.checkForUpdates()
                } label: {
                    Label(tr("Update to Foo \(version)…"), systemImage: "arrow.down.circle")
                        .lineLimit(1)
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .panelGlass(in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(PanelButtonStyle())
            }
            Menu {
                Button(tr("Keyboard Shortcuts…"), systemImage: "keyboard") {
                    close()
                    SettingsWindow.show(.shortcuts)
                }
                Button(tr("About Foo"), systemImage: "info.circle") {
                    close()
                    SettingsWindow.show(.about)
                }
                if Updater.isEnabled {
                    Button(tr("Check for Updates…"), systemImage: "arrow.down.circle") {
                        close()
                        Updater.shared.checkForUpdates()
                    }
                }
                Divider()
                Button(tr("Quit Foo"), systemImage: "power") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 34, height: 34)
                    .panelGlass(in: .circle)
                    .contentShape(.circle)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PanelButtonStyle())
            .fixedSize()
            .accessibilityLabel(tr("More"))
        }
    }

    /// Without its title while there is an update, which needs the space.
    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if Updater.shared.availableVersion == nil {
                    Label(title, systemImage: symbol).padding(.horizontal, 14)
                } else {
                    Image(systemName: symbol).frame(width: 34)
                }
            }
            .frame(height: 34)
            .panelGlass(in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(PanelButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}
