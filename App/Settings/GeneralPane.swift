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

    private let appearances: [Appearance] = [.light, .system, .dark]

    var body: some View {
        SettingsPage(title: tr("General")) {
            SettingsSection {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Theme"))
                        .font(.system(size: 13.5))
                    HStack(spacing: 16) {
                        ForEach(appearances, id: \.self) { appearance in
                            ThemeOption(
                                appearance: appearance,
                                isSelected: settings[.appearance] == appearance,
                            ) {
                                settings[.appearance] = appearance
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                SettingsPickerRow(
                    tr("Language"),
                    subtitle: tr("Dialogs provided by macOS change after you reopen Foo."),
                    selection: settings.binding(.language),
                ) {
                    Text(tr("System")).tag(AppLanguage.system)
                    Divider()
                    // Languages are always written in their own language.
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                }
            }

            SettingsSection {
                SettingsToggleRow(tr("Open at login"), isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, isOn in setOpensAtLogin(isOn) }
                SettingsToggleRow(tr("Play sounds"), isOn: settings.binding(.playsSounds))
                if Updater.isEnabled {
                    SettingsToggleRow(tr("Check for updates automatically"), isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { _, isOn in Updater.shared.checksAutomatically = isOn }
                }
            }

            SettingsSection(
                tr("Recent"),
                footer: tr("Files you have saved to a folder are never deleted."),
            ) {
                SettingsPickerRow(tr("Keep recent items for"), selection: settings.binding(.historyDays)) {
                    ForEach([1, 7, 30, 90, 365], id: \.self) { Text(tr("\($0) days")).tag($0) }
                }
                SettingsPickerRow(tr("Keep at most"), selection: settings.binding(.historyLimit)) {
                    ForEach([50, 100, 200, 500], id: \.self) { Text(tr("\($0) items")).tag($0) }
                }
                SettingsRow(
                    tr("Recent items"),
                    subtitle: tr("\(CaptureLibrary.shared.items.count) items"),
                ) {
                    Button(tr("Clear…")) { isConfirmingClear = true }
                        .disabled(CaptureLibrary.shared.items.isEmpty)
                }
            }
        }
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

/// A miniature preview of the settings window in each appearance, with a radio
/// indicator below it.
private struct ThemeOption: View {
    let appearance: Appearance
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 8) {
                preview
                    .frame(width: 112, height: 74)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
                    }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2.5)
                    }
                HStack(spacing: 6) {
                    radio
                    Text(appearance.title)
                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var radio: some View {
        ZStack {
            if isSelected {
                Circle().fill(.tint)
                Circle().fill(.white).frame(width: 5, height: 5)
            } else {
                Circle().strokeBorder(.secondary.opacity(0.55), lineWidth: 1.25)
            }
        }
        .frame(width: 14, height: 14)
    }

    @ViewBuilder private var preview: some View {
        switch appearance {
        case .light: miniature(isDark: false)
        case .dark: miniature(isDark: true)
        case .system:
            miniature(isDark: false)
                .overlay {
                    miniature(isDark: true)
                        .mask { DiagonalSplit() }
                }
        }
    }

    private func miniature(isDark: Bool) -> some View {
        let sidebar = isDark ? Color(red: 0.14, green: 0.14, blue: 0.15) : Color(red: 0.93, green: 0.93, blue: 0.94)
        let canvas = isDark ? Color(red: 0.18, green: 0.18, blue: 0.2) : Color(red: 0.97, green: 0.97, blue: 0.98)
        let card = isDark ? Color(red: 0.23, green: 0.23, blue: 0.25) : Color.white
        let bar = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)
        let subtle = isDark ? Color.white.opacity(0.1) : Color.black.opacity(0.08)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2.5) {
                    Circle().fill(Color.red.opacity(0.85)).frame(width: 4, height: 4)
                    Circle().fill(Color.yellow.opacity(0.85)).frame(width: 4, height: 4)
                    Circle().fill(Color.green.opacity(0.85)).frame(width: 4, height: 4)
                }
                RoundedRectangle(cornerRadius: 2.5).fill(bar).frame(width: 20, height: 5)
                RoundedRectangle(cornerRadius: 2.5).fill(subtle).frame(width: 17, height: 4)
                RoundedRectangle(cornerRadius: 2.5).fill(subtle).frame(width: 19, height: 4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.top, 7)
            .frame(width: 32, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(sidebar)

            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: 24, height: 5)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: 30, height: 4)
                        Spacer(minLength: 0)
                        Capsule().fill(.tint).frame(width: 11, height: 6)
                    }
                    RoundedRectangle(cornerRadius: 2).fill(subtle).frame(width: 44, height: 3.5)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(card, in: .rect(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(subtle, lineWidth: 0.5)
                }
                RoundedRectangle(cornerRadius: 5)
                    .fill(card)
                    .frame(height: 14)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5).strokeBorder(subtle, lineWidth: 0.5)
                    }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(canvas)
        }
    }
}

/// Masks the lower-right diagonal half for the automatic appearance preview.
private nonisolated struct DiagonalSplit: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX * 0.62, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX * 0.34, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private extension Appearance {
    var title: String {
        switch self {
        case .system: tr("System")
        case .light: tr("Light")
        case .dark: tr("Dark")
        }
    }
}
