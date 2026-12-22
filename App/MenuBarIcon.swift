import AppKit

/// The app icon as a template image: a viewfinder corner and two rings.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let frame = NSBezierPath()
            frame.move(to: CGPoint(x: 2, y: 8))
            frame.line(to: CGPoint(x: 2, y: 5.5))
            frame.appendArc(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 5.5, y: 2), radius: 3.5)
            frame.line(to: CGPoint(x: 13, y: 2))
            frame.lineCapStyle = .round
            frame.lineWidth = 1.6
            frame.stroke()
            for x in [4.2, 9.8] {
                let ring = NSBezierPath(ovalIn: CGRect(x: x, y: 8.4, width: 7, height: 7))
                ring.lineWidth = 1.6
                ring.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}
