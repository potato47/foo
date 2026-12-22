import CoreGraphics

/// The arithmetic of rectangles that the user drags and resizes. The origin is at the top left.
public nonisolated enum RectGeometry {
    public enum Handle: CaseIterable, Sendable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        public var movesLeft: Bool {
            [.topLeft, .left, .bottomLeft].contains(self)
        }

        public var movesRight: Bool {
            [.topRight, .right, .bottomRight].contains(self)
        }

        public var movesTop: Bool {
            [.topLeft, .top, .topRight].contains(self)
        }

        public var movesBottom: Bool {
            [.bottomLeft, .bottom, .bottomRight].contains(self)
        }

        public func position(in rect: CGRect) -> CGPoint {
            CGPoint(
                x: movesLeft ? rect.minX : movesRight ? rect.maxX : rect.midX,
                y: movesTop ? rect.minY : movesBottom ? rect.maxY : rect.midY,
            )
        }
    }

    public static let minimumSize: CGFloat = 8

    /// The rectangle between two corners, limited to `bounds`.
    public static func rect(from start: CGPoint, to end: CGPoint, square: Bool, in bounds: CGRect) -> CGRect {
        var end = end
        if square {
            let side = max(abs(end.x - start.x), abs(end.y - start.y))
            let limitX = end.x < start.x ? start.x - bounds.minX : bounds.maxX - start.x
            let limitY = end.y < start.y ? start.y - bounds.minY : bounds.maxY - start.y
            let length = min(side, limitX, limitY)
            end.x = start.x + (end.x < start.x ? -length : length)
            end.y = start.y + (end.y < start.y ? -length : length)
        }
        return CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y),
        ).intersection(bounds)
    }

    /// Moves a rectangle and keeps its size at the edges of `bounds`.
    public static func move(_ rect: CGRect, by offset: CGSize, in bounds: CGRect) -> CGRect {
        var moved = rect.offsetBy(dx: offset.width, dy: offset.height)
        moved.origin.x = min(max(moved.minX, bounds.minX), bounds.maxX - rect.width)
        moved.origin.y = min(max(moved.minY, bounds.minY), bounds.maxY - rect.height)
        return moved
    }

    /// Drags one handle. Dragging past the opposite edge flips the rectangle.
    public static func resize(
        _ rect: CGRect, handle: Handle, by offset: CGSize, keepsAspect: Bool, in bounds: CGRect,
    ) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if handle.movesLeft { minX += offset.width }
        if handle.movesRight { maxX += offset.width }
        if handle.movesTop { minY += offset.height }
        if handle.movesBottom { maxY += offset.height }

        let isCorner = (handle.movesLeft || handle.movesRight) && (handle.movesTop || handle.movesBottom)
        if keepsAspect, isCorner, rect.width > 0, rect.height > 0 {
            let factor = max((maxX - minX) / rect.width, (maxY - minY) / rect.height, 0)
            let width = rect.width * factor, height = rect.height * factor
            if handle.movesLeft { minX = maxX - width } else { maxX = minX + width }
            if handle.movesTop { minY = maxY - height } else { maxY = minY + height }
        }
        let result = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        return result.intersection(bounds)
    }

    public static func handle(at point: CGPoint, of rect: CGRect, tolerance: CGFloat = 8) -> Handle? {
        // Corners first, because they overlap the edges on small rectangles.
        let ordered: [Handle] = [.topLeft, .topRight, .bottomLeft, .bottomRight, .top, .bottom, .left, .right]
        if let handle = ordered.first(where: {
            let position = $0.position(in: rect)
            return abs(position.x - point.x) <= tolerance && abs(position.y - point.y) <= tolerance
        }) { return handle }

        // Edges can be grabbed anywhere along their length.
        let isWithinX = point.x > rect.minX && point.x < rect.maxX
        let isWithinY = point.y > rect.minY && point.y < rect.maxY
        let reach = tolerance / 2
        if isWithinX, abs(point.y - rect.minY) <= reach { return .top }
        if isWithinX, abs(point.y - rect.maxY) <= reach { return .bottom }
        if isWithinY, abs(point.x - rect.minX) <= reach { return .left }
        if isWithinY, abs(point.x - rect.maxX) <= reach { return .right }
        return nil
    }

    /// Where the toolbar goes: below the selection, above it if there is no
    /// room, otherwise inside at the bottom.
    public static func toolbarOrigin(size: CGSize, selection: CGRect, in bounds: CGRect, gap: CGFloat = 10) -> CGPoint {
        let x = min(max(selection.midX - size.width / 2, bounds.minX + gap), bounds.maxX - size.width - gap)
        let below = selection.maxY + gap
        if below + size.height + gap <= bounds.maxY { return CGPoint(x: x, y: below) }
        let above = selection.minY - gap - size.height
        if above >= bounds.minY + gap { return CGPoint(x: x, y: above) }
        return CGPoint(x: x, y: selection.maxY - size.height - gap)
    }

    /// Where the magnifier goes: next to the pointer, on the side with room.
    public static func magnifierOrigin(
        size: CGSize,
        pointer: CGPoint,
        in bounds: CGRect,
        gap: CGFloat = 20,
    ) -> CGPoint {
        let x = pointer.x + gap + size.width <= bounds.maxX ? pointer.x + gap : pointer.x - gap - size.width
        let y = pointer.y + gap + size.height <= bounds.maxY ? pointer.y + gap : pointer.y - gap - size.height
        return CGPoint(x: x, y: y)
    }
}
