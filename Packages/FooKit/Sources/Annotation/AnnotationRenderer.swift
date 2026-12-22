import AppKit
import CaptureEngine
import CoreImage

/// Draws annotations. The canvas and the exported image use the same code.
public nonisolated enum AnnotationRenderer {
    /// The image with its annotations, in full resolution.
    public static func render(_ base: CapturedImage, annotations: [Annotation], crop: CGRect? = nil) -> CapturedImage {
        let scale = base.scale
        var result = base
        if !annotations.isEmpty {
            let width = base.image.width, height = base.image.height
            let space = base.image.colorSpace
                .flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ) else { return base }
            context.draw(base.image, in: CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            draw(annotations, on: base, in: context)
            guard let image = context.makeImage() else { return base }
            result = CapturedImage(image: image, scale: scale)
        }
        guard let crop else { return result }
        let frame = CGRect(origin: .zero, size: base.size)
        return result.cropped(to: DisplayGeometry.pixelRect(of: crop, in: frame, scale: scale)) ?? result
    }

    /// The context must have its origin at the top left of the image and use points.
    static func draw(_ annotations: [Annotation], on base: CapturedImage, in context: CGContext) {
        // Marks belong above the parts of the image that are hidden.
        for annotation in annotations where annotation.isRedaction {
            draw(annotation, on: base, in: context)
        }
        for annotation in annotations where !annotation.isRedaction {
            draw(annotation, on: base, in: context)
        }
    }

    private static func draw(_ annotation: Annotation, on base: CapturedImage, in context: CGContext) {
        let style = annotation.style
        let color = style.color.cgColor
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(style.size.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.shape {
        case let .arrow(from, to):
            context.addPath(arrow(from: from, to: to, width: style.size.lineWidth))
            context.fillPath()
        case let .line(from, to):
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        case let .rectangle(rect):
            let radius = min(style.size.lineWidth, rect.width / 2, rect.height / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
        case let .ellipse(rect):
            context.strokeEllipse(in: rect)
        case let .pen(points):
            context.addPath(smoothPath(points))
            context.strokePath()
        case let .highlighter(points):
            context.setBlendMode(.multiply)
            context.setAlpha(0.45)
            context.setLineWidth(style.highlighterWidth)
            context.setLineCap(.butt)
            context.addPath(smoothPath(points))
            context.strokePath()
        case let .text(text, origin):
            draw(text, at: origin, font: style.font, color: color, in: context)
        case let .counter(number, center):
            let radius = style.size.counterRadius
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.35))
            context.fillEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2,
            ))
            context.setShadow(offset: .zero, blur: 0, color: nil)
            let font = NSFont.monospacedDigitSystemFont(ofSize: radius * (number > 99 ? 0.85 : 1.15), weight: .bold)
            let size = ("\(number)" as NSString).size(withAttributes: [.font: font])
            let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
            draw("\(number)", at: origin, font: font, color: style.color.contrasting, in: context)
        case let .pixelate(rect):
            drawFiltered(rect, of: base, in: context) { image, scale in
                // Whole blocks of averaged color, large enough that text
                // cannot be reconstructed from them.
                let block = max(10, style.size.lineWidth * 3) * scale
                return image.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                    kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: 0, y: 0),
                ])
            }
        case let .blur(rect):
            drawFiltered(rect, of: base, in: context) { image, scale in
                image.clampedToExtent().applyingGaussianBlur(sigma: Double(max(8, style.size.lineWidth * 3) * scale))
            }
        }
    }

    private static func draw(_ text: String, at origin: CGPoint, font: NSFont, color: CGColor, in context: CGContext) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        (text as NSString).draw(at: origin, withAttributes: [
            .font: font, .foregroundColor: NSColor(cgColor: color) ?? .red,
        ])
    }

    /// An arrow that widens from its tail to the head.
    private static func arrow(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0.5 else { return path }
        let head = min(10 + width * 3.2, length)
        let headHalf = head * 0.52
        let neckHalf = min(width * 0.75, headHalf * 0.6)
        let tailHalf = neckHalf * 0.35
        let neck = length - head * 0.82

        path.move(to: CGPoint(x: 0, y: -tailHalf))
        path.addLine(to: CGPoint(x: neck, y: -neckHalf))
        path.addLine(to: CGPoint(x: length - head, y: -headHalf))
        path.addLine(to: CGPoint(x: length, y: 0))
        path.addLine(to: CGPoint(x: length - head, y: headHalf))
        path.addLine(to: CGPoint(x: neck, y: neckHalf))
        path.addLine(to: CGPoint(x: 0, y: tailHalf))
        path.closeSubpath()

        var transform = CGAffineTransform(translationX: from.x, y: from.y).rotated(by: atan2(
            to.y - from.y,
            to.x - from.x,
        ))
        return path.copy(using: &transform) ?? path
    }

    /// Curves through the midpoints, which hides the corners of mouse movement.
    private static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        if points.count < 3 {
            path.addLine(to: last)
            return path
        }
        for index in 1 ..< points.count - 1 {
            let point = points[index], next = points[index + 1]
            path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        path.addLine(to: last)
        return path
    }

    private static let filterContext = CIContext(options: [.cacheIntermediates: false])

    private static func drawFiltered(
        _ rect: CGRect, of base: CapturedImage, in context: CGContext, _ filter: (CIImage, CGFloat) -> CIImage,
    ) {
        let frame = CGRect(origin: .zero, size: base.size)
        let pixels = DisplayGeometry.pixelRect(of: rect, in: frame, scale: base.scale)
        guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1,
              let crop = base.image.cropping(to: pixels) else { return }
        let input = CIImage(cgImage: crop)
        guard let output = filterContext.createCGImage(filter(input, base.scale), from: input.extent) else { return }
        let target = CGRect(
            x: pixels.minX / base.scale, y: pixels.minY / base.scale,
            width: pixels.width / base.scale, height: pixels.height / base.scale,
        )
        drawUpright(output, in: target, context: context)
    }

    /// Draws an image in a context whose y axis points down.
    static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: rect)
        context.restoreGState()
    }
}

nonisolated extension Annotation {
    var isRedaction: Bool {
        switch shape {
        case .pixelate, .blur: true
        default: false
        }
    }
}
