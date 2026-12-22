import CoreGraphics
@testable import ImageStitching
import Testing

/// Pages made of text-like marks, with known content at every row.
private enum Page {
    static let width = 400

    static func make(height: Int, seed: UInt64 = 7, rowHeight: Int = 22, repeats: Int? = nil) -> CGImage {
        let context = bitmap(width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (index, y) in stride(from: 6, to: height - rowHeight, by: rowHeight).enumerated() {
            var generator = SplitMix(state: seed &+ UInt64(repeats.map { index % $0 } ?? index) &* 7919)
            var x = 16
            while x < width - 60 {
                let length = 6 + Int(generator.next() % 40)
                context.setFillColor(CGColor(gray: CGFloat(generator.next() % 120) / 255, alpha: 1))
                context.fill(CGRect(x: x, y: height - y - 12, width: length, height: 6 + Int(generator.next() % 6)))
                x += length + 6
            }
        }
        return context.makeImage()!
    }

    /// What a window of this height shows after scrolling, with fixed bars.
    static func frame(_ page: CGImage, at offset: Int, height: Int, header: Int = 0, footer: Int = 0) -> CGImage {
        let context = bitmap(width: width, height: height)
        let visible = page.cropping(to: CGRect(x: 0, y: offset, width: width, height: height - header - footer))!
        context.draw(visible, in: CGRect(x: 0, y: footer, width: width, height: visible.height))
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.3, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: height - header, width: width, height: header))
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.8, blue: 0.85, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: footer))
        return context.makeImage()!
    }

    static func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        )!
    }

    static func bytes(_ image: CGImage) -> [UInt8] {
        let context = bitmap(width: image.width, height: image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeRawBufferPointer(start: context.data, count: image.width * image.height * 4))
    }
}

private struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct StitcherTests {
    @Test func `restores page exactly`() throws {
        let page = Page.make(height: 2000)
        var stitcher = Stitcher()
        var offset = 0
        for step in [0, 37, 120, 5, 260, 1, 333, 90, 280, 350, 124] {
            offset += step
            #expect(stitcher.add(Page.frame(page, at: offset, height: 400)) == .extended)
        }
        #expect(offset == 1600)
        let result = try #require(stitcher.makeImage())
        #expect(result.height == 2000)
        #expect(Page.bytes(result) == Page.bytes(page))
    }

    @Test func `fixed bars appear once`() throws {
        let page = Page.make(height: 1500)
        var stitcher = Stitcher()
        for offset in stride(from: 0, through: 1180, by: 118) {
            #expect(stitcher.add(Page.frame(page, at: offset, height: 420, header: 60, footer: 40)) == .extended)
        }
        let result = try #require(stitcher.makeImage())
        #expect(result.height == 60 + 1500 + 40)
        let content = try #require(result.cropping(to: CGRect(x: 0, y: 60, width: Page.width, height: 1500)))
        #expect(Page.bytes(content) == Page.bytes(page))
    }

    @Test func `repeated content keeps its length`() throws {
        let page = Page.make(height: 1600, repeats: 3)
        var stitcher = Stitcher()
        for offset in stride(from: 0, through: 1200, by: 25) {
            #expect(stitcher.add(Page.frame(page, at: offset, height: 400)) == .extended)
        }
        let result = try #require(stitcher.makeImage())
        #expect(result.height == 1600)
        #expect(Page.bytes(result) == Page.bytes(page))
    }

    @Test func `scrolling back adds nothing`() throws {
        let page = Page.make(height: 1200)
        var stitcher = Stitcher()
        _ = stitcher.add(Page.frame(page, at: 0, height: 400))
        #expect(stitcher.add(Page.frame(page, at: 150, height: 400)) == .extended)
        #expect(stitcher.add(Page.frame(page, at: 60, height: 400)) == .unchanged)
        #expect(stitcher.add(Page.frame(page, at: 60, height: 400)) == .unchanged)
        #expect(stitcher.add(Page.frame(page, at: 200, height: 400)) == .extended)
        let result = try #require(stitcher.makeImage())
        #expect(result.height == 600)
        #expect(try Page.bytes(result) == Page.bytes(#require(page.cropping(to: CGRect(
            x: 0,
            y: 0,
            width: Page.width,
            height: 600,
        )))))
    }

    @Test func `unrelated frame is rejected and can recover`() {
        let page = Page.make(height: 1600)
        var stitcher = Stitcher()
        _ = stitcher.add(Page.frame(page, at: 0, height: 400))
        _ = stitcher.add(Page.frame(page, at: 100, height: 400))
        // Too far: the two frames share nothing.
        #expect(stitcher.add(Page.frame(page, at: 900, height: 400)) == .lost)
        #expect(stitcher.add(Page.frame(Page.make(height: 400, seed: 99), at: 0, height: 400)) == .lost)
        #expect(stitcher.height == 500)
        #expect(stitcher.add(Page.frame(page, at: 220, height: 400)) == .extended)
        #expect(stitcher.height == 620)
    }

    @Test func `stops at maximum height`() {
        let page = Page.make(height: 1600)
        var stitcher = Stitcher(maximumHeight: 600)
        _ = stitcher.add(Page.frame(page, at: 0, height: 400))
        #expect(stitcher.add(Page.frame(page, at: 150, height: 400)) == .extended)
        #expect(stitcher.add(Page.frame(page, at: 300, height: 400)) == .full)
        #expect(stitcher.height == 550)
    }

    @Test func `single frame is returned unchanged`() throws {
        let frame = Page.frame(Page.make(height: 400), at: 0, height: 400)
        var stitcher = Stitcher()
        #expect(stitcher.add(frame) == .extended)
        #expect(stitcher.add(frame) == .unchanged)
        #expect(try Page.bytes(#require(stitcher.makeImage())) == Page.bytes(frame))
    }
}
