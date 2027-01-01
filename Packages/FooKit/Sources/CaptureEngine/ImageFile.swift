import CoreGraphics
import FooProtocol
import Foundation
import ImageIO
import UniformTypeIdentifiers

public extension ImageFormat {
    var contentType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }
}

/// Reads and writes image files.
public enum ImageFile {
    public enum Failure: Error {
        case unreadable
        case encodingFailed
    }

    /// The resolution is stored in the file, so that a Retina screenshot opens
    /// at the size it had on screen.
    public static func data(_ captured: CapturedImage, format: ImageFormat, quality: Double = 0.9) throws -> Data {
        let data = NSMutableData()
        let type = format.contentType.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil)
        else { throw Failure.encodingFailed }
        let dpi = 72 * captured.scale
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        let image = format == .jpeg ? opaque(captured.image) : captured.image
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
        return data as Data
    }

    public static func write(
        _ captured: CapturedImage, to url: URL, format: ImageFormat, quality: Double = 0.9,
    ) throws {
        let data = try data(captured, format: format, quality: quality)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func read(_ url: URL) throws -> CapturedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        // Photos are stored as the camera saw them, with a note how to turn them.
        if let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation != 1,
           let turned = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height),
           ] as CFDictionary) {
            image = turned
        }
        let dpi = properties?[kCGImagePropertyDPIWidth] as? Double ?? 72
        return CapturedImage(image: image, scale: max(1, (dpi / 72).rounded()))
    }

    /// A small version for lists, decoded without loading the full image.
    public static func thumbnail(of url: URL, maximumSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSize,
        ] as CFDictionary)
    }

    /// JPEG has no transparency. White looks better than black behind the
    /// shadow of a window.
    private static func opaque(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        ) else { return image }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)
        return context.makeImage() ?? image
    }
}
