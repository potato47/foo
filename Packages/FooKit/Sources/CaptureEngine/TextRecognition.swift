import CoreGraphics
import CoreText
import FooProtocol
import Vision

/// Reads text, QR codes and barcodes. Everything happens on this Mac.
public enum TextRecognition {
    public static func recognize(_ image: CGImage) async throws -> FooProtocol.RecognizedText {
        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.automaticallyDetectsLanguage = true
        textRequest.recognitionLanguages = [
            Locale.Language(identifier: "zh-Hans"),
            Locale.Language(identifier: "en-US"),
        ]
        let handler = ImageRequestHandler(image)
        async let lines = handler.perform(textRequest)
        async let codes = handler.perform(DetectBarcodesRequest())

        let text = try await lines
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
        var payloads: [String] = []
        for payload in try await codes.compactMap(\.payloadString) where !payloads.contains(payload) {
            payloads.append(payload)
        }
        return FooProtocol.RecognizedText(text: text, codes: payloads)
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
