import AppKit
import CaptureEngine
import FooCore
import FooUI
import SwiftUI

public extension SettingKey where Value == String {
    static var screenshotFolder: Self {
        .init("screenshot.folder", default: "~/Pictures/Foo")
    }

    static var recordingFolder: Self {
        .init("recording.folder", default: "~/Movies/Foo")
    }

    static var fileNameTemplate: Self {
        .init("capture.fileName", default: FileNaming.defaultTemplate) {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
}

public extension SettingsStore {
    /// The folder of a setting with `~` expanded.
    func folder(_ key: SettingKey<String>) -> URL {
        URL(filePath: (self[key] as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }
}

/// A row that shows a folder and lets the user choose another one.
public struct FolderPicker: View {
    private let title: String
    private let key: SettingKey<String>
    @State private var settings = SettingsStore.shared

    public init(_ title: String, key: SettingKey<String>) {
        self.title = title
        self.key = key
    }

    public var body: some View {
        SettingsRow(title) {
            HStack(spacing: 10) {
                Text((settings[key] as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button(tr("Choose…"), action: choose)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.folder(key)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings[key] = (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}
