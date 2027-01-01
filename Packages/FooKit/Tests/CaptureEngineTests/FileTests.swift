import AVFoundation
@testable import CaptureEngine
import CoreGraphics
import CoreText
import FooProtocol
import Foundation
import ImageIO
import Testing

private func bitmap(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void = { _ in }) -> CGContext {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue,
    )!
    draw(context)
    return context
}

struct ImageFileTests {
    @Test(arguments: ImageFormat.allCases) func `keeps size and scale`(format: ImageFormat) throws {
        let image = try #require(bitmap(120, 80) {
            $0.setFillColor(CGColor(srgbRed: 0.1, green: 0.6, blue: 0.9, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }.makeImage())
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "image.\(format.fileExtension)")
        try ImageFile.data(CapturedImage(image: image, scale: 2), format: format).write(to: url)

        let result = try ImageFile.read(url)
        #expect(result.image.width == 120 && result.image.height == 80)
        #expect(result.scale == 2)
        #expect(result.size == CGSize(width: 60, height: 40))
    }
}

struct VideoFileTests {
    /// A video whose brightness rises from black to white.
    private static func makeVideo(at url: URL, seconds: Double, framesPerSecond: Int32 = 30) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let count = Int(seconds * Double(framesPerSecond))
        for index in 0 ..< count {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!)!, Int32(255 * index / count), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: framesPerSecond))
        }
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        input.markAsFinished()
        await writer.finishWriting()
    }

    private func inFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    @Test func `joins the parts of A paused recording`() async throws {
        try await inFolder { folder in
            let parts = [("1.mp4", 1.0), ("2.mp4", 0.5), ("3.mp4", 1.5)].map { (folder.appending(path: $0.0), $0.1) }
            for (url, seconds) in parts {
                try await Self.makeVideo(at: url, seconds: seconds)
            }
            let output = folder.appending(path: "joined.mp4")
            try await VideoFile.join(parts.map(\.0), to: output)
            let info = try await VideoFile.info(of: output)
            #expect(abs(info.duration - 3) < 0.1)
            #expect(info.width == 320 && info.height == 240)
        }
    }

    @Test func `trims A video`() async throws {
        try await inFolder { folder in
            let input = folder.appending(path: "in.mp4"), output = folder.appending(path: "out.mov")
            try await Self.makeVideo(at: input, seconds: 3)
            try await VideoFile.convert(input, to: output, range: 0.5 ... 2, framesPerSecond: nil, width: nil)
            let info = try await VideoFile.info(of: output)
            #expect(abs(info.duration - 1.5) < 0.1)
        }
    }

    @Test func `scales A video`() async throws {
        try await inFolder { folder in
            let input = folder.appending(path: "in.mp4"), output = folder.appending(path: "out.mp4")
            try await Self.makeVideo(at: input, seconds: 1)
            try await VideoFile.convert(input, to: output, range: 0 ... 1, framesPerSecond: 15, width: 160)
            let info = try await VideoFile.info(of: output)
            #expect(info.width == 160 && info.height == 120)
        }
    }

    @Test func `writes an animated GIF`() async throws {
        try await inFolder { folder in
            let input = folder.appending(path: "in.mp4"), output = folder.appending(path: "out.gif")
            try await Self.makeVideo(at: input, seconds: 2)
            try await VideoFile.convert(input, to: output, range: 0.5 ... 1.5, framesPerSecond: 10, width: 160)

            let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 10)
            let frame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(frame.width == 160 && frame.height == 120)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            #expect(gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double == 0.1)
        }
    }

    @Test func `estimates the size of AGIF`() async throws {
        try await inFolder { folder in
            let input = folder.appending(path: "in.mp4")
            try await Self.makeVideo(at: input, seconds: 2)
            let short = try await VideoFile.estimatedGIFByteCount(
                input,
                range: 0 ... 0.5,
                framesPerSecond: 10,
                width: 160,
            )
            let long = try await VideoFile.estimatedGIFByteCount(input, range: 0 ... 2, framesPerSecond: 10, width: 160)
            #expect(short > 0 && long > short)
        }
    }
}

struct TextRecognitionTests {
    @Test func `reads chinese and english`() async throws {
        let image = try #require(bitmap(900, 200) { context in
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
            let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 48, nil)
            for (y, text) in [(120.0, "Hello Foo 2026"), (30.0, "你好，世界")] {
                context.textPosition = CGPoint(x: 30, y: y)
                CTLineDraw(
                    CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])),
                    context,
                )
            }
        }.makeImage())
        let result = try await TextRecognition.recognize(image)
        #expect(result.combined.contains("Hello Foo 2026"))
        #expect(result.combined.contains("世界"))
    }

    @Test func `long images are read in overlapping parts`() {
        #expect(TextRecognition.tiles(width: 1000, height: 2400).count == 1)
        for height in [2501, 4000, 7944, 30000] {
            let tiles = TextRecognition.tiles(width: 1000, height: height)
            #expect(tiles.count > 1)
            #expect(tiles.first?.kept.lowerBound == 0 && tiles.last?.kept.upperBound == height)
            for tile in tiles {
                #expect(tile.rows.count <= 2000 && tile.rows.clamped(to: tile.kept) == tile.kept)
            }
            // Every row belongs to exactly one part.
            for (tile, next) in zip(tiles, tiles.dropFirst()) {
                #expect(tile.kept.upperBound == next.kept.lowerBound)
            }
        }
    }

    @Test func `reads every line of a long image once`() async throws {
        let image = try #require(bitmap(800, 6000) { context in
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 6000))
            let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 34, nil)
            for row in 0 ..< 75 {
                context.textPosition = CGPoint(x: 30, y: 6000 - Double(row) * 80 - 60)
                let text = NSAttributedString(string: "Line number \(row + 100) 你好世界", attributes: [.font: font])
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
        }.makeImage())
        let text = try await TextRecognition.recognize(image).text
        let numbers = text.matches(of: /number (\d+)/).compactMap { Int($0.1) }
        #expect(numbers == Array(100 ..< 175))
        #expect(text.matches(of: /你好世界/).count == 75)
    }
}

struct PhotoTests {
    /// Cameras store the pixels as they were read, with a note how to turn them.
    @Test func `turns photos`() throws {
        let context = try #require(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        ))
        let url = FileManager.default.temporaryDirectory.appending(path: "foo-photo-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        try CGImageDestinationAddImage(
            destination, #require(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary,
        )
        #expect(CGImageDestinationFinalize(destination))
        let image = try ImageFile.read(url).image
        #expect(image.width == 20 && image.height == 40)
    }
}
