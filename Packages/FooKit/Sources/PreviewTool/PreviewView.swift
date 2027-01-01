import AppKit
import FooCore
import FooUI
import SwiftUI

/// What other tools do with a file. The app connects them.
public struct PreviewTools {
    let annotate: (URL) -> Void
    let copyText: (URL) async throws -> Void
    let trim: (URL) -> Void

    public init(
        annotate: @escaping (URL) -> Void, copyText: @escaping (URL) async throws -> Void,
        trim: @escaping (URL) -> Void,
    ) {
        self.annotate = annotate
        self.copyText = copyText
        self.trim = trim
    }
}

struct PreviewView: View {
    @Bindable var session: PreviewSession
    let tools: PreviewTools
    @State private var settings = SettingsStore.shared

    var body: some View {
        NavigationSplitView(columnVisibility: Binding {
            session.showsSidebar ? .all : .detailOnly
        } set: {
            session.showsSidebar = $0 != .detailOnly
        }) {
            PreviewSidebar(session: session)
                .navigationSplitViewColumnWidth(min: 160, ideal: 220, max: 400)
        } detail: {
            VStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer
            }
            .toolbar { toolbar }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            session.open(files)
            return !files.isEmpty
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        let url = session.current.url
        Group {
            switch session.kind {
            case nil: Color.clear
            case .folder: FolderContent(session: session)
            case .image: ImageContent(session: session, url: url)
            case .video, .audio: MediaContent(session: session, url: url, isVideo: session.kind == .video)
            case .markdown, .text: TextContent(session: session, url: url)
            case .document: DocumentContent(url: url)
            case .other: FileInfo(entry: session.current)
            }
        }
        .id(session.version)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(verbatim: (session.details + size).joined(separator: " · "))
                .lineLimit(1)
                .truncationMode(.middle)
            if let zoom = session.zoom {
                Button {
                    _ = session.perform(abs(zoom - 1) < 0.005 ? .fit : .actualSize)
                } label: {
                    Text(verbatim: "\(Int((zoom * 100).rounded()))%").monospacedDigit()
                }
                .buttonStyle(.link)
                .help(tr("Actual Size or Fit Window"))
            }
            Spacer()
            if let position = session.position {
                Text(verbatim: "\(position.index) / \(position.count)").monospacedDigit()
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    private var size: [String] {
        session.current.size.map { [$0.formatted(.byteCount(style: .file))] } ?? []
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            // Outside of a SwiftUI scene, the split view has no button of its own.
            Button(tr("Files"), systemImage: "sidebar.left") { session.showsSidebar.toggle() }
            Button(tr("Previous File"), systemImage: "chevron.left") { _ = session.perform(.file(-1)) }
            Button(tr("Next File"), systemImage: "chevron.right") { _ = session.perform(.file(1)) }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            actions
            FileMenu(url: session.current.url, isText: isText)
                .id(session.current.url)
        }
    }

    private var isText: Bool {
        session.kind == .text || session.kind == .markdown
    }

    @ViewBuilder private var actions: some View {
        let url = session.current.url
        switch session.kind {
        case .folder:
            Picker(tr("Layout"), selection: settings.binding(.previewFolderLayout)) {
                Label(tr("Icons"), systemImage: "square.grid.2x2").tag(FolderLayout.icons)
                Label(tr("List"), systemImage: "list.bullet").tag(FolderLayout.list)
            }
            .pickerStyle(.segmented)
        case .image where PreviewImage.isBitmap(url):
            Button(tr("Annotate"), systemImage: "pencil.tip.crop.circle") { tools.annotate(url) }
            Button(tr("Copy Text"), systemImage: "text.viewfinder") {
                Task {
                    do { try await tools.copyText(url) } catch { Toast.showError(error.localizedDescription) }
                }
            }
        case .video, .audio:
            if session.kind == .video {
                Button(tr("Trim and Export"), systemImage: "timeline.selection") {
                    _ = session.viewer?.perform(.stop)
                    tools.trim(url)
                }
            }
            Picker(tr("Speed"), selection: $session.speed) {
                ForEach([0.5, 1, 1.25, 1.5, 2] as [Float], id: \.self) {
                    Text(verbatim: "\($0.formatted())×").tag($0)
                }
            }
            .pickerStyle(.menu)
        case .markdown:
            Picker(tr("View"), selection: $session.showsSource) {
                Label(tr("Preview"), systemImage: "doc.richtext").tag(false)
                Label(tr("Source"), systemImage: "chevron.left.forwardslash.chevron.right").tag(true)
            }
            .pickerStyle(.segmented)
            find
        case .text: find
        default: EmptyView()
        }
    }

    private var find: some View {
        Button(tr("Find"), systemImage: "magnifyingglass") { _ = session.perform(.find) }
    }
}

/// Opens the file in another app, because this window only shows it.
private struct FileMenu: View {
    let url: URL
    let isText: Bool
    @State private var apps: [URL] = []
    @State private var settings = SettingsStore.shared

    var body: some View {
        if let app = apps.first {
            Button(tr("Open in \(OtherApps.name(of: app))"), systemImage: "arrow.up.forward.app") {
                OtherApps.open(url, in: app)
            }
        }
        Menu {
            if apps.count > 1 {
                Menu(tr("Open With")) {
                    ForEach(apps, id: \.self) { app in
                        Button {
                            OtherApps.open(url, in: app)
                        } label: {
                            Label {
                                Text(verbatim: OtherApps.name(of: app))
                            } icon: {
                                Image(nsImage: OtherApps.icon(of: app))
                            }
                        }
                    }
                }
            }
            Button(tr("Show in Finder"), systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Divider()
            Button(tr("Copy"), systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            Button(tr("Copy Path"), systemImage: "link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path(percentEncoded: false), forType: .string)
            }
            if isText {
                Divider()
                Toggle(tr("Wrap Lines"), isOn: settings.binding(.previewWrapsLines))
            }
        } label: {
            Label(tr("More"), systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .task { apps = OtherApps.all(for: url) }
    }
}

/// The apps that can open a file, except for Foo.
enum OtherApps {
    /// The default app comes first.
    static func all(for url: URL) -> [URL] {
        let workspace = NSWorkspace.shared
        let first = workspace.urlForApplication(toOpen: url).map { [$0] } ?? []
        var seen: Set<URL> = []
        return (first + workspace.urlsForApplications(toOpen: url)).filter { app in
            // Another version of Foo would show the same.
            Bundle(url: app)?.bundleIdentifier?.hasPrefix("dev.semicoder.foo") != true && seen.insert(app).inserted
        }
    }

    static func name(of app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path(percentEncoded: false))
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func icon(of app: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path(percentEncoded: false))
        icon.size = CGSize(width: 16, height: 16)
        return icon
    }

    static func open(_ url: URL, in app: URL) {
        Task {
            do {
                try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
            } catch {
                Toast.showError(error.localizedDescription)
            }
        }
    }
}

private struct PreviewSidebar: View {
    let session: PreviewSession

    var body: some View {
        let rows = session.rows
        let hasFolders = rows.contains(where: \.entry.isFolder)
        ScrollViewReader { scroll in
            List(selection: Binding {
                session.current.url
            } set: { url in
                if let url, let row = session.row(url) { session.select(row.entry) }
            }) {
                ForEach(rows) { row in
                    HStack(spacing: 4) {
                        if hasFolders { disclosure(row) }
                        Image(nsImage: NSWorkspace.shared.icon(forFile: row.id.path(percentEncoded: false)))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(verbatim: row.entry.name).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.leading, CGFloat(row.depth) * 12)
                    .help(row.entry.name)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: session.current.url) { _, url in scroll.scrollTo(url) }
        }
    }

    @ViewBuilder private func disclosure(_ row: PreviewSession.Row) -> some View {
        if row.entry.isFolder {
            Button {
                session.toggle(row.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                    .frame(width: 12, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isExpanded ? tr("Collapse") : tr("Expand"))
        } else {
            Color.clear.frame(width: 12, height: 16)
        }
    }
}
