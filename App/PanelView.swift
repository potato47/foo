import FooCore
import FooUI
import SwiftUI
import Updates

/// The panel below the menu bar icon, with one section for each tool.
struct PanelView: View {
    /// Space around the cards for the shadow of the glass.
    static let margin: CGFloat = 24

    let registry: CommandRegistry
    let close: () -> Void
    let didResize: (CGSize) -> Void

    var body: some View {
        GlassEffectContainer(spacing: PanelMetrics.spacing) {
            VStack(spacing: PanelMetrics.spacing) {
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

    private var footer: some View {
        HStack {
            Button {
                close()
                SettingsWindow.show()
            } label: {
                Label(tr("Settings…"), systemImage: "gearshape")
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .panelGlass(in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(PanelButtonStyle())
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
}
