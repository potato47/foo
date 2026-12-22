import AppKit
import CaptureEngine
import FooCore
import FooUI
import Observation
import SwiftUI

/// Images that float above all windows.
@Observable
final class PinnedImages {
    static let shared = PinnedImages()

    private(set) var pins: [PinPanel] = []
    /// Pins that let clicks through cannot be clicked to undo that.
    private(set) var clickThroughCount = 0

    /// `origin` is the top left corner in AppKit coordinates.
    func pin(_ image: CapturedImage, at origin: CGPoint? = nil, onEdit: @escaping (CapturedImage) -> Void) {
        let panel = PinPanel(image: image, owner: self, onEdit: onEdit)
        let screen = NSScreen.withPointer?.visibleFrame ?? .zero
        var frame = CGRect(origin: .zero, size: image.size)
        let factor = min(1, screen.width * 0.8 / frame.width, screen.height * 0.8 / frame.height)
        frame.size = CGSize(width: frame.width * factor, height: frame.height * factor)
        if let origin, factor == 1 {
            frame.origin = CGPoint(x: origin.x, y: origin.y - frame.height)
        } else {
            frame.origin = CGPoint(x: screen.midX - frame.width / 2, y: screen.midY - frame.height / 2)
        }
        panel.setFrame(frame.insetBy(dx: -PinPanel.margin, dy: -PinPanel.margin), display: true)
        panel.fadeIn()
        pins.append(panel)
    }

    func close(_ panel: PinPanel) {
        pins.removeAll { $0 === panel }
        updateClickThrough()
        panel.fadeOut()
    }

    func closeAll() {
        pins.forEach { $0.fadeOut() }
        pins = []
        updateClickThrough()
    }

    func restoreInteraction() {
        pins.forEach { $0.ignoresMouseEvents = false }
        updateClickThrough()
    }

    func updateClickThrough() {
        clickThroughCount = pins.count { $0.ignoresMouseEvents }
    }
}

final class PinPanel: FloatingPanel {
    /// Room for the shadow around the image.
    static let margin: CGFloat = 16

    let image: CapturedImage
    private unowned let owner: PinnedImages
    private let onEdit: (CapturedImage) -> Void

    init(image: CapturedImage, owner: PinnedImages, onEdit: @escaping (CapturedImage) -> Void) {
        self.image = image
        self.owner = owner
        self.onEdit = onEdit
        super.init(level: .floating, acceptsKeyboard: true)
        contentView = PinView(panel: self)
    }

    /// Changes the size and keeps the point below the pointer in place.
    func zoom(by factor: CGFloat, around point: CGPoint) {
        let current = frame.insetBy(dx: Self.margin, dy: Self.margin)
        let limit = max(image.size.width, 40) * 6
        let width = min(max(current.width * factor, 40), limit)
        let scale = width / current.width
        guard abs(scale - 1) > 0.0001 else { return }
        let content = CGRect(
            x: point.x - (point.x - current.minX) * scale, y: point.y - (point.y - current.minY) * scale,
            width: width, height: current.height * scale,
        )
        setFrame(content.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
    }

    func resetZoom() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        zoom(by: image.size.width / (frame.width - Self.margin * 2), around: center)
        alphaValue = 1
    }

    func changeOpacity(by delta: CGFloat) {
        alphaValue = min(max(alphaValue + delta, 0.15), 1)
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.action(tr("Copy"), symbol: "doc.on.doc") { [image] in ImageOutput.copy(image) })
        menu.addItem(.action(tr("Annotate"), symbol: "pencil.tip.crop.circle") { [self] in
            onEdit(image)
            owner.close(self)
        })
        menu.addItem(.separator())
        menu.addItem(.action(tr("Actual Size"), symbol: "1.magnifyingglass") { [self] in resetZoom() })
        menu.addItem(.action(tr("Let Clicks Through"), symbol: "cursorarrow.rays") { [self] in
            ignoresMouseEvents = true
            owner.updateClickThrough()
            Toast.show(tr("Use the Foo menu to make pins clickable again"), symbol: "cursorarrow.rays")
        })
        menu.addItem(.separator())
        menu.addItem(.action(tr("Close"), symbol: "xmark") { [self] in owner.close(self) })
        menu.addItem(.action(tr("Close All"), symbol: "xmark.square") { [owner] in owner.closeAll() })
        return menu
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53, 51: owner.close(self) // Escape, Delete
        case 8 where event.modifierFlags.contains(.command): ImageOutput.copy(image)
        default: super.keyDown(with: event)
        }
    }
}

private final class PinView: NSView {
    private unowned let panel: PinPanel

    init(panel: PinPanel) {
        self.panel = panel
        super.init(frame: .zero)
        let imageView = NSImageView()
        imageView.image = NSImage(cgImage: panel.image.image, size: panel.image.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = 0.5
        imageView.layer?.borderColor = NSColor.gray.withAlphaComponent(0.5).cgColor

        let backing = NSView()
        backing.wantsLayer = true
        backing.shadow = NSShadow()
        backing.layer?.shadowOpacity = 0.45
        backing.layer?.shadowRadius = 9
        backing.layer?.shadowOffset = CGSize(width: 0, height: -2)
        for view in [backing, imageView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            // The image must not keep the panel from shrinking.
            view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            view.setContentCompressionResistancePriority(.init(1), for: .vertical)
        }
        addSubview(backing)
        backing.addSubview(imageView)
        NSLayoutConstraint.activate([
            backing.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PinPanel.margin),
            backing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PinPanel.margin),
            backing.topAnchor.constraint(equalTo: topAnchor, constant: PinPanel.margin),
            backing.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PinPanel.margin),
            imageView.leadingAnchor.constraint(equalTo: backing.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: backing.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: backing.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: backing.bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(tr("Pinned image"))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.insetBy(dx: PinPanel.margin, dy: PinPanel.margin).contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            PinnedImages.shared.close(panel)
        } else {
            panel.makeKey()
            panel.performDrag(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)
        if event.modifierFlags.contains(.option) {
            panel.changeOpacity(by: delta * 0.004)
        } else {
            panel.zoom(by: 1 + delta * 0.004, around: NSEvent.mouseLocation)
        }
    }

    override func magnify(with event: NSEvent) {
        panel.zoom(by: 1 + event.magnification, around: NSEvent.mouseLocation)
    }

    override func menu(for _: NSEvent) -> NSMenu? {
        panel.makeMenu()
    }
}
