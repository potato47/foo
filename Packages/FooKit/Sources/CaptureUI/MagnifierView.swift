import AppKit
import CaptureEngine
import FooUI

/// Shows the pixels around the pointer, their position and the color.
final class MagnifierView: NSView {
    private static let pixelCount = 15
    private static let pixelSize: CGFloat = 8
    private static let captionHeight: CGFloat = 40

    private let screenshot: CapturedImage
    private let sampler: PixelSampler
    private var pixel = CGPoint.zero
    private var point = CGPoint.zero

    /// The color below the pointer as `#RRGGBB`.
    private(set) var color: String?

    init(screenshot: CapturedImage) {
        self.screenshot = screenshot
        self.sampler = PixelSampler(screenshot.image)
        let side = CGFloat(Self.pixelCount) * Self.pixelSize
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side + Self.captionHeight))
        isHidden = true
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.5).cgColor
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func show(at point: CGPoint, in bounds: CGRect) {
        self.point = point
        pixel = CGPoint(
            x: min((point.x * screenshot.scale).rounded(.down), CGFloat(screenshot.image.width - 1)),
            y: min((point.y * screenshot.scale).rounded(.down), CGFloat(screenshot.image.height - 1)),
        )
        color = sampler.color(x: Int(pixel.x), y: Int(pixel.y))
        setFrameOrigin(RectGeometry.magnifierOrigin(size: frame.size, pointer: point, in: bounds))
        isHidden = false
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let count = Self.pixelCount
        let size = Self.pixelSize
        let side = CGFloat(count) * size

        context.setFillColor(CGColor(gray: 0.08, alpha: 1))
        context.fill(bounds)

        let half = CGFloat(count / 2)
        let wanted = CGRect(x: pixel.x - half, y: pixel.y - half, width: CGFloat(count), height: CGFloat(count))
        let imageBounds = CGRect(x: 0, y: 0, width: screenshot.image.width, height: screenshot.image.height)
        let available = wanted.intersection(imageBounds)
        if !available.isNull, let crop = screenshot.image.cropping(to: available) {
            let target = CGRect(
                x: (available.minX - wanted.minX) * size, y: (available.minY - wanted.minY) * size,
                width: available.width * size, height: available.height * size,
            )
            context.saveGState()
            context.interpolationQuality = .none
            context.translateBy(x: 0, y: target.minY + target.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(crop, in: target)
            context.restoreGState()
        }

        context.setStrokeColor(CGColor(gray: 0.5, alpha: 0.18))
        context.setLineWidth(0.5)
        for index in 1 ..< count {
            let offset = CGFloat(index) * size
            context.move(to: CGPoint(x: offset, y: 0))
            context.addLine(to: CGPoint(x: offset, y: side))
            context.move(to: CGPoint(x: 0, y: offset))
            context.addLine(to: CGPoint(x: side, y: offset))
        }
        context.strokePath()

        let center = CGRect(x: half * size, y: half * size, width: size, height: size)
        context.setLineWidth(1)
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.8))
        context.stroke(center.insetBy(dx: -1, dy: -1))
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.stroke(center)

        drawCaption(from: side)
    }

    private func drawCaption(from top: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let position = "\(Int(point.x)), \(Int(point.y))"
        position.draw(at: CGPoint(x: 10, y: top + 5), withAttributes: attributes)
        guard let color else { return }
        let swatch = CGRect(x: 10, y: top + 22, width: 10, height: 10)
        sampler.nsColor(x: Int(pixel.x), y: Int(pixel.y))?.setFill()
        NSBezierPath(roundedRect: swatch, xRadius: 2.5, yRadius: 2.5).fill()
        color.draw(at: CGPoint(x: 26, y: top + 20), withAttributes: attributes)
    }
}

/// Reads single pixels of an image in sRGB.
final class PixelSampler {
    private let image: CGImage
    private let context: CGContext?

    init(_ image: CGImage) {
        self.image = image
        context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        )
    }

    func components(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8)? {
        guard let context, let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return (bytes[0], bytes[1], bytes[2])
    }

    func color(x: Int, y: Int) -> String? {
        components(x: x, y: y).map { String(format: "#%02X%02X%02X", $0.red, $0.green, $0.blue) }
    }

    func nsColor(x: Int, y: Int) -> NSColor? {
        components(x: x, y: y).map {
            NSColor(
                srgbRed: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 1,
            )
        }
    }
}
