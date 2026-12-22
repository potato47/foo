import Annotation
import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooUI
import SwiftUI

/// The toolbar and canvas on a selection.
final class ScreenshotAccessory: SelectionAccessory {
    enum Outcome {
        case copy, save, pin, recognizeText, scroll
    }

    private(set) var outcome = Outcome.copy
    private var document: AnnotationDocument?
    private var annotationCanvas: AnnotationCanvas?
    private weak var overlay: SelectionOverlay?

    /// The marks belong to this selection, so it must exist before they do.
    func attach(to overlay: SelectionOverlay) {
        self.overlay = overlay
    }

    private func makeDocument(_ image: CapturedImage) -> AnnotationDocument {
        let document = AnnotationDocument(image: image)
        self.document = document
        annotationCanvas = AnnotationCanvas(document: document, drawsImage: false)
        return document
    }

    /// The selected image with its marks.
    func render(_ selection: Selection) -> CapturedImage? {
        annotationCanvas?.endTextEditing()
        guard let document, document.hasChanges else { return selection.image }
        return document.render()
    }

    var hasAnnotations: Bool {
        document?.hasChanges ?? false
    }

    // MARK: SelectionAccessory

    func selectionWillAppear(_ selection: Selection) {
        if document == nil, let image = selection.image { _ = makeDocument(image) }
    }

    var canvas: NSView? {
        annotationCanvas
    }

    var locksSelection: Bool {
        document.map { $0.tool != nil || $0.hasChanges } ?? false
    }

    var toolbar: AnyView {
        guard let document else { return AnyView(EmptyView()) }
        return AnyView(ScreenshotToolbar(
            document: document,
            perform: finish,
            cancel: { [weak self] in self?.overlay?.cancel() },
        ))
    }

    func selectionDidChange(_ selection: Selection) {
        guard let document, !document.hasChanges, let image = selection.image else { return }
        document.image = image
    }

    func performDefaultAction() {
        finish(.copy)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let annotationCanvas else { return false }
        if HotKey.Modifiers(event.modifierFlags) == .command {
            switch event.keyCode {
            case 1: finish(.save); return true // S
            case 8: finish(.copy); return true // C
            default: break
            }
        }
        return annotationCanvas.handleKeyDown(event)
    }

    private func finish(_ outcome: Outcome) {
        annotationCanvas?.endTextEditing()
        self.outcome = outcome
        overlay?.finish()
    }
}

private struct ScreenshotToolbar: View {
    @Bindable var document: AnnotationDocument
    let perform: (ScreenshotAccessory.Outcome) -> Void
    let cancel: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                HStack(spacing: 2) {
                    AnnotationToolButtons(document: document, tools: AnnotationTool.inline)
                    if document.canUndo || document.canRedo {
                        separator
                        ToolbarIcon(tr("Undo"), symbol: "arrow.uturn.backward", action: document.undo)
                            .disabled(!document.canUndo)
                        ToolbarIcon(tr("Redo"), symbol: "arrow.uturn.forward", action: document.redo)
                            .disabled(!document.canRedo)
                    }
                    separator
                    ToolbarIcon(tr("Pin to Screen"), symbol: "pin") { perform(.pin) }
                    ToolbarIcon(tr("Recognize Text"), symbol: "text.viewfinder") { perform(.recognizeText) }
                    ToolbarIcon(tr("Scrolling Screenshot"), symbol: "arrow.up.and.down.text.horizontal") {
                        perform(.scroll)
                    }
                    .disabled(document.hasChanges)
                    separator
                    ToolbarIcon(tr("Cancel"), symbol: "xmark", action: cancel)
                    ToolbarIcon("\(tr("Save"))  ⌘S", symbol: "square.and.arrow.down") { perform(.save) }
                    ToolbarIcon("\(tr("Copy"))  ↩", symbol: "checkmark", isOn: true) { perform(.copy) }
                }
                .padding(6)
                .panelGlass(in: .rect(cornerRadius: 16))

                if AnnotationStyleControls.isUseful(for: document) {
                    AnnotationStyleControls(document: document)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .panelGlass(in: .capsule)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var separator: some View {
        Divider().frame(height: 20).padding(.horizontal, 5)
    }
}
