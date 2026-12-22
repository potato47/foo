import CoreGraphics

/// Converts between the two coordinate systems of macOS.
///
/// AppKit has its origin at the bottom left of the main screen. ScreenCaptureKit
/// and Core Graphics have it at the top left. Both use points.
public enum DisplayGeometry {
    /// `mainHeight` is the height of the main screen. The conversion is its own
    /// inverse.
    public static func flip(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func flip(_ point: CGPoint, mainHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    /// The pixels of a display image that a rectangle covers, limited to the image.
    ///
    /// Edges are rounded to whole pixels, so that a crop never blends two rows.
    public static func pixelRect(of rect: CGRect, in display: CGRect, scale: CGFloat) -> CGRect {
        let minX = ((rect.minX - display.minX) * scale).rounded()
        let minY = ((rect.minY - display.minY) * scale).rounded()
        let maxX = ((rect.maxX - display.minX) * scale).rounded()
        let maxY = ((rect.maxY - display.minY) * scale).rounded()
        let bounds = CGRect(x: 0, y: 0, width: display.width * scale, height: display.height * scale)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
    }

    /// The display that shows the largest part of a rectangle.
    public static func bestDisplay<ID>(for rect: CGRect, among displays: [(id: ID, frame: CGRect)]) -> ID? {
        displays
            .map { (id: $0.id, area: $0.frame.intersection(rect).area) }
            .filter { $0.area > 0 }
            .max { $0.area < $1.area }?
            .id
    }

    /// Video encoders need even dimensions.
    public static func evenSize(_ size: CGSize) -> (width: Int, height: Int) {
        (max(2, Int(size.width) / 2 * 2), max(2, Int(size.height) / 2 * 2))
    }
}

extension CGRect {
    var area: CGFloat {
        isNull ? 0 : width * height
    }
}
