import AppKit
import CaptureEngine
import FooCore
import FooUI

/// Shows annotations and lets the user draw, move and edit them.
public final class AnnotationCanvas: NSView, NSTextViewDelegate {
    private enum Drag {
        case drawing(Annotation, start: CGPoint, original: AnnotationDocument.State)
        case moving(Annotation, start: CGPoint, original: AnnotationDocument.State)
        case reshaping(Annotation, Annotation.Knob, start: CGPoint, original: AnnotationDocument.State)
        case cropping(start: CGPoint, original: AnnotationDocument.State)
        case movingCrop(CGRect, start: CGPoint, original: AnnotationDocument.State)
        case resizingCrop(CGRect, RectGeometry.Handle, start: CGPoint, original: AnnotationDocument.State)
    }

    private let document: AnnotationDocument
    /// False when the image is already visible behind the canvas.
    private let drawsImage: Bool
    private var drag: Drag?
    private var textEditor: NSTextView?
    private var editedText: Annotation?

    public init(document: AnnotationDocument, drawsImage: Bool) {
        self.document = document
        self.drawsImage = drawsImage
        super.init(frame: CGRect(origin: .zero, size: document.visibleRect.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(tr("Annotated image"))
        observe()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public var isFlipped: Bool {
        true
    }

    override public var acceptsFirstResponder: Bool {
        true
    }

    override public func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    /// The part of the image that is visible. Everything while cropping.
    private var shownRect: CGRect {
        document.tool == .crop ? document.imageBounds : document.visibleRect
    }

    /// Redraws after every change to the document, whoever makes it.
    private func observe() {
        withObservationTracking {
            _ = (document.state, document.selectedID, document.tool, document.image.size)
        } onChange: { [weak self] in
            Task { @MainActor in self?.documentDidChange() }
        }
    }

    private func documentDidChange() {
        if document.tool != .text { endTextEditing() }
        if drawsImage { setFrameSize(shownRect.size) }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        observe()
    }

    // MARK: Drawing

    override public func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = shownRect.origin
        context.translateBy(x: -origin.x, y: -origin.y)
        // Views draw outside their bounds by default. Only the knobs may.
        context.saveGState()
        context.clip(to: shownRect)
        if drawsImage {
            context.interpolationQuality = .high
            AnnotationRenderer.drawUpright(document.image.image, in: document.imageBounds, context: context)
        }
        AnnotationRenderer.draw(
            document.annotations.filter { $0.id != editedText?.id },
            on: document.image,
            in: context,
        )
        context.restoreGState()
        drawSelection(in: context)
        if document.tool == .crop { drawCrop(in: context) }
    }

    private func drawSelection(in context: CGContext) {
        guard let selected = document.selected, selected.id != editedText?.id else { return }
        let accent = NSColor.controlAccentColor.cgColor
        if selected.knobs.isEmpty {
            context.setStrokeColor(accent)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(selected.bounds.insetBy(dx: -4, dy: -4))
            context.setLineDash(phase: 0, lengths: [])
        }
        for (_, position) in selected.knobs {
            drawKnob(at: position, color: accent, in: context)
        }
    }

    private func drawKnob(at position: CGPoint, color: CGColor, in context: CGContext) {
        let circle = CGRect(x: position.x - 4, y: position.y - 4, width: 8, height: 8)
        context.setFillColor(.white)
        context.fillEllipse(in: circle)
        context.setStrokeColor(color)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: circle)
    }

    private func drawCrop(in context: CGContext) {
        let crop = document.visibleRect
        context.setFillColor(CGColor(gray: 0, alpha: 0.5))
        context.addRect(document.imageBounds)
        context.addRect(crop)
        context.fillPath(using: .evenOdd)
        context.setStrokeColor(.white)
        context.setLineWidth(1)
        context.stroke(crop)
        for handle in RectGeometry.Handle.allCases {
            drawKnob(at: handle.position(in: crop), color: NSColor.controlAccentColor.cgColor, in: context)
        }
    }

    // MARK: Mouse

    override public func hitTest(_ point: NSPoint) -> NSView? {
        // Without a tool or marks the view behind handles the selection.
        guard document.tool != nil || !document.annotations.isEmpty else { return nil }
        return super.hitTest(point)
    }

    override public func resetCursorRects() {
        switch document.tool {
        case nil: addCursorRect(bounds, cursor: .arrow)
        case .text: addCursorRect(bounds, cursor: .iBeam)
        default: addCursorRect(bounds, cursor: .crosshair)
        }
    }

    private func location(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let origin = shownRect.origin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        let bounds = shownRect
        return CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    override public func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        endTextEditing()
        let point = location(of: event)
        let original = document.state

        if document.tool == .crop {
            let crop = document.visibleRect
            if let handle = RectGeometry.handle(at: point, of: crop) {
                drag = .resizingCrop(crop, handle, start: point, original: original)
            } else if document.state.crop != nil, crop.contains(point) {
                drag = .movingCrop(crop, start: point, original: original)
            } else {
                drag = .cropping(start: point, original: original)
            }
            return
        }

        if let selected = document.selected,
           let knob = selected.knobs.first(where: { hypot($0.position.x - point.x, $0.position.y - point.y) <= 9 }) {
            drag = .reshaping(selected, knob.knob, start: point, original: original)
            return
        }
        if document.tool?.isFreehand != true, let hit = document.annotations.last(where: { $0.contains(point) }) {
            document.selectedID = hit.id
            if case .text = hit.shape, event.clickCount == 2 || document.tool == .text {
                beginTextEditing(hit)
            } else {
                drag = .moving(hit, start: point, original: original)
            }
            return
        }

        document.selectedID = nil
        guard let tool = document.tool else { return }
        if tool == .text {
            let height = document.style.font.pointSize
            let annotation = Annotation(
                shape: .text("", origin: CGPoint(x: point.x, y: point.y - height * 0.7)),
                style: document.style,
            )
            beginTextEditing(annotation)
        } else if let shape = tool.shape(at: point, number: document.nextNumber) {
            let annotation = Annotation(shape: shape, style: document.style)
            document.preview { $0.annotations.append(annotation) }
            drag = .drawing(annotation, start: point, original: original)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        let point = clamped(location(of: event))
        let constrained = event.modifierFlags.contains(.shift)
        switch drag {
        case .drawing(var annotation, let start, let original):
            annotation.extend(from: start, to: point, constrained: constrained, in: shownRect)
            drag = .drawing(annotation, start: start, original: original)
            replace(annotation)
        case let .moving(annotation, start, _):
            replace(annotation.moved(by: CGSize(width: point.x - start.x, height: point.y - start.y)))
        case let .reshaping(annotation, knob, start, _):
            replace(annotation.reshaped(knob, from: start, to: point, constrained: constrained, in: shownRect))
        case let .cropping(start, _):
            let rect = RectGeometry.rect(from: start, to: point, square: constrained, in: document.imageBounds)
            document.preview { $0.crop = rect }
        case let .movingCrop(crop, start, _):
            let offset = CGSize(width: point.x - start.x, height: point.y - start.y)
            document.preview { $0.crop = RectGeometry.move(crop, by: offset, in: document.imageBounds) }
        case let .resizingCrop(crop, handle, start, _):
            let offset = CGSize(width: point.x - start.x, height: point.y - start.y)
            let rect = RectGeometry.resize(
                crop,
                handle: handle,
                by: offset,
                keepsAspect: constrained,
                in: document.imageBounds,
            )
            document.preview { $0.crop = rect }
        case nil: break
        }
    }

    override public func mouseUp(with _: NSEvent) {
        defer { drag = nil }
        switch drag {
        case let .drawing(annotation, _, original):
            if annotation.isTooSmall {
                document.preview { $0 = original }
            } else {
                document.commitPreview(from: original)
                // Shapes stay selected so that they can be adjusted at once.
                if !annotation.knobs.isEmpty { document.selectedID = annotation.id }
            }
        case let .moving(_, _, original), let .reshaping(_, _, _, original):
            document.commitPreview(from: original)
        case let .cropping(_, original), let .movingCrop(_, _, original), let .resizingCrop(_, _, _, original):
            if let crop = document.state.crop, crop.width < 8 || crop.height < 8 {
                document.preview { $0 = original }
            } else {
                document.commitPreview(from: original)
            }
        case nil: break
        }
    }

    private func replace(_ annotation: Annotation) {
        document.preview { state in
            guard let index = state.annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
            state.annotations[index] = annotation
        }
    }

    // MARK: Keyboard

    override public func keyDown(with event: NSEvent) {
        if !handleKeyDown(event) { super.keyDown(with: event) }
    }

    /// Returns true if the event was used.
    public func handleKeyDown(_ event: NSEvent) -> Bool {
        let modifiers = HotKey.Modifiers(event.modifierFlags)
        switch event.keyCode {
        case 51, 117: // Delete
            guard document.selectedID != nil else { return false }
            document.deleteSelected()
        case 36 where document.tool == .crop, 76 where document.tool == .crop: // Return
            document.tool = .arrow
        case 6 where modifiers == .command: // Z
            document.undo()
        case 6 where modifiers == [.command, .shift]:
            document.redo()
        case 53: // Escape
            if document.selectedID != nil {
                document.selectedID = nil
            } else if document.tool != nil {
                document.tool = nil
            } else {
                return false
            }
        case 123 ... 126:
            guard let selected = document.selected else { return false }
            let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
            let offset = switch event.keyCode {
            case 123: CGSize(width: -step, height: 0)
            case 124: CGSize(width: step, height: 0)
            case 125: CGSize(width: 0, height: step)
            default: CGSize(width: 0, height: -step)
            }
            document.change { state in
                guard let index = state.annotations.firstIndex(where: { $0.id == selected.id }) else { return }
                state.annotations[index] = selected.moved(by: offset)
            }
        default:
            return false
        }
        return true
    }

    /// Edit menu
    @objc func undo(_: Any?) {
        document.undo()
    }

    @objc func redo(_: Any?) {
        document.redo()
    }

    @objc func delete(_: Any?) {
        document.deleteSelected()
    }

    // MARK: Text

    private func beginTextEditing(_ annotation: Annotation) {
        guard case let .text(text, origin) = annotation.shape else { return }
        editedText = annotation
        let editor = NSTextView(frame: .zero)
        editor.delegate = self
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.font = annotation.style.font
        editor.textColor = NSColor(cgColor: annotation.style.color.cgColor)
        editor.insertionPointColor = editor.textColor ?? .controlAccentColor
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        editor.isHorizontallyResizable = true
        editor.string = text
        editor.setFrameOrigin(CGPoint(x: origin.x - shownRect.minX, y: origin.y - shownRect.minY))
        addSubview(editor)
        textEditor = editor
        resizeTextEditor()
        window?.makeFirstResponder(editor)
        needsDisplay = true
    }

    private func resizeTextEditor() {
        guard let textEditor, let font = textEditor.font else { return }
        let size = Annotation.size(of: textEditor.string, font: font)
        // Room for the insertion point and for text an input method is composing.
        textEditor.setFrameSize(CGSize(width: size.width + 24, height: size.height))
    }

    public func textDidChange(_: Notification) {
        resizeTextEditor()
    }

    public func textView(_: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        endTextEditing()
        window?.makeFirstResponder(self)
        return true
    }

    public func textDidEndEditing(_: Notification) {
        endTextEditing()
    }

    /// Keeps the text that is being edited. Call it before rendering.
    public func endTextEditing() {
        guard let editor = textEditor, var annotation = editedText,
              case let .text(_, origin) = annotation.shape else { return }
        // Cleared first, because removing the editor ends editing again.
        textEditor = nil
        editedText = nil
        let text = editor.string.trimmingCharacters(in: .newlines)
        editor.removeFromSuperview()

        document.change { state in
            state.annotations.removeAll { $0.id == annotation.id && text.isEmpty }
            guard !text.isEmpty else { return }
            if let index = state.annotations.firstIndex(where: { $0.id == annotation.id }) {
                // The style may have changed while the text was edited.
                state.annotations[index].shape = .text(text, origin: origin)
            } else {
                annotation.shape = .text(text, origin: origin)
                state.annotations.append(annotation)
            }
        }
        document.selectedID = text.isEmpty ? nil : annotation.id
        needsDisplay = true
    }
}

private extension AnnotationTool {
    /// The shape at the start of a drag. Text and cropping work differently.
    func shape(at point: CGPoint, number: Int) -> Annotation.Shape? {
        let empty = CGRect(origin: point, size: .zero)
        return switch self {
        case .arrow: .arrow(from: point, to: point)
        case .line: .line(from: point, to: point)
        case .rectangle: .rectangle(empty)
        case .ellipse: .ellipse(empty)
        case .pen: .pen([point])
        case .highlighter: .highlighter([point])
        case .counter: .counter(number, center: point)
        case .pixelate: .pixelate(empty)
        case .blur: .blur(empty)
        case .text, .crop: nil
        }
    }
}

nonisolated extension Annotation {
    /// Continues the drag that creates the annotation.
    mutating func extend(from start: CGPoint, to point: CGPoint, constrained: Bool, in bounds: CGRect) {
        func rect() -> CGRect {
            RectGeometry.rect(from: start, to: point, square: constrained, in: bounds)
        }
        let end = constrained ? Self.snapped(point, around: start) : point
        switch shape {
        case .arrow: shape = .arrow(from: start, to: end)
        case .line: shape = .line(from: start, to: end)
        case .rectangle: shape = .rectangle(rect())
        case .ellipse: shape = .ellipse(rect())
        case .pixelate: shape = .pixelate(rect())
        case .blur: shape = .blur(rect())
        case let .pen(points): shape = .pen(constrained ? [start, end] : points + [point])
        case let .highlighter(points): shape = .highlighter(constrained ? [start, end] : points + [point])
        case let .counter(number, _): shape = .counter(number, center: point)
        case .text: break
        }
    }

    /// A click without a drag, which leaves nothing useful.
    var isTooSmall: Bool {
        switch shape {
        case let .arrow(from, to), let .line(from, to): hypot(to.x - from.x, to.y - from.y) < 4
        case let .rectangle(rect), let .ellipse(rect), let .pixelate(rect),
             let .blur(rect): rect.width < 4 && rect.height < 4
        case let .pen(points), let .highlighter(points): points.count < 2
        case .text, .counter: false
        }
    }
}
