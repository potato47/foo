import CaptureUI
import FooCore
import FooUI
import ServiceManagement
import SwiftUI
import Updates

struct GeneralPane: View {
    @State private var settings = SettingsStore.shared
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var checksForUpdates = Updater.shared.checksAutomatically
    @State private var isConfirmingClear = false

    var body: some View {
        Form {
            Section {
                Picker(tr("Language"), selection: settings.binding(.language)) {
                    Text(tr("System")).tag(AppLanguage.system)
                    Divider()
                    // Languages are always written in their own language.
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                }
            } footer: {
                Text(tr("Dialogs provided by macOS change after you reopen Foo."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(tr("Open at login"), isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, isOn in setOpensAtLogin(isOn) }
                Toggle(tr("Play sounds"), isOn: settings.binding(.playsSounds))
                if Updater.isEnabled {
                    Toggle(tr("Check for updates automatically"), isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { _, isOn in Updater.shared.checksAutomatically = isOn }
                }
            }
            Section {
                Picker(tr("Keep recent items for"), selection: settings.binding(.historyDays)) {
                    ForEach([1, 7, 30, 90, 365], id: \.self) { Text(tr("\($0) days")).tag($0) }
                }
                Picker(tr("Keep at most"), selection: settings.binding(.historyLimit)) {
                    ForEach([50, 100, 200, 500], id: \.self) { Text(tr("\($0) items")).tag($0) }
                }
                LabeledContent {
                    Button(tr("Clear…")) { isConfirmingClear = true }
                        .disabled(CaptureLibrary.shared.items.isEmpty)
                } label: {
                    Text(tr("Recent items"))
                    Text(tr("\(CaptureLibrary.shared.items.count) items"))
                }
            } header: {
                Text(tr("Recent"))
            } footer: {
                Text(tr("Files you have saved to a folder are never deleted."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(tr("Clear all recent items?"), isPresented: $isConfirmingClear) {
            Button(tr("Clear"), role: .destructive) { CaptureLibrary.shared.clear() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Screenshots you copied but did not save will be deleted. Saved files are kept."))
        }
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        guard isOn != (service.status == .enabled) else { return }
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            Toast.showError(error.localizedDescription)
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        opensAtLogin = service.status == .enabled
    }
}
