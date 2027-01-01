import Foundation
import UniformTypeIdentifiers

/// How the content of a file is shown.
nonisolated enum FileKind: Equatable {
    case folder, image, video, audio, markdown, text
    /// Quick Look draws it, such as a PDF or a document of Pages.
    case document
    /// Only its name, size and icon.
    case other

    var isMedia: Bool {
        self == .video || self == .audio
    }

    /// May read the start of the file.
    init(of url: URL) {
        let url = url.resolvingSymlinksInPath()
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        if values?.isDirectory == true {
            guard values?.isPackage == true else { self = .folder; return }
            // Documents of iWork may be folders. An app is not a document.
            self = type.conforms(to: .compositeContent) || type.conforms(to: .rtfd) ? .document : .other
            return
        }
        let start = TextFile.start(of: url)
        self.init(type: type, fileName: url.lastPathComponent, start: start)
    }

    init(type: UTType, fileName: String, start: Data?) {
        let isText = start.map(TextFile.looksLikeText) ?? false
        if isText, let language = CodeLanguage(fileName: fileName) {
            // The system takes a file of TypeScript for a video, because `.ts` is one as well.
            self = language == .markdown ? .markdown : .text
        } else if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .audio) {
            self = .audio
        } else if type.conforms(to: .movie) || type.conforms(to: .video) {
            self = .video
        } else if Self.documents.contains(where: type.conforms) {
            self = .document
        } else {
            self = isText ? .text : .other
        }
    }

    private static let documents: [UTType] = [
        .pdf, .rtf, .compositeContent, .presentation, .spreadsheet, .epub, .font, .threeDContent, .vCard,
        .calendarEvent, .webArchive,
    ]
}

/// Reads text in the encodings that are common in files.
nonisolated struct TextFile: Equatable {
    /// More would make the window slow, and nobody reads that much.
    static let limit = 5_000_000

    let text: String
    let encoding: String
    let isTruncated: Bool

    init(contentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.limit + 1) ?? Data()
        self.init(data.prefix(Self.limit), isTruncated: data.count > Self.limit)
    }

    init(_ data: Data, isTruncated: Bool = false) {
        self.isTruncated = isTruncated
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue),
        ))
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data.prefix(data.count & ~1), encoding: .utf16) ?? ""
            encoding = "UTF-16"
        } else if let utf8 = Self.utf8(data) {
            text = utf8
            encoding = "UTF-8"
        } else if let chinese = String(data: data, encoding: gb18030) {
            text = chinese
            encoding = "GB 18030"
        } else {
            text = String(data: data, encoding: .isoLatin1) ?? ""
            encoding = "Latin 1"
        }
    }

    /// The end may be in the middle of a character.
    private static func utf8(_ data: Data) -> String? {
        let data = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        for missing in 0 ... min(3, data.count) {
            let part = data.dropLast(missing)
            if missing > 0, let last = data.suffix(missing).first, last & 0xC0 != 0xC0 { continue }
            if let text = String(data: part, encoding: .utf8) { return text }
        }
        return nil
    }

    static func start(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 8192) ?? Data()
    }

    static func looksLikeText(_ start: Data) -> Bool {
        if start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0xFE, 0xFF]) { return true }
        // Tab, line feed, form feed, carriage return and escape.
        let allowed: Set<UInt8> = [0x09, 0x0A, 0x0C, 0x0D, 0x1B]
        return !start.contains { ($0 < 0x20 && !allowed.contains($0)) || $0 == 0x7F }
    }
}
