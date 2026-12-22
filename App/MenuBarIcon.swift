import AppKit

/// The app icon as a template image: an f whose bar runs into an infinity sign,
/// which reads as "foo".
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: CGSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.6
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            // The infinity sign: two loops joined by the lines that touch both.
            let center = CGPoint(x: 12.3, y: 11.3)
            let offset: CGFloat = 3.5
            let radius: CGFloat = 2.5
            let angle = acos(-radius / offset) * 180 / .pi
            path.appendArc(
                withCenter: CGPoint(x: center.x + offset, y: center.y),
                radius: radius,
                startAngle: angle,
                endAngle: -angle,
                clockwise: true,
            )
            path.appendArc(
                withCenter: CGPoint(x: center.x - offset, y: center.y),
                radius: radius,
                startAngle: 180 - angle,
                endAngle: 180 + angle,
                clockwise: false,
            )
            path.close()

            // The f stands on the same line, and its bar meets the top of the left loop.
            let stem: CGFloat = 3.4
            let hook: CGFloat = 2.8
            path.move(to: CGPoint(x: stem, y: center.y + radius))
            path.line(to: CGPoint(x: stem, y: 3 + hook))
            path.appendArc(
                withCenter: CGPoint(x: stem + hook, y: 3 + hook),
                radius: hook,
                startAngle: 180,
                endAngle: 270,
                clockwise: false,
            )
            path.move(to: CGPoint(x: stem - 1.7, y: center.y - radius))
            path.line(to: CGPoint(x: center.x - offset, y: center.y - radius))
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
