import CoreGraphics
import FooUI
import Testing

struct RectGeometryTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func `draws in every direction`() {
        let expected = CGRect(x: 10, y: 20, width: 30, height: 40)
        let corners = [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 60)]
        #expect(RectGeometry.rect(from: corners[0], to: corners[1], square: false, in: bounds) == expected)
        #expect(RectGeometry.rect(from: corners[1], to: corners[0], square: false, in: bounds) == expected)
    }

    @Test func `squares stay inside`() {
        let rect = RectGeometry.rect(
            from: CGPoint(x: 950, y: 10),
            to: CGPoint(x: 1000, y: 300),
            square: true,
            in: bounds,
        )
        #expect(rect == CGRect(x: 950, y: 10, width: 50, height: 50))
    }

    @Test func `moving keeps the size`() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 50)
        #expect(RectGeometry.move(rect, by: CGSize(width: -500, height: 9000), in: bounds)
            == CGRect(x: 0, y: 750, width: 100, height: 50))
    }

    @Test func `resizing past the opposite edge flips`() {
        let rect = CGRect(x: 100, y: 100, width: 50, height: 50)
        let flipped = RectGeometry.resize(
            rect,
            handle: .right,
            by: CGSize(width: -80, height: 0),
            keepsAspect: false,
            in: bounds,
        )
        #expect(flipped == CGRect(x: 70, y: 100, width: 30, height: 50))
    }

    @Test func `keeps the aspect`() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let larger = RectGeometry.resize(
            rect, handle: .bottomRight, by: CGSize(width: 100, height: 0), keepsAspect: true, in: bounds,
        )
        #expect(larger == CGRect(x: 100, y: 100, width: 300, height: 150))
    }

    @Test func `finds handles`() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        #expect(RectGeometry.handle(at: CGPoint(x: 101, y: 99), of: rect) == .topLeft)
        #expect(RectGeometry.handle(at: CGPoint(x: 150, y: 101), of: rect) == .top)
        #expect(RectGeometry.handle(at: CGPoint(x: 200, y: 150), of: rect) == nil)
    }

    @Test func `the toolbar is always visible`() {
        let size = CGSize(width: 400, height: 50)
        let selections = [
            CGRect(x: 300, y: 100, width: 300, height: 200), CGRect(x: 0, y: 700, width: 50, height: 100), bounds,
            CGRect(x: 990, y: 0, width: 10, height: 10),
        ]
        for selection in selections {
            let origin = RectGeometry.toolbarOrigin(size: size, selection: selection, in: bounds)
            #expect(bounds.contains(CGRect(origin: origin, size: size)))
        }
    }
}
