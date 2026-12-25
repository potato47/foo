import AppKit
import CaptureEngine
import FooCore
import FooProtocol
import FooUI
import SwiftUI
import UniformTypeIdentifiers

/// The recent captures in the panel, and what the tools for the
/// screen have in common on the command line.
public final class LibraryModule: FooModule {
    public let id = "library"
    public let commands: [FooCommand] = []

    /// How each kind of capture is opened. The tools set this.
    private let open: (CaptureItem) -> Void

    public init(open: @escaping (CaptureItem) -> Void) {
        self.open = open
        CaptureLibrary.shared.prune()
    }

    public var panelSection: AnyView? {
        AnyView(RecentCaptures(library: .shared, open: open))
    }

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.historyLimit)
        settings.register(.historyDays)
        settings.register(.showsThumbnail)
        settings.register(.fileNameTemplate)
        registerLists(of: ScreenshotAPI.self, .screenshot, with: router)
        registerLists(of: RecordingAPI.self, .recording, with: router)
    }

    /// What each tool that captures the screen offers.
    private func registerLists<Tool: APITool>(
        of _: Tool.Type, _ kind: CaptureItem.Kind, with router: RemoteRouter,
    ) {
        router.handle(ListWindowsCommand<Tool>.self) { _ in
            try await PermissionCenter.shared.require(.screenRecording)
            return ScreenContent.visibleWindows(including: NSWindow.windowsInCaptures).map {
                WindowInfo(id: $0.id, app: $0.app, title: $0.title, frame: ScreenRect($0.frame))
            }
        }
        router.handle(ListDisplaysCommand<Tool>.self) { _ in
            let mainHeight = NSScreen.screens[0].frame.height
            return NSScreen.screens.enumerated().map { index, screen in
                DisplayInfo(
                    id: screen.displayID, name: screen.localizedName,
                    frame: ScreenRect(DisplayGeometry.flip(screen.frame, mainHeight: mainHeight)),
                    scale: screen.backingScaleFactor, isMain: index == 0,
                )
            }
        }
        router.handle(HistoryCommand<Tool>.self) { command in
            CaptureLibrary.shared.prune()
            return CaptureLibrary.shared.items.filter { $0.kind == kind }.prefix(max(0, command.limit)).map(\.entry)
        }
    }
}

private struct RecentCaptures: View {
    let library: CaptureLibrary
    let open: (CaptureItem) -> Void
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        if !library.items.isEmpty {
            PanelCard(tr("Recent")) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(library.items.prefix(20)) { item in
                            RecentCapture(item: item, library: library) {
                                registry.willRun(item.id.uuidString, false)
                                open(item)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollClipDisabled()
                .frame(height: 58)
                .mask { Rectangle().padding(.horizontal, -14).padding(.vertical, -10) }
            }
            .clipShape(.rect(cornerRadius: PanelMetrics.cardRadius))
        }
    }
}

private struct RecentCapture: View {
    let item: CaptureItem
    let library: CaptureLibrary
    let open: () -> Void
    @State private var image: NSImage?

    var body: some View {
        Button(action: open) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: 82, height: 58)
            .overlay(alignment: .bottomTrailing) {
                if item.kind == .recording {
                    Image(systemName: "video.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.5), in: .circle)
                        .padding(3)
                }
            }
            .clipShape(.rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)) }
        }
        .buttonStyle(PanelButtonStyle())
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button(tr("Open"), systemImage: "arrow.up.forward.app", action: open)
            Button(tr("Copy"), systemImage: "doc.on.doc", action: copy)
            Button(tr("Show in Finder"), systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Divider()
            Button(tr("Remove from Recent"), systemImage: "minus.circle") { library.remove(item) }
        }
        .task(id: item.id) { image = await library.thumbnail(for: item) }
        .accessibilityLabel(item.url.lastPathComponent)
        .help(item.url.lastPathComponent)
    }

    /// Copies the image together with the file, so that both editors and the
    /// Finder can paste it.
    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let entry = NSPasteboardItem()
        entry.setString(item.url.absoluteString, forType: .fileURL)
        if item.kind == .screenshot, let image = try? ImageFile.read(item.url),
           let data = try? ImageFile.data(image, format: .png) {
            entry.setData(data, forType: .png)
        }
        pasteboard.writeObjects([entry])
    }
}
