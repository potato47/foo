import FooCore
import FooUI
import SwiftUI

struct PreviewSettingsView: View {
    @State private var settings = SettingsStore.shared
    @State private var apps = DefaultApps()

    var body: some View {
        SettingsPage(title: tr("Preview")) {
            SettingsSection(
                tr("Open with Foo by default"),
                footer: tr("Turning it off gives the files back to the app that opened them before."),
            ) {
                ForEach(FileGroup.allCases) { group in
                    SettingsToggleRow(group.title, isOn: Binding {
                        apps.groups.contains(group)
                    } set: { isDefault in
                        Task {
                            do {
                                try await apps.set(group, isDefault: isDefault)
                            } catch {
                                Toast.showError(error.localizedDescription)
                            }
                        }
                    })
                    .disabled(apps.isChanging)
                }
            }
            SettingsSection {
                SettingsRow(tr("Show folders as")) {
                    SettingsSegmentedControl(
                        selection: settings.binding(.previewFolderLayout),
                        options: [
                            .init(tr("Icons"), value: .icons),
                            .init(tr("List"), value: .list),
                        ],
                        isPill: false,
                    )
                }
                SettingsToggleRow(tr("Wrap long lines"), isOn: settings.binding(.previewWrapsLines))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            apps.refresh()
        }
    }
}
