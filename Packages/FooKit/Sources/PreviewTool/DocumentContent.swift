import AppKit
import FooCore
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// Whatever Quick Look can show.
struct DocumentContent: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        // SwiftUI may take the view out of the window and put it back.
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_: QLPreviewView, context _: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator _: ()) {
        view.close()
    }
}

/// What is known about a file whose content cannot be shown.
struct FileInfo: View {
    let entry: FileEntry
    var problem: String?

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path(percentEncoded: false)))
                .resizable()
                .frame(width: 96, height: 96)
            Text(verbatim: entry.name).font(.title3).multilineTextAlignment(.center).textSelection(.enabled)
            if let description { Text(verbatim: description).foregroundStyle(.secondary) }
            if let modified = entry.modified {
                Text(tr("Modified \(modified.formatted(date: .abbreviated, time: .shortened))"))
                    .foregroundStyle(.secondary)
            }
            Text(problem ?? defaultProblem).foregroundStyle(.secondary).padding(.top, 8)
        }
        .padding(24)
    }

    private var defaultProblem: String {
        let path = entry.url.path(percentEncoded: false)
        if !FileManager.default.fileExists(atPath: path) { return tr("This file no longer exists.") }
        if !FileManager.default.isReadableFile(atPath: path) { return tr("Foo is not allowed to read this file.") }
        return tr("There is no preview for this kind of file.")
    }

    private var description: String? {
        (try? entry.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription
    }
}
