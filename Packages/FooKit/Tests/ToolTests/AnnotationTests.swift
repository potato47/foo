@testable import Annotation
import AppKit
import CaptureEngine
import CoreGraphics
import Testing

struct AnnotationTests {
    /// White at 2x, with a black left half.
    private let base: CapturedImage = {
        let context = Self.context(width: 400, height: 200)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        return CapturedImage(image: context.makeImage()!, scale: 2)
    }()

    private let red = AnnotationStyle(color: .red, size: .medium)

    private static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        )!
    }

    /// The color at a point of the image, not at a pixel.
    private func color(_ image: CapturedImage, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let context = Self.context(width: image.image.width, height: image.image.height)
        context.draw(image.image, in: CGRect(x: 0, y: 0, width: image.image.width, height: image.image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = Int(y * image.scale) * context.bytesPerRow + Int(x * image.scale) * 4
        return [bytes[offset], bytes[offset + 1], bytes[offset + 2]]
    }

    private func isRed(_ color: [UInt8]) -> Bool {
        color[0] > 200 && color[1] < 110 && color[2] < 110
    }

    private func render(_ shapes: Annotation.Shape..., crop: CGRect? = nil) -> CapturedImage {
        AnnotationRenderer.render(base, annotations: shapes.map { Annotation(shape: $0, style: red) }, crop: crop)
    }

    @Test func `draws at the right place`() {
        let image = render(.rectangle(CGRect(x: 20, y: 10, width: 60, height: 30)))
        #expect(image.image.width == 400 && image.scale == 2)
        #expect(isRed(color(image, 20, 25)))
        #expect(isRed(color(image, 50, 10)))
        #expect(!isRed(color(image, 50, 25)))
        // Not mirrored at the horizontal axis.
        #expect(!isRed(color(image, 50, 90)))
    }

    @Test func `draws every shape`() {
        let shapes: [(Annotation.Shape, CGPoint)] = [
            (.arrow(from: CGPoint(x: 110, y: 50), to: CGPoint(x: 180, y: 50)), CGPoint(x: 170, y: 50)),
            (.line(from: CGPoint(x: 110, y: 50), to: CGPoint(x: 180, y: 50)), CGPoint(x: 140, y: 50)),
            (.ellipse(CGRect(x: 110, y: 10, width: 60, height: 60)), CGPoint(x: 110, y: 40)),
            (.pen([CGPoint(x: 110, y: 20), CGPoint(x: 150, y: 20), CGPoint(x: 180, y: 20)]), CGPoint(x: 150, y: 20)),
            (.counter(1, center: CGPoint(x: 150, y: 50)), CGPoint(x: 140, y: 50)),
        ]
        for (shape, point) in shapes {
            #expect(isRed(color(render(shape), point.x, point.y)), "\(shape)")
        }
    }

    @Test func `highlighting keeps the text readable`() {
        let image = render(.highlighter([CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 50)]))
        let onBlack = color(image, 80, 50), onWhite = color(image, 120, 50)
        #expect(onBlack.allSatisfy { $0 < 90 })
        #expect(onWhite[0] > 200 && onWhite[1] < 230)
    }

    /// Both filters must hide what is below, not only soften it.
    @Test func `hiding removes details`() {
        for shape in [
            Annotation.Shape.pixelate(CGRect(x: 80, y: 20, width: 40, height: 40)),
            .blur(CGRect(x: 80, y: 20, width: 40, height: 40)),
        ] {
            let image = render(shape)
            let edge = color(image, 101, 40)[0]
            #expect(edge < 250, "\(shape)")
            #expect(color(image, 60, 40) == [0, 0, 0])
            #expect(color(image, 140, 40) == [255, 255, 255])
        }
    }

    @Test @MainActor func `the canvas shows only the crop after it is confirmed`() async throws {
        let document = AnnotationDocument(image: base, tool: .crop)
        let canvas = AnnotationCanvas(document: document, drawsImage: true)
        document.change { $0.crop = CGRect(x: 90, y: 10, width: 80, height: 40) }
        let enter = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36,
        ))
        #expect(canvas.handleKeyDown(enter))
        #expect(document.tool == .arrow)
        try await Task.sleep(for: .milliseconds(100))
        #expect(canvas.frame.size == CGSize(width: 80, height: 40))
        #expect(!canvas.handleKeyDown(enter))

        // Nothing of the image may show around the canvas.
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        parent.addSubview(canvas)
        canvas.setFrameOrigin(CGPoint(x: 60, y: 30))
        let bitmap = try #require(parent.bitmapImageRepForCachingDisplay(in: parent.bounds))
        parent.cacheDisplay(in: parent.bounds, to: bitmap)
        let scale = bitmap.pixelsWide / 200
        #expect(bitmap.colorAt(x: 100 * scale, y: 50 * scale)?.alphaComponent == 1)
        #expect(bitmap.colorAt(x: 30 * scale, y: 50 * scale)?.alphaComponent == 0)
        #expect(bitmap.colorAt(x: 100 * scale, y: 15 * scale)?.alphaComponent == 0)
    }

    @Test func `crops after drawing`() {
        let image = render(
            .rectangle(CGRect(x: 20, y: 10, width: 60, height: 30)),
            crop: CGRect(x: 10, y: 5, width: 80, height: 40),
        )
        #expect(image.image.width == 160 && image.image.height == 80)
        #expect(isRed(color(image, 10, 20)))
    }

    @Test func `undo and redo`() {
        let document = AnnotationDocument(image: base)
        #expect(!document.hasChanges && !document.canUndo)
        let line = Annotation(shape: .line(from: .zero, to: CGPoint(x: 5, y: 5)), style: red)
        document.change { $0.annotations.append(line) }
        document.change { $0.crop = CGRect(x: 0, y: 0, width: 10, height: 10) }
        document.undo()
        #expect(document.annotations == [line] && document.state.crop == nil)
        document.undo()
        #expect(!document.hasChanges && document.canRedo)
        document.redo()
        #expect(document.annotations == [line])
        document.change { $0.annotations = [] }
        #expect(!document.canRedo)
    }

    /// A drag changes the document many times, but is one step for the user.
    @Test func `a drag is one undo step`() {
        let document = AnnotationDocument(image: base)
        let original = document.state
        for x in 1 ... 20 {
            document.preview { $0.annotations = [Annotation(
                shape: .rectangle(CGRect(x: 0, y: 0, width: x, height: x)),
                style: red,
            )] }
        }
        document.commitPreview(from: original)
        document.undo()
        #expect(document.annotations.isEmpty && !document.canUndo)
    }

    @Test func `counts up`() {
        let document = AnnotationDocument(image: base)
        #expect(document.nextNumber == 1)
        document.change { $0.annotations.append(Annotation(shape: .counter(4, center: .zero), style: red)) }
        #expect(document.nextNumber == 5)
    }

    @Test func `shift snaps lines`() {
        let point = Annotation.snapped(CGPoint(x: 100, y: 8), around: .zero)
        #expect(abs(point.y) < 0.001 && abs(point.x - 100.3) < 0.1)
    }
}
