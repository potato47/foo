import AppKit

// A window with known content for the end-to-end tests.
// Usage: target X Y WIDTH HEIGHT SECONDS [scroll|animate]. Prints its window number when it is visible.

final class ContentView: NSView {
    var showsMotion = false

    override var isFlipped: Bool {
        true
    }

    override func draw(_: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black,
        ]
        for row in 0 ..< Int(bounds.height / 40) {
            let y = CGFloat(row) * 40
            NSColor(hue: CGFloat(row % 17) / 17, saturation: 0.5, brightness: 0.95, alpha: 1).setFill()
            CGRect(x: 0, y: y, width: 60 + CGFloat((row * 37) % 90), height: 34).fill()
            ("Row \(row) — Hello Foo 你好世界 \(row * row)" as NSString)
                .draw(at: CGPoint(x: 170, y: y + 8), withAttributes: attributes)
        }
        if showsMotion {
            NSColor.systemRed.setFill()
            let time = Date().timeIntervalSinceReferenceDate
            CGRect(x: 100 + 100 * sin(time * 3), y: 60, width: 40, height: 40).fill()
        }
    }
}

let numbers = CommandLine.arguments.dropFirst().prefix(5).compactMap(Double.init)
guard numbers.count == 5 else { fatalError("usage: target X Y WIDTH HEIGHT SECONDS [scroll|animate]") }
let mode = CommandLine.arguments.dropFirst(6).first

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let screenHeight = NSScreen.screens[0].frame.height
let frame = CGRect(x: numbers[0], y: screenHeight - numbers[1] - numbers[3], width: numbers[2], height: numbers[3])
let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
window.setFrame(frame, display: false)
window.title = "Foo Test Target"
window.level = .floating
// Also while another app is in full screen, because windows of other spaces cannot be captured.
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

let content = ContentView(frame: CGRect(x: 0, y: 0, width: frame.width, height: mode == "scroll" ? 4000 : frame.height))
if mode == "scroll" {
    let scrollView = NSScrollView()
    scrollView.documentView = content
    window.contentView = scrollView
    content.scroll(.zero)
    let start = Date()
    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        guard Date().timeIntervalSince(start) > 2 else { return }
        let clip = scrollView.contentView
        clip.scroll(to: CGPoint(x: 0, y: min(clip.bounds.minY + 12, content.frame.height - clip.bounds.height)))
        scrollView.reflectScrolledClipView(clip)
    }
} else {
    window.contentView = content
}

if mode == "animate" {
    content.showsMotion = true
    Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in content.needsDisplay = true }
}

window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
    print(window.windowNumber)
    fflush(stdout)
}

DispatchQueue.main.asyncAfter(deadline: .now() + numbers[4]) { exit(0) }
app.run()
