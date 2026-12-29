import AppKit
import CaptureEngine
import FooCore
import FooUI
import SwiftUI

/// A window for annotating an image.
public enum AnnotationEditor {
    public struct Actions {
        public var copy: (CapturedImage) -> Void
        /// May ask in a sheet on the window. The editor stays open if this
        /// returns false, so that the marks are not lost.
        public var save: (CapturedImage, NSWindow?) async -> Bool
        public var pin: (CapturedImage) -> Void

        public init(
            copy: @escaping (CapturedImage) -> Void,
            save: @escaping (CapturedImage, NSWindow?) async -> Bool,
            pin: @escaping (CapturedImage) -> Void,
        ) {
            self.copy = copy
            self.save = save
            self.pin = pin
        }
    }

    public static func open(
        _ image: CapturedImage,
        title: String,
        actions: Actions,
        onClose: @escaping () -> Void = {},
    ) {
        let document = AnnotationDocument(image: image, tool: .arrow)
        let canvas = AnnotationCanvas(document: document, drawsImage: true)
        weak var openWindow: NSWindow?
        let view = AnnotationEditorView(document: document, canvas: canvas, actions: actions) { openWindow?.close() }

        let screen = NSScreen.withPointer?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let size = CGSize(
            width: min(max(image.size.width + 80, 820), screen.width * 0.85),
            height: min(max(image.size.height + 130, 480), screen.height * 0.85),
        )
        let window = NSWindow.hosting(view, title: title, size: size)
        window.toolbarStyle = .unified
        window.minSize = CGSize(width: 720, height: 360)
        openWindow = window
        WindowCoordinator.shared.track(window, onClose: onClose)
        window.makeFirstResponder(canvas)
    }
}

private struct AnnotationEditorView: View {
    @Bindable var document: AnnotationDocument
    let canvas: AnnotationCanvas
    let actions: AnnotationEditor.Actions
    let close: () -> Void
    @State private var isSaving = false

    var body: some View {
        CanvasScrollView(canvas: canvas, contentSize: document.image.size)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if AnnotationStyleControls.isUseful(for: document) {
                        AnnotationStyleControls(document: document)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .panelGlass(in: .capsule)
                            .transition(.blurReplace)
                    }
                    HStack(spacing: 2) {
                        AnnotationToolButtons(document: document, tools: AnnotationTool.allCases)
                    }
                    .padding(6)
                    .panelGlass(in: .rect(cornerRadius: 16))
                }
                .padding(.bottom, 16)
                .animation(.snappy(duration: 0.2), value: AnnotationStyleControls.isUseful(for: document))
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button(tr("Undo"), systemImage: "arrow.uturn.backward", action: document.undo)
                        .disabled(!document.canUndo)
                        .help(tr("Undo"))
                    Button(tr("Redo"), systemImage: "arrow.uturn.forward", action: document.redo)
                        .disabled(!document.canRedo)
                        .help(tr("Redo"))
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(tr("Pin"), systemImage: "pin") { finish(actions.pin) }
                        .help(tr("Pin to Screen"))
                    Button(tr("Save…"), systemImage: "square.and.arrow.down", action: save)
                        .keyboardShortcut("s")
                        .disabled(isSaving)
                        .help(tr("Save…"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Copy"), systemImage: "doc.on.doc") { finish(actions.copy) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(tr("Copy and Close"))
                }
            }
    }

    private func finish(_ action: (CapturedImage) -> Void) {
        canvas.endTextEditing()
        action(document.render())
        close()
    }

    private func save() {
        canvas.endTextEditing()
        isSaving = true
        Task {
            if await actions.save(document.render(), canvas.window) { close() }
            isSaving = false
        }
    }
}

/// Zooms and centers the canvas.
private struct CanvasScrollView: NSViewRepresentable {
    let canvas: AnnotationCanvas
    let contentSize: CGSize

    func makeNSView(context _: Context) -> NSScrollView {
        let scrollView = FittingScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.contentView.drawsBackground = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 8
        scrollView.contentInsets = NSEdgeInsets(top: 20, left: 20, bottom: 110, right: 20)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = canvas
        scrollView.fittingSizeOnce = contentSize
        return scrollView
    }

    func updateNSView(_: NSScrollView, context _: Context) {}
}

/// Starts with the whole image visible, but never enlarged.
private final class FittingScrollView: NSScrollView {
    var fittingSizeOnce: CGSize?

    override func layout() {
        super.layout()
        guard let size = fittingSizeOnce, frame.width > 100, frame.height > 160 else { return }
        fittingSizeOnce = nil
        let available = CGSize(
            width: frame.width - contentInsets.left - contentInsets.right,
            height: frame.height - contentInsets.top - contentInsets.bottom,
        )
        magnification = min(1, available.width / size.width, available.height / size.height)
    }
}

private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return bounds }
        let scale = magnificationScale
        let insets = NSEdgeInsets(
            top: contentInsets.top / scale, left: contentInsets.left / scale,
            bottom: contentInsets.bottom / scale, right: contentInsets.right / scale,
        )
        let visibleWidth = bounds.width - insets.left - insets.right
        let visibleHeight = bounds.height - insets.top - insets.bottom
        if documentView.frame.width < visibleWidth {
            bounds.origin.x = (documentView.frame.width - visibleWidth) / 2 - insets.left
        }
        if documentView.frame.height < visibleHeight {
            bounds.origin.y = (documentView.frame.height - visibleHeight) / 2 - insets.top
        }
        return bounds
    }

    private var magnificationScale: CGFloat {
        (superview as? NSScrollView)?.magnification ?? 1
    }
}
