import CoreGraphics
import CoreText
import FooProtocol
import Vision

/// Reads text, QR codes and barcodes. Everything happens on this Mac.
public enum TextRecognition {
    public static func recognize(_ image: CGImage) async throws -> FooProtocol.RecognizedText {
        var lines: [String] = []
        var codes: [String] = []
        for tile in tiles(width: image.width, height: image.height) {
            let rect = CGRect(x: 0, y: tile.rows.lowerBound, width: image.width, height: tile.rows.count)
            guard let part = image.cropping(to: rect) else { continue }
            let handler = ImageRequestHandler(part)
            async let foundLines = handler.perform(textRequest)
            async let foundCodes = handler.perform(DetectBarcodesRequest())
            for line in try await foundLines {
                // Vision measures from the bottom.
                let middle = rect.maxY - line.boundingBox.cgRect.midY * rect.height
                if tile.kept.contains(Int(middle)), let text = line.topCandidates(1).first?.string {
                    lines.append(text)
                }
            }
            for payload in try await foundCodes.compactMap(\.payloadString) where !codes.contains(payload) {
                codes.append(payload)
            }
        }
        return FooProtocol.RecognizedText(text: lines.joined(separator: "\n"), codes: codes)
    }

    private static var textRequest: RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [
            Locale.Language(identifier: "zh-Hans"),
            Locale.Language(identifier: "en-US"),
        ]
        return request
    }

    struct Tile: Equatable {
        /// The part of the image to read.
        let rows: Range<Int>
        /// Lines whose middle is elsewhere belong to the neighboring tile.
        let kept: Range<Int>
    }

    /// Vision shrinks its input, which makes the text of a long screenshot too
    /// small to read. Tiles overlap, so that each line is whole in one of them.
    static func tiles(width: Int, height: Int) -> [Tile] {
        let length = max(width * 2, 1600)
        guard height > length * 5 / 4 else { return [Tile(rows: 0 ..< height, kept: 0 ..< height)] }
        let overlap = length / 12 * 2
        var tiles: [Tile] = []
        var start = 0
        while true {
            let end = min(start + length, height)
            let isLast = end == height
            tiles.append(Tile(
                rows: start ..< end,
                kept: (start == 0 ? 0 : start + overlap / 2) ..< (isLast ? height : end - overlap / 2),
            ))
            if isLast { return tiles }
            start = end - overlap
        }
    }

    /// Recognizes a small sample. After an installation or an update, macOS
    /// first compiles its models for the app, which can take a minute.
    public static func warmUp() async {
        guard let context = CGContext(
            data: nil, width: 320, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        ) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 80))
        let font = CTFontCreateUIFontForLanguage(.system, 36, nil)
        let sample = NSAttributedString(
            string: "Foo 你好",
            attributes: [.init(kCTFontAttributeName as String): font as Any],
        )
        context.textPosition = CGPoint(x: 20, y: 24)
        CTLineDraw(CTLineCreateWithAttributedString(sample), context)
        if let image = context.makeImage() { _ = try? await recognize(image) }
    }
}
