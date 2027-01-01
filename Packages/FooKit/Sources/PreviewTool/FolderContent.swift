import AppKit
import FooCore
import QuickLookThumbnailing
import SwiftUI

enum FolderLayout: String, SettingValue, CaseIterable {
    case icons, list
}

extension SettingKey where Value == FolderLayout {
    static var previewFolderLayout: Self {
        .init("preview.folderLayout", default: .icons)
    }
}

extension SettingKey where Value == Bool {
    static var previewWrapsLines: Self {
        .init("preview.wrapsLines", default: true)
    }
}

struct FolderContent: View {
    let session: PreviewSession
    @State private var settings = SettingsStore.shared

    var body: some View {
        let folder = session.current.url
        let entries = session.entries(of: folder)
        Group {
            if let entries, entries.isEmpty {
                ContentUnavailableView(tr("Empty Folder"), systemImage: "folder")
            } else if settings[.previewFolderLayout] == .icons {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 16) {
                        ForEach(entries ?? []) { entry in icon(entry) }
                    }
                    .padding(16)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries ?? []) { entry in line(entry) }
                    }
                    .padding(8)
                }
            }
        }
        .task { await session.loadEntries(of: folder) }
        .onChange(of: entries?.count, initial: true) { _, count in
            if let count { session.details = [tr("\(count) items")] }
        }
    }

    private func icon(_ entry: FileEntry) -> some View {
        Button {
            session.enter(entry)
        } label: {
            VStack(spacing: 6) {
                Thumbnail(entry: entry, size: 80)
                Text(verbatim: entry.name)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(entry.name)
    }

    private func line(_ entry: FileEntry) -> some View {
        Button {
            session.enter(entry)
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path(percentEncoded: false)))
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(verbatim: entry.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Group {
                    if let size = entry.size { Text(size.formatted(.byteCount(style: .file))) }
                    if let modified = entry.modified {
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                            .frame(width: 160, alignment: .trailing)
                    }
                }
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The content of a file as a small image, or its icon.
private struct Thumbnail: View {
    let entry: FileEntry
    let size: CGFloat
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path(percentEncoded: false))).resizable()
            }
        }
        .frame(width: size, height: size)
        .task(id: entry) {
            guard !entry.isFolder else { return }
            image = await Self.thumbnail(of: entry.url, size: size, scale: scale)
        }
    }

    @concurrent private nonisolated static func thumbnail(
        of url: URL,
        size: CGFloat,
        scale: CGFloat,
    ) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size), scale: scale, representationTypes: .thumbnail,
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}
