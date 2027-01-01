import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Shows files of any kind, without changing them.
public final class PreviewModule: FooModule {
    public let id = "preview"

    private let tools: PreviewTools
    private var windows: [PreviewWindow] = []

    public init(tools: PreviewTools) {
        self.tools = tools
    }

    public private(set) lazy var commands: [FooCommand] = [
        FooCommand(
            id: "preview.selection", title: tr("Preview Finder Selection"), symbol: "eye",
            hotKey: HotKey(settingText: "opt+cmd+7"),
        ) { [self] in try await open(FinderSelection.files()) },
        FooCommand(
            id: "preview.open", title: tr("Open File…"), panelTitle: { tr("Preview File") },
            symbol: "doc.viewfinder", isInPanel: true,
        ) { [self] in
            try await choose()
        },
    ]

    private func choose() async throws {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // Foo may have no other window, and is then not in front.
        NSApp.activate()
        guard await panel.begin() == .OK, !panel.urls.isEmpty else { throw FooError.cancelled }
        try await open(panel.urls)
    }

    /// Shows the files in one window, or brings back the one that has them.
    public func open(_ urls: [URL]) async throws {
        let urls = urls.map(\.plain)
        guard !urls.isEmpty else { throw FooError.invalid(tr("There is no file to open.")) }
        for url in urls {
            let path = url.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path) else {
                throw FooError.invalid(tr("“\(path)” does not exist."))
            }
        }
        let size = await PreviewWindow.size(for: urls)
        if let window = windows.first(where: { $0.session.matches(urls) }) { return window.bringToFront() }
        windows.append(PreviewWindow(PreviewSession(urls), size: size, tools: tools) { [weak self] window in
            self?.windows.removeAll { $0 === window }
        })
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Preview"), symbol: "eye", group: .tools) { PreviewSettingsView() }
    }

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.previewFolderLayout)
        settings.register(.previewWrapsLines)
        router.handle(OpenPreviewCommand.self) { [self] command in
            try await open(command.paths.map { try URL(remotePath: $0) })
            return Acknowledgement()
        }
    }
}
