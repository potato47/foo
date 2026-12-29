import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import UniformTypeIdentifiers

/// Copies and saves images.
enum ImageOutput {
    static func copy(_ image: CapturedImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // PNG keeps the resolution. TIFF is for apps that read nothing else.
        pasteboard.declareTypes([.png, .tiff], owner: nil)
        if let data = try? ImageFile.data(image, format: .png) { pasteboard.setData(data, forType: .png) }
        let bitmap = NSBitmapImageRep(cgImage: image.image)
        bitmap.size = image.size
        if let data = bitmap.tiffRepresentation { pasteboard.setData(data, forType: .tiff) }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Asks where to save an image, starting with the folder, name and format
    /// from the settings. Returns nil if the user cancels.
    static func chooseURL(app: String? = nil, over window: NSWindow? = nil) async -> URL? {
        let settings = SettingsStore.shared
        let format = settings[.screenshotFormat]
        let folder = settings.folder(.screenshotFolder)
        // The panel opens somewhere else if the folder does not exist yet.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let panel = NSSavePanel()
        panel.allowedContentTypes = ImageFormat.allCases.map(\.contentType)
        panel.showsContentTypes = true
        panel.currentContentType = format.contentType
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = folder
        panel.nameFieldStringValue = FileNaming.availableURL(
            in: folder, name: name(app: app), fileExtension: format.fileExtension,
        ).lastPathComponent

        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            // Foo is usually in the background here, and pins float above
            // normal windows.
            NSApp.activate()
            panel.level = .modalPanel
            response = await panel.begin()
        }
        return response == .OK ? panel.url : nil
    }

    /// Writes to the folder from the settings, or to `url`, and adds the file
    /// to the history.
    @discardableResult
    static func save(
        _ image: CapturedImage, to url: URL? = nil, format: ImageFormat? = nil, app: String? = nil,
    ) async throws -> CaptureItem {
        let settings = SettingsStore.shared
        let format = format ?? url
            .flatMap { ImageFormat(fileExtension: $0.pathExtension) } ?? settings[.screenshotFormat]
        let url = url ?? FileNaming.availableURL(
            in: settings.folder(.screenshotFolder), name: name(app: app), fileExtension: format.fileExtension,
        )
        try await write(image, to: url, format: format)
        return add(image, at: url, isTemporary: false)
    }

    /// Keeps a capture in the history that was not saved to a folder.
    static func keepTemporarily(_ image: CapturedImage, app: String? = nil) async throws -> CaptureItem {
        let url = try CaptureLibrary.shared.temporaryURL(name: name(app: app), fileExtension: "png")
        try await write(image, to: url, format: .png)
        return add(image, at: url, isTemporary: true)
    }

    private static func name(app: String?) -> String {
        FileNaming(template: SettingsStore.shared[.fileNameTemplate]).name(kind: tr("Screenshot"), app: app, date: .now)
    }

    static func write(_ image: CapturedImage, to url: URL, format: ImageFormat) async throws {
        do {
            try await Task.detached { try ImageFile.write(image, to: url, format: format) }.value
        } catch {
            throw FooError.failed(tr("The screenshot could not be saved to “\(url.path(percentEncoded: false))”."))
        }
    }

    private static func add(_ image: CapturedImage, at url: URL, isTemporary: Bool) -> CaptureItem {
        CaptureLibrary.shared.add(
            kind: .screenshot, url: url, width: image.image.width, height: image.image.height, isTemporary: isTemporary,
        )
    }
}
