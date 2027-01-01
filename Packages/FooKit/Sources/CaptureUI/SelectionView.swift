import AppKit
import CaptureEngine
import FooCore
import FooUI
import SwiftUI

/// Draws the selection on one display and handles its events.
///
/// The view is flipped, so its coordinates are those of ScreenCaptureKit
/// relative to the display.
final class SelectionView: NSView {
    private enum Drag {
        /// The mouse went down but has not moved far enough yet.
        case pending(CGPoint)
        case creating(start: CGPoint)
        case moving(from: CGPoint, original: CGRect)
        case resizing(RectGeometry.Handle, from: CGPoint, original: CGRect)
    }

    private let displayID: CGDirectDisplayID
    private let displayFrame: CGRect
    private let screenshot: CapturedImage?
    /// The overlay lets go of its panels when it closes, which ends the cycle.
    private let overlay: SelectionOverlay

    private var rect: CGRect?
    private var selectedWindow: ScreenContent.Window?
    private var hovered: ScreenContent.Window?
    private var drag: Drag?
    private var isSpaceDown = false
    /// The mouse is up and the toolbar is visible.
    private var isAdjusting = false

    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let badge = SelectionBadge()
    private let magnifier: MagnifierView?
    private var toolbar: NSView?
    private var toolbarSize = CGSize.zero

    init(displayID: CGDirectDisplayID, displayFrame: CGRect, screenshot: CapturedImage?, overlay: SelectionOverlay) {
        self.displayID = displayID
        self.displayFrame = displayFrame
        self.screenshot = screenshot
        self.overlay = overlay
        self.magnifier = screenshot.map(MagnifierView.init)
        super.init(frame: CGRect(origin: .zero, size: displayFrame.size))
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(tr("Select an area or a window"))

        if let screenshot {
            let background = NSImageView(frame: bounds)
            background.image = NSImage(cgImage: screenshot.image, size: bounds.size)
            background.imageScaling = .scaleAxesIndependently
            background.autoresizingMask = [.width, .height]
            addSubview(background)
        }
        let shapes = PassthroughView(frame: bounds)
        shapes.autoresizingMask = [.width, .height]
        shapes.wantsLayer = true
        addSubview(shapes)

        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.38).cgColor
        border.fillColor = nil
        border.lineWidth = 1.5
        handles.fillColor = NSColor.white.cgColor
        handles.lineWidth = 1.5
        handles.shadowOpacity = 0.35
        handles.shadowRadius = 1.5
        handles.shadowOffset = .zero
        for layer in [dim, border, handles] {
            // Everything follows the pointer, so implicit animations only lag.
            layer.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
            shapes.layer?.addSublayer(layer)
        }
        addSubview(badge)
        if let magnifier { addSubview(magnifier) }
        redraw()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    var selection: Selection? {
        rect.map {
            Selection(
                displayID: displayID,
                displayFrame: displayFrame,
                rect: $0.offsetBy(dx: displayFrame.minX, dy: displayFrame.minY),
                window: selectedWindow,
                screenshot: screenshot,
            )
        }
    }

    func clear() {
        rect = nil
        selectedWindow = nil
        hovered = nil
        magnifier?.isHidden = true
        setAdjusting(false)
        redraw()
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
        ))
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        pointerMoved(to: location(of: event))
    }

    override func mouseEntered(with event: NSEvent) {
        takeKeyboard()
        pointerMoved(to: location(of: event))
    }

    override func mouseExited(with _: NSEvent) {
        hovered = nil
        magnifier?.isHidden = true
        redraw()
    }

    /// Shows the window below the pointer before the mouse has moved.
    func updateHover() {
        guard let panel = window else { return }
        let point = convert(panel.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) { pointerMoved(to: point) }
    }

    private func takeKeyboard() {
        // Without this the keyboard would stay with the display where the
        // selection began.
        if !isAdjusting, drag == nil { window?.makeKey() }
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func pointerMoved(to point: CGPoint) {
        if isAdjusting {
            cursor(at: point).set()
            return
        }
        NSCursor.crosshair.set()
        let global = CGPoint(x: point.x + displayFrame.minX, y: point.y + displayFrame.minY)
        hovered = overlay.windows.first { $0.frame.contains(global) }
        magnifier?.show(at: point, in: bounds)
        redraw()
    }

    private func cursor(at point: CGPoint) -> NSCursor {
        guard let rect, overlay.accessory?.locksSelection != true else { return .arrow }
        switch RectGeometry.handle(at: point, of: rect) {
        case .topLeft: return .frameResize(position: .topLeft, directions: .all)
        case .topRight: return .frameResize(position: .topRight, directions: .all)
        case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
        case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
        case .top, .bottom: return .frameResize(position: .top, directions: .all)
        case .left, .right: return .frameResize(position: .left, directions: .all)
        case nil: return rect.contains(point) ? .openHand : .crosshair
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = location(of: event)
        if isAdjusting, let rect {
            guard overlay.accessory?.locksSelection != true else { return }
            if let handle = RectGeometry.handle(at: point, of: rect) {
                drag = .resizing(handle, from: point, original: rect)
            } else if rect.contains(point) {
                if event.clickCount == 2 {
                    overlay.accessory?.performDefaultAction()
                    return
                }
                drag = .moving(from: point, original: rect)
                NSCursor.closedHand.set()
            } else {
                setAdjusting(false)
                drag = .pending(point)
            }
        } else {
            drag = .pending(point)
        }
        overlay.selectionBegan(in: self)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = clamped(location(of: event))
        let keepsShape = event.modifierFlags.contains(.shift)
        switch drag {
        case let .pending(start):
            guard overlay.mode == .area, hypot(point.x - start.x, point.y - start.y) > 3 else { return }
            drag = .creating(start: start)
            selectedWindow = nil
            rect = RectGeometry.rect(from: start, to: point, square: keepsShape, in: bounds)
        case let .creating(start):
            if isSpaceDown, let rect {
                // Space moves the whole rectangle while it is being drawn.
                let offset = CGSize(width: event.deltaX, height: event.deltaY)
                let moved = RectGeometry.move(rect, by: offset, in: bounds)
                drag = .creating(start: CGPoint(
                    x: start.x + moved.minX - rect.minX, y: start.y + moved.minY - rect.minY,
                ))
                self.rect = moved
            } else {
                rect = RectGeometry.rect(from: start, to: point, square: keepsShape, in: bounds)
            }
        case let .moving(from, original):
            selectedWindow = nil
            let offset = CGSize(width: point.x - from.x, height: point.y - from.y)
            rect = RectGeometry.move(original, by: offset, in: bounds)
        case let .resizing(handle, from, original):
            selectedWindow = nil
            let offset = CGSize(width: point.x - from.x, height: point.y - from.y)
            rect = RectGeometry.resize(original, handle: handle, by: offset, keepsAspect: keepsShape, in: bounds)
        case nil:
            return
        }
        if case .moving = drag { magnifier?.isHidden = true } else { magnifier?.show(at: point, in: bounds) }
        placeAccessory()
        redraw()
    }

    override func mouseUp(with _: NSEvent) {
        defer { drag = nil }
        switch drag {
        case .pending:
            selectedWindow = hovered
            let global = hovered?.frame ?? displayFrame
            guard overlay.mode == .area || hovered != nil else { return }
            rect = global.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY).intersection(bounds)
        case .creating:
            guard let rect, rect.width >= RectGeometry.minimumSize, rect.height >= RectGeometry.minimumSize else {
                clear()
                return
            }
        case .moving, .resizing: break
        case nil: return
        }
        if overlay.accessory == nil {
            overlay.finish()
        } else {
            setAdjusting(true)
        }
    }

    override func rightMouseDown(with _: NSEvent) {
        // Goes back one step, then cancels.
        if isAdjusting, overlay.accessory?.locksSelection != true {
            clear()
            updateHover()
        } else if !isAdjusting {
            overlay.cancel()
        }
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), bounds.width), y: min(max(point.y, 0), bounds.height))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if overlay.accessory?.handleKeyDown(event) == true, isAdjusting { return }
        switch event.keyCode {
        case 53: overlay.cancel() // Escape
        case 36, 76: // Return, Enter
            if isAdjusting { overlay.accessory?.performDefaultAction() }
        case 49: isSpaceDown = true
        case 123: nudge(event, x: -1, y: 0)
        case 124: nudge(event, x: 1, y: 0)
        case 125: nudge(event, x: 0, y: 1)
        case 126: nudge(event, x: 0, y: -1)
        case 8 where !isAdjusting: copyColor() // C
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { isSpaceDown = false }
    }

    /// Arrow keys move the selection, with Option they resize it.
    private func nudge(_ event: NSEvent, x: CGFloat, y: CGFloat) {
        guard isAdjusting, let rect, overlay.accessory?.locksSelection != true else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let offset = CGSize(width: x * step, height: y * step)
        selectedWindow = nil
        self.rect = event.modifierFlags.contains(.option)
            ? RectGeometry.resize(rect, handle: .bottomRight, by: offset, keepsAspect: false, in: bounds)
            : RectGeometry.move(rect, by: offset, in: bounds)
        placeAccessory()
        redraw()
    }

    private func copyColor() {
        guard let magnifier, let color = magnifier.color else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(color, forType: .string)
        Toast.show(tr("Copied \(color)"), symbol: "eyedropper.halffull")
    }

    // MARK: Accessory

    private func setAdjusting(_ isAdjusting: Bool) {
        self.isAdjusting = isAdjusting
        if isAdjusting {
            magnifier?.isHidden = true
            if toolbar == nil, let accessory = overlay.accessory {
                if let selection { accessory.selectionWillAppear(selection) }
                if let canvas = accessory.canvas { addSubview(canvas) }
                // The toolbar changes its size when a tool shows more options.
                let content = accessory.toolbar.fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                        guard let self else { return }
                        toolbarSize = size
                        placeAccessory()
                        // The handles disappear when a tool is chosen.
                        redraw()
                    }
                let toolbar = FirstClickHostingView(rootView: content.fooTheme())
                toolbar.sizingOptions = [.intrinsicContentSize]
                addSubview(toolbar)
                // Its size is zero until the first layout.
                toolbar.layoutSubtreeIfNeeded()
                toolbarSize = toolbar.fittingSize
                self.toolbar = toolbar
            }
            placeAccessory()
        } else {
            overlay.accessory?.canvas?.removeFromSuperview()
            toolbar?.removeFromSuperview()
            toolbar = nil
        }
        redraw()
    }

    private func placeAccessory() {
        guard isAdjusting, let rect, let selection else { return }
        overlay.accessory?.canvas?.frame = rect
        overlay.accessory?.selectionDidChange(selection)
        guard let toolbar else { return }
        // Keep clear of the menu bar and the camera housing.
        let safeArea = CGRect(x: 0, y: 32, width: bounds.width, height: bounds.height - 32)
        toolbar.frame = CGRect(
            origin: RectGeometry.toolbarOrigin(size: toolbarSize, selection: rect, in: safeArea), size: toolbarSize,
        )
    }

    // MARK: Drawing

    private func redraw() {
        let hoveredRect = hovered?.frame.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY).intersection(bounds)
        let visible = rect ?? hoveredRect
        let path = CGMutablePath(rect: bounds, transform: nil)
        if let visible { path.addRect(visible) }
        dim.path = path

        let accent = NSColor.controlAccentColor.cgColor
        border.strokeColor = accent
        border.path = visible.map { CGPath(rect: $0.insetBy(dx: -0.75, dy: -0.75), transform: nil) }

        let showsHandles = isAdjusting && overlay.accessory?.locksSelection != true
        handles.strokeColor = accent
        handles.isHidden = !showsHandles
        if showsHandles, let rect {
            let dots = CGMutablePath()
            for handle in RectGeometry.Handle.allCases {
                let center = handle.position(in: rect)
                dots.addEllipse(in: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
            }
            handles.path = dots
        }

        badge.isHidden = visible == nil
        if let visible {
            let title = rect == nil ? hovered.map { $0.title.isEmpty ? $0.app : $0.title } : nil
            badge.show(size: visible.size, title: title)
            let above = visible.minY - badge.frame.height - 6
            badge.setFrameOrigin(CGPoint(x: max(visible.minX, 6), y: above >= 34 ? above : visible.minY + 6))
        }
    }
}

/// Draws layers without taking part in event handling.
private final class PassthroughView: NSView {
    override var isFlipped: Bool {
        true
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

/// The size of the selection, or the name of the window below the pointer.
private final class SelectionBadge: NSView {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        layer?.cornerRadius = 6
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func show(size: CGSize, title: String?) {
        let dimensions = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        label.stringValue = title.map { "\($0)  \(dimensions)" } ?? dimensions
        let fitting = label.fittingSize
        let width = min(fitting.width, 360)
        label.frame = CGRect(x: 8, y: 4, width: width, height: fitting.height)
        setFrameSize(CGSize(width: width + 16, height: fitting.height + 8))
    }
}
