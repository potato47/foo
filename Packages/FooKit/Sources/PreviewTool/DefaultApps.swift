import AppKit
import FooCore
import Observation
import UniformTypeIdentifiers

/// The kinds of files for which Foo can be the default app.
enum FileGroup: String, CaseIterable, Identifiable {
    case images, videos, audio, markdown, code

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .images: tr("Images")
        case .videos: tr("Videos")
        case .audio: tr("Audio")
        case .markdown: "Markdown"
        case .code: tr("Code and text")
        }
    }

    /// macOS keeps the default app for each type, and not for all images at once.
    var types: [UTType] {
        switch self {
        case .images: [.png, .jpeg, .heic, .gif, .webP, .tiff, .bmp, .svg]
        case .videos: [.mpeg4Movie, .quickTimeMovie, UTType("com.apple.m4v-video")].compactMap(\.self)
        case .audio: [.mp3, .mpeg4Audio, .wav, .aiff, UTType("org.xiph.flac")].compactMap(\.self)
        case .markdown: [UTType(filenameExtension: "md")].compactMap(\.self)
        // Without HTML, which belongs to the browser.
        case .code: [
                .plainText, .json, .yaml, .xml, .swiftSource, .cSource, .cHeader, .cPlusPlusSource, .objectiveCSource,
                .javaScript, .pythonScript, .shellScript,
            ]
        }
    }
}

/// What this needs of macOS.
protocol DefaultAppRegistry {
    func defaultApp(for type: UTType) -> URL?
    func setDefaultApp(_ app: URL, for type: UTType) async throws
}

struct SystemAppRegistry: DefaultAppRegistry {
    func defaultApp(for type: UTType) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: type)
    }

    func setDefaultApp(_ app: URL, for type: UTType) async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
    }
}

/// Makes Foo the default app, and gives the files back to the app before it.
@Observable
final class DefaultApps {
    private(set) var groups: Set<FileGroup> = []
    /// macOS may ask the user about each type.
    private(set) var isChanging = false
    @ObservationIgnored private let registry: any DefaultAppRegistry
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let foo: URL

    init(
        registry: any DefaultAppRegistry = SystemAppRegistry(),
        settings: SettingsStore = .shared,
        foo: URL = Bundle.main.bundleURL,
    ) {
        self.registry = registry
        self.settings = settings
        self.foo = foo.plain
        refresh()
    }

    func refresh() {
        groups = Set(FileGroup.allCases.filter { $0.types.allSatisfy(isFoo) })
    }

    private func isFoo(_ type: UTType) -> Bool {
        registry.defaultApp(for: type)?.plain == foo
    }

    /// Not registered, because only the switch should change it.
    private func previous(_ type: UTType) -> SettingKey<String> {
        SettingKey("preview.previousApp.\(type.identifier)", default: "")
    }

    func set(_ group: FileGroup, isDefault: Bool) async throws {
        guard !isChanging else { return }
        isChanging = true
        defer {
            isChanging = false
            refresh()
        }
        for type in group.types where isFoo(type) != isDefault {
            if isDefault {
                let app = registry.defaultApp(for: type)
                try await registry.setDefaultApp(foo, for: type)
                settings[previous(type)] = app?.path(percentEncoded: false) ?? ""
            } else {
                let path = settings[previous(type)]
                guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
                    throw FooError.failed(
                        tr("Foo does not know the app before it. Choose one in the Finder, in the info of a file."),
                    )
                }
                try await registry.setDefaultApp(URL(filePath: path), for: type)
            }
        }
    }
}
