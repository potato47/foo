import CaptureEngine
@testable import CaptureUI
import FooCore
import Foundation
@testable import RecordingTool
import Testing

struct KeystrokeTests {
    @Test func `hides typed text by default`() {
        func isVisible(_ code: UInt16, _ modifiers: HotKey.Modifiers = [], all: Bool = false) -> Bool {
            KeystrokeDisplay.isVisible(keyCode: code, modifiers: modifiers, showsAllKeys: all)
        }
        let a: UInt16 = 0, escape: UInt16 = 53, f1: UInt16 = 122
        #expect(!isVisible(a) && !isVisible(a, .shift) && !isVisible(a, .option))
        #expect(isVisible(a, .command) && isVisible(a, [.control, .shift]))
        #expect(isVisible(escape) && isVisible(f1))
        #expect(isVisible(a, all: true))
    }
}

struct CaptureLibraryTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "foo-tests-\(UUID().uuidString)")

    private func makeFile(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// The most important rule of the history.
    @Test func `never deletes files the user saved`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = CaptureLibrary(folder: folder.appending(path: "History"))
        let saved = try makeFile(folder.appending(path: "Pictures/saved.png"))
        let temporary = try makeFile(library.temporaryURL(name: "copied", fileExtension: "png"))
        library.add(kind: .screenshot, url: saved, width: 1, height: 1, isTemporary: false)
        library.add(kind: .screenshot, url: temporary, width: 1, height: 1, isTemporary: true)
        library.clear()
        #expect(library.items.isEmpty)
        #expect(exists(saved))
        #expect(!exists(temporary))
    }

    @Test func `does not trust A damaged index`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = CaptureLibrary(folder: folder.appending(path: "History"))
        let outside = try makeFile(folder.appending(path: "Pictures/other.png"))
        let traversal = folder.appending(path: "History/Files/../../Pictures/other.png")
        library.add(kind: .screenshot, url: outside, width: 1, height: 1, isTemporary: true)
        library.add(kind: .screenshot, url: traversal, width: 1, height: 1, isTemporary: true)
        library.clear()
        #expect(exists(outside))
    }

    @Test func `forgets old and missing files`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = CaptureLibrary(folder: folder.appending(path: "History"))
        let first = try makeFile(library.temporaryURL(name: "a", fileExtension: "png"))
        let second = try makeFile(folder.appending(path: "b.png"))
        library.add(kind: .screenshot, url: first, width: 1, height: 1, isTemporary: true)
        library.add(kind: .screenshot, url: second, width: 1, height: 1, isTemporary: false)
        try FileManager.default.removeItem(at: second)
        library.prune()
        #expect(library.items.map(\.url) == [first])
        library.prune(now: .now.addingTimeInterval(400 * 86400))
        #expect(library.items.isEmpty && !exists(first))
    }

    @Test func `remembers items after A restart`() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = CaptureLibrary(folder: folder)
        let file = try makeFile(folder.appending(path: "a.mp4"))
        library.add(kind: .recording, url: file, width: 640, height: 480, duration: 2.5, isTemporary: false)
        let restored = CaptureLibrary(folder: folder)
        #expect(restored.items.first?.duration == 2.5)
        #expect(restored.items.first?.url == file)
    }
}
