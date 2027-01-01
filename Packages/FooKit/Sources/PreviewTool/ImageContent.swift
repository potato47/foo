import AppKit
import ImageIO
import SwiftUI

/// Decodes images away from the main thread, turned as the camera was held.
nonisolated enum PreviewImage {
    enum Decoded: @unchecked Sendable {
        /// Drawn with its pixels.
        case bitmap(CGImage)
        /// Drawn by AppKit, for animations and vector images.
        case other
    }

    @concurrent static func decode(_ url: URL) async -> Decoded {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              !isAnimated(source), let size = pixelSize(of: source),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
              ] as CFDictionary) else { return .other }
        return .bitmap(image)
    }

    /// Several images in a HEIC or TIFF file are not an animation.
    private static func isAnimated(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetCount(source) > 1,
              let type = CGImageSourceGetType(source) as String? else { return false }
        return ["com.compuserve.gif", "public.png", "org.webmproject.webp", "public.heics", "public.avis"]
            .contains(type)
    }

    /// As it is seen, after turning it.
    static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation > 4 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Whether the tools for screenshots can read it.
    static func isBitmap(_ url: URL) -> Bool {
        CGImageSourceCreateWithURL(url as CFURL, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
    }
}

struct ImageContent: View {
    let session: PreviewSession
    let url: URL
    @State private var image: (image: NSImage, pixels: CGSize?)?
    @State private var hasFailed = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let image {
                ZoomView(image: image.image, session: session)
            } else if hasFailed {
                FileInfo(entry: session.current, problem: tr("This image cannot be read."))
            } else {
                Color.clear
            }
        }
        .task {
            let decoded = await PreviewImage.decode(url)
            guard !Task.isCancelled else { return }
            switch decoded {
            case let .bitmap(bitmap):
                let pixels = CGSize(width: bitmap.width, height: bitmap.height)
                // One pixel of the image is one of the display.
                let size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
                image = (NSImage(cgImage: bitmap, size: size), pixels)
            case .other:
                guard let other = NSImage(contentsOf: url), other.isValid, other.size.width > 0 else {
                    hasFailed = true
                    return
                }
                let bitmap = other.representations.first as? NSBitmapImageRep
                let pixels = bitmap.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
                if let pixels { other.size = CGSize(width: pixels.width / scale, height: pixels.height / scale) }
                image = (other, pixels)
            }
            if let pixels = image?.pixels {
                session.details = ["\(Int(pixels.width)) × \(Int(pixels.height))"]
            }
        }
    }
}

private struct ZoomView: NSViewRepresentable {
    let image: NSImage
    let session: PreviewSession

    func makeNSView(context _: Context) -> ZoomScrollView {
        let view = ZoomScrollView(image)
        view.didZoom = { [session] zoom in
            // This may run while SwiftUI lays out the window.
            Task { @MainActor in if session.viewer === view { session.zoom = zoom } }
        }
        session.viewer = view
        return view
    }

    func updateNSView(_: ZoomScrollView, context _: Context) {}
}

/// Shows an image that can be magnified and moved.
final class ZoomScrollView: NSScrollView, PreviewViewer {
    var didZoom: (Double) -> Void = { _ in }
    private var isFitting = true

    init(_ image: NSImage) {
        super.init(frame: .zero)
        let content = PannedImageView(frame: CGRect(origin: .zero, size: image.size))
        content.image = image
        content.imageScaling = .scaleAxesIndependently
        content.animates = true
        contentView = CenteringClipView()
        documentView = content
        drawsBackground = false
        contentView.drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.01
        maxMagnification = 32
        NotificationCenter.default.addObserver(
            self, selector: #selector(userDidZoom), name: NSScrollView.didEndLiveMagnifyNotification, object: self,
        )
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError()
    }

    @objc private func userDidZoom() {
        isFitting = false
        didZoom(magnification)
    }

    override func layout() {
        super.layout()
        if isFitting { fit() }
    }

    /// Small images keep their size.
    private var fittingScale: CGFloat {
        guard let size = documentView?.frame.size, bounds.width > 0, bounds.height > 0 else { return 1 }
        return min(1, bounds.width / size.width, bounds.height / size.height)
    }

    private func fit() {
        isFitting = true
        let scale = fittingScale
        if magnification != scale { magnification = scale }
        didZoom(scale)
    }

    private func zoom(to scale: CGFloat, around point: CGPoint? = nil) {
        isFitting = false
        let visible = documentVisibleRect
        setMagnification(
            min(max(scale, minMagnification), maxMagnification),
            centeredAt: point ?? CGPoint(x: visible.midX, y: visible.midY),
        )
        didZoom(magnification)
    }

    func toggle(at point: CGPoint) {
        if isFitting, magnification != 1 { zoom(to: 1, around: point) } else { fit() }
    }

    func perform(_ action: PreviewAction) -> Bool {
        switch action {
        case .zoomIn: zoom(to: magnification * 1.25)
        case .zoomOut: zoom(to: magnification / 1.25)
        case .actualSize: zoom(to: 1)
        case .fit: fit()
        default: return false
        }
        return true
    }
}

private final class PannedImageView: NSImageView {
    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        (enclosingScrollView as? ZoomScrollView)?.toggle(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView, scale = scroll.magnification
        var bounds = clip.bounds
        bounds.origin.x -= event.deltaX / scale
        bounds.origin.y += (clip.isFlipped ? -1 : 1) * event.deltaY / scale
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }
}

/// Keeps a document that is smaller than the window in its middle.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposed)
        guard let size = documentView?.frame.size else { return bounds }
        if bounds.width > size.width { bounds.origin.x = (size.width - bounds.width) / 2 }
        if bounds.height > size.height { bounds.origin.y = (size.height - bounds.height) / 2 }
        return bounds
    }
}
