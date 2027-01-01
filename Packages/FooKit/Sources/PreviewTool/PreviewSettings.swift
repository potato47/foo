import FooCore
import FooUI
import SwiftUI

struct PreviewSettingsView: View {
    @State private var settings = SettingsStore.shared
    @State private var apps = DefaultApps()

    var body: some View {
        Form {
            Section {
                ForEach(FileGroup.allCases) { group in
                    Toggle(group.title, isOn: Binding {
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
                }
                .disabled(apps.isChanging)
            } header: {
                Text(tr("Open with Foo by default"))
            } footer: {
                Text(tr("Turning it off gives the files back to the app that opened them before."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(tr("Show folders as"), selection: settings.binding(.previewFolderLayout)) {
                    Text(tr("Icons")).tag(FolderLayout.icons)
                    Text(tr("List")).tag(FolderLayout.list)
                }
                Toggle(tr("Wrap long lines"), isOn: settings.binding(.previewWrapsLines))
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            apps.refresh()
        }
    }
}
