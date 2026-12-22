@testable import CaptureEngine
import CoreGraphics
import Foundation
import Testing

struct GeometryTests {
    /// A 2x main display, a 1x display on its left and a 2x display above.
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let left = CGRect(x: -1920, y: -98, width: 1920, height: 1080)
    private let above = CGRect(x: 0, y: -1440, width: 2560, height: 1440)

    @Test func `flipping twice changes nothing`() {
        for rect in [main, left, above, CGRect(x: 10.5, y: -3, width: 7, height: 9)] {
            #expect(DisplayGeometry.flip(DisplayGeometry.flip(rect, mainHeight: 982), mainHeight: 982) == rect)
        }
        // The top left corner in AppKit is at the height of the screen.
        #expect(DisplayGeometry.flip(CGRect(x: 0, y: 882, width: 50, height: 100), mainHeight: 982)
            == CGRect(x: 0, y: 0, width: 50, height: 100))
    }

    @Test func `pixels depend on the display`() {
        let rect = CGRect(x: 100, y: 200, width: 30, height: 40)
        #expect(DisplayGeometry.pixelRect(of: rect, in: main, scale: 2) == CGRect(
            x: 200,
            y: 400,
            width: 60,
            height: 80,
        ))
        #expect(DisplayGeometry.pixelRect(of: CGRect(x: -1910, y: -90, width: 30, height: 40), in: left, scale: 1)
            == CGRect(x: 10, y: 8, width: 30, height: 40))
        #expect(DisplayGeometry.pixelRect(of: CGRect(x: 5, y: -1440, width: 10, height: 10), in: above, scale: 2)
            == CGRect(x: 10, y: 0, width: 20, height: 20))
    }

    @Test func `pixels are whole and inside the image`() {
        let fraction = DisplayGeometry.pixelRect(
            of: CGRect(x: 0.3, y: 0.3, width: 10.4, height: 10.4),
            in: main,
            scale: 2,
        )
        #expect(fraction == fraction.integral)
        let outside = DisplayGeometry.pixelRect(
            of: CGRect(x: 1500, y: 970, width: 100, height: 100),
            in: main,
            scale: 2,
        )
        #expect(outside == CGRect(x: 3000, y: 1940, width: 24, height: 24))
    }

    @Test func `finds the display with the largest part`() {
        let displays = [(id: 1, frame: main), (id: 2, frame: left), (id: 3, frame: above)]
        #expect(DisplayGeometry.bestDisplay(for: CGRect(x: -100, y: 0, width: 150, height: 10), among: displays) == 2)
        #expect(DisplayGeometry.bestDisplay(for: CGRect(x: 5, y: -10, width: 100, height: 100), among: displays) == 1)
        #expect(DisplayGeometry.bestDisplay(for: CGRect(x: 9000, y: 0, width: 5, height: 5), among: displays) == nil)
    }

    @Test func `video sizes are even`() {
        #expect(DisplayGeometry.evenSize(CGSize(width: 501, height: 333.7)) == (500, 332))
        #expect(DisplayGeometry.evenSize(CGSize(width: 1, height: 0)) == (2, 2))
    }
}

struct FileNamingTests {
    private let date = Date(timeIntervalSince1970: 1_782_000_000) // 2026-06-21 00:00:00 UTC
    private let utc = TimeZone(identifier: "UTC")!

    private func name(_ template: String, app: String? = nil) -> String {
        FileNaming(template: template).name(kind: "Screenshot", app: app, date: date, timeZone: utc)
    }

    @Test func `fills the placeholders`() {
        #expect(name("{kind} {date} {time}") == "Screenshot 2026-06-21 00.00.00")
        #expect(name("{app} {date}", app: "Safari") == "Safari 2026-06-21")
        #expect(name("{app} {date}") == "2026-06-21")
    }

    @Test func `removes characters that files cannot have`() {
        #expect(name("{app}/x:y", app: "A/B") == "A-B-x.y")
        #expect(name("../{date}") == "Screenshot 2026-06-21 00.00.00")
        #expect(name("{app}") == "Screenshot 2026-06-21 00.00.00")
    }

    @Test func `never replaces A file`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for expected in ["a.png", "a 2.png", "a 3.png"] {
            let url = FileNaming.availableURL(in: folder, name: "a", fileExtension: "png")
            #expect(url.lastPathComponent == expected)
            try Data().write(to: url)
        }
    }
}
