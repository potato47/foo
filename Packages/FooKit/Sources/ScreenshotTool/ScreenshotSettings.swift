import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import FooUI
import SwiftUI

extension ImageFormat: SettingValue {}

extension SettingKey where Value == ImageFormat {
    static var screenshotFormat: Self {
        .init("screenshot.format", default: .png)
    }
}

extension SettingKey where Value == ColorFormat {
    static var colorFormat: Self {
        .init("color.format", default: .hex)
    }
}

extension SettingKey where Value == Int {
    static var screenshotDelay: Self {
        .init("screenshot.delay", default: 0, oneOf: [0, 3, 5, 10])
    }
}

extension SettingKey where Value == Bool {
    static var screenshotCopies: Self {
        .init("screenshot.copy", default: true)
    }

    static var screenshotSaves: Self {
        .init("screenshot.save", default: true)
    }

    static var screenshotCursor: Self {
        .init("screenshot.cursor", default: false)
    }

    static var screenshotShadow: Self {
        .init("screenshot.shadow", default: true)
    }
}

struct ScreenshotSettingsView: View {
    @State private var settings = SettingsStore.shared

    var body: some View {
        SettingsPage(title: tr("Screenshots")) {
            SettingsSection(
                footer: tr("Placeholders: \(FileNaming.tokens.joined(separator: "  "))"),
            ) {
                FolderPicker(tr("Save to"), key: .screenshotFolder)
                SettingsPickerRow(tr("Format"), selection: settings.binding(.screenshotFormat)) {
                    Text(verbatim: "PNG").tag(ImageFormat.png)
                    Text(verbatim: "JPEG").tag(ImageFormat.jpeg)
                    Text(verbatim: "HEIC").tag(ImageFormat.heic)
                }
                SettingsRow(tr("File name")) {
                    TextField(tr("File name"), text: settings.binding(.fileNameTemplate))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }
            }
            SettingsSection(tr("After capturing a window or screen")) {
                SettingsToggleRow(tr("Copy to clipboard"), isOn: settings.binding(.screenshotCopies))
                SettingsToggleRow(tr("Save to folder"), isOn: settings.binding(.screenshotSaves))
                SettingsToggleRow(tr("Show floating thumbnail"), isOn: settings.binding(.showsThumbnail))
            }
            SettingsSection(tr("Capture")) {
                SettingsPickerRow(tr("Timer"), selection: settings.binding(.screenshotDelay)) {
                    Text(tr("None")).tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text(tr("\($0) seconds")).tag($0) }
                }
                SettingsToggleRow(tr("Include the pointer"), isOn: settings.binding(.screenshotCursor))
                SettingsToggleRow(tr("Include window shadows"), isOn: settings.binding(.screenshotShadow))
            }
            SettingsSection(tr("Color picker")) {
                SettingsPickerRow(tr("Copy colors as"), selection: settings.binding(.colorFormat)) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
            }
        }
    }
}
