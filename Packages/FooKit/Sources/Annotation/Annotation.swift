import AppKit
import FooCore
import FooUI

/// One mark on an image. Coordinates are points with the origin at the top left
/// of the image.
public nonisolated struct Annotation: Identifiable, Equatable, Sendable {
    public nonisolated enum Shape: Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case line(from: CGPoint, to: CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case pen([CGPoint])
        case highlighter([CGPoint])
        case text(String, origin: CGPoint)
        case counter(Int, center: CGPoint)
        case pixelate(CGRect)
        case blur(CGRect)
    }

    public let id: UUID
    public var shape: Shape
    public var style: AnnotationStyle

    public init(id: UUID = UUID(), shape: Shape, style: AnnotationStyle) {
        self.id = id
        self.shape = shape
        self.style = style
    }
}

public nonisolated struct AnnotationStyle: Equatable, Sendable {
    public nonisolated enum Color: String, CaseIterable, SettingValue {
        case red, orange, yellow, green, blue, purple, black, white

        public var cgColor: CGColor {
            switch self {
            case .red: CGColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
            case .orange: CGColor(srgbRed: 1, green: 0.58, blue: 0, alpha: 1)
            case .yellow: CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)
            case .green: CGColor(srgbRed: 0.2, green: 0.78, blue: 0.35, alpha: 1)
            case .blue: CGColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)
            case .purple: CGColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1)
            case .black: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)
            case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            }
        }

        /// The color of a number on a filled circle.
        var contrasting: CGColor {
            self == .white || self == .yellow ? Self.black.cgColor : Self.white.cgColor
        }
    }

    public nonisolated enum Size: String, CaseIterable, SettingValue {
        case small, medium, large

        public var lineWidth: CGFloat {
            switch self {
            case .small: 2
            case .medium: 4
            case .large: 7
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .small: 14
            case .medium: 20
            case .large: 32
            }
        }

        var counterRadius: CGFloat {
            switch self {
            case .small: 11
            case .medium: 15
            case .large: 21
            }
        }
    }

    public var color: Color
    public var size: Size

    public init(color: Color = .red, size: Size = .medium) {
        self.color = color
        self.size = size
    }

    var font: NSFont {
        .systemFont(ofSize: size.fontSize, weight: .semibold)
    }

    var highlighterWidth: CGFloat {
        size.lineWidth * 5
    }
}

public enum AnnotationTool: String, CaseIterable, Identifiable {
    case arrow, line, rectangle, ellipse, pen, highlighter, text, counter, pixelate, blur, crop

    public var id: String {
        rawValue
    }

    /// The tools for a selection that is still on screen. Resizing the
    /// selection replaces cropping there.
    public static let inline = allCases.filter { $0 != .crop }

    public var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .pen: "scribble"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .counter: "1.circle"
        case .pixelate: "squareshape.split.3x3"
        case .blur: "drop.halffull"
        case .crop: "crop"
        }
    }

    public var title: String {
        switch self {
        case .arrow: tr("Arrow")
        case .line: tr("Line")
        case .rectangle: tr("Rectangle")
        case .ellipse: tr("Ellipse")
        case .pen: tr("Pen")
        case .highlighter: tr("Highlighter")
        case .text: tr("Text")
        case .counter: tr("Number")
        case .pixelate: tr("Pixelate")
        case .blur: tr("Blur")
        case .crop: tr("Crop")
        }
    }

    var usesColor: Bool {
        ![.pixelate, .blur, .crop].contains(self)
    }

    var usesSize: Bool {
        self != .crop
    }

    /// Drawing over an existing mark must not move it.
    var isFreehand: Bool {
        [.pen, .highlighter].contains(self)
    }
}

// MARK: - Geometry

nonisolated extension Annotation {
    /// The area to redraw and to outline when selected.
    var bounds: CGRect {
        switch shape {
        case let .arrow(from, to), let .line(from, to):
            CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
        case let .rectangle(rect), let .ellipse(rect), let .pixelate(rect), let .blur(rect):
            rect
        case let .pen(points), let .highlighter(points):
            Self.boundingBox(of: points)
        case let .text(text, origin):
            CGRect(origin: origin, size: Self.size(of: text, font: style.font))
        case let .counter(_, center):
            CGRect(origin: center, size: .zero).insetBy(dx: -style.size.counterRadius, dy: -style.size.counterRadius)
        }
    }

    static func size(of text: String, font: NSFont) -> CGSize {
        let text = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    func contains(_ point: CGPoint) -> Bool {
        let reach = max(6, style.size.lineWidth / 2 + 4)
        switch shape {
        case let .arrow(from, to), let .line(from, to):
            return Self.distance(from: point, toSegment: from, to) <= reach
        case let .rectangle(rect):
            return rect.insetBy(dx: -reach, dy: -reach).contains(point) && !rect.insetBy(dx: reach, dy: reach)
                .contains(point)
        case let .ellipse(rect):
            guard rect.width > 0, rect.height > 0 else { return false }
            let x = (point.x - rect.midX) / (rect.width / 2), y = (point.y - rect.midY) / (rect.height / 2)
            return abs(hypot(x, y) - 1) * min(rect.width, rect.height) / 2 <= reach
        case let .pen(points):
            return Self.distance(from: point, toPath: points) <= reach
        case let .highlighter(points):
            return Self.distance(from: point, toPath: points) <= style.highlighterWidth / 2
        case .text, .counter, .pixelate, .blur:
            return bounds.contains(point)
        }
    }

    private static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        guard length > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
        return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
    }

    private static func distance(from point: CGPoint, toPath points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).map { distance(from: point, toSegment: $0, $1) }.min() ?? .infinity
    }

    func moved(by offset: CGSize) -> Annotation {
        func move(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x + offset.width, y: point.y + offset.height)
        }
        func move(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: offset.width, dy: offset.height)
        }
        var copy = self
        copy.shape = switch shape {
        case let .arrow(from, to): .arrow(from: move(from), to: move(to))
        case let .line(from, to): .line(from: move(from), to: move(to))
        case let .rectangle(rect): .rectangle(move(rect))
        case let .ellipse(rect): .ellipse(move(rect))
        case let .pen(points): .pen(points.map(move))
        case let .highlighter(points): .highlighter(points.map(move))
        case let .text(text, origin): .text(text, origin: move(origin))
        case let .counter(number, center): .counter(number, center: move(center))
        case let .pixelate(rect): .pixelate(move(rect))
        case let .blur(rect): .blur(move(rect))
        }
        return copy
    }

    /// A point that changes the shape when it is dragged.
    nonisolated enum Knob: Equatable {
        case start, end
        case edge(RectGeometry.Handle)
    }

    var knobs: [(knob: Knob, position: CGPoint)] {
        switch shape {
        case let .arrow(from, to), let .line(from, to):
            [(.start, from), (.end, to)]
        case let .rectangle(rect), let .ellipse(rect), let .pixelate(rect), let .blur(rect):
            RectGeometry.Handle.allCases.map { (.edge($0), $0.position(in: rect)) }
        case .pen, .highlighter, .text, .counter:
            []
        }
    }

    func reshaped(
        _ knob: Knob,
        from start: CGPoint,
        to point: CGPoint,
        constrained: Bool,
        in bounds: CGRect,
    ) -> Annotation {
        var copy = self
        func resized(_ rect: CGRect) -> CGRect {
            guard case let .edge(handle) = knob else { return rect }
            let offset = CGSize(width: point.x - start.x, height: point.y - start.y)
            return RectGeometry.resize(rect, handle: handle, by: offset, keepsAspect: constrained, in: bounds)
        }
        func ends(_ from: CGPoint, _ to: CGPoint) -> (CGPoint, CGPoint) {
            knob == .start
                ? (constrained ? Self.snapped(point, around: to) : point, to)
                : (from, constrained ? Self.snapped(point, around: from) : point)
        }
        switch shape {
        case let .arrow(from, to):
            let (from, to) = ends(from, to)
            copy.shape = .arrow(from: from, to: to)
        case let .line(from, to):
            let (from, to) = ends(from, to)
            copy.shape = .line(from: from, to: to)
        case let .rectangle(rect): copy.shape = .rectangle(resized(rect))
        case let .ellipse(rect): copy.shape = .ellipse(resized(rect))
        case let .pixelate(rect): copy.shape = .pixelate(resized(rect))
        case let .blur(rect): copy.shape = .blur(resized(rect))
        case .pen, .highlighter, .text, .counter: break
        }
        return copy
    }

    /// Limits the angle around `center` to steps of 45 degrees.
    static func snapped(_ point: CGPoint, around center: CGPoint) -> CGPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        let length = hypot(dx, dy)
        return CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
    }
}
