import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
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
        Form {
            Section {
                FolderPicker(tr("Save to"), key: .screenshotFolder)
                Picker(tr("Format"), selection: settings.binding(.screenshotFormat)) {
                    Text(verbatim: "PNG").tag(ImageFormat.png)
                    Text(verbatim: "JPEG").tag(ImageFormat.jpeg)
                    Text(verbatim: "HEIC").tag(ImageFormat.heic)
                }
                LabeledContent(tr("File name")) {
                    TextField(tr("File name"), text: settings.binding(.fileNameTemplate))
                        .labelsHidden()
                        .frame(maxWidth: 260)
                }
            } footer: {
                Text(tr("Placeholders: \(FileNaming.tokens.joined(separator: "  "))"))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(tr("Copy to clipboard"), isOn: settings.binding(.screenshotCopies))
                Toggle(tr("Save to folder"), isOn: settings.binding(.screenshotSaves))
                Toggle(tr("Show floating thumbnail"), isOn: settings.binding(.showsThumbnail))
            } header: {
                Text(tr("After capturing a window or screen"))
            }
            Section {
                Picker(tr("Timer"), selection: settings.binding(.screenshotDelay)) {
                    Text(tr("None")).tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text(tr("\($0) seconds")).tag($0) }
                }
                Toggle(tr("Include the pointer"), isOn: settings.binding(.screenshotCursor))
                Toggle(tr("Include window shadows"), isOn: settings.binding(.screenshotShadow))
            } header: {
                Text(tr("Capture"))
            }
            Section {
                Picker(tr("Copy colors as"), selection: settings.binding(.colorFormat)) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
            } header: {
                Text(tr("Color picker"))
            }
        }
        .formStyle(.grouped)
    }
}
