import AppKit
import AVFoundation
import CaptureEngine
import FooCore
import FooUI
import ImageIO
import SwiftUI

/// A window that shows files, and its keys.
final class PreviewWindow {
    let session: PreviewSession
    private let window: NSWindow
    private var monitor: Any?
    private var observer: Any?

    init(_ session: PreviewSession, size: CGSize, tools: PreviewTools, didClose: @escaping (PreviewWindow) -> Void) {
        self.session = session
        window = NSWindow.hosting(PreviewView(session: session, tools: tools), size: size)
        showTitle()
        window.minSize = CGSize(width: 420, height: 240)
        window.collectionBehavior.insert(.fullScreenPrimary)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === window, handle(event) else { return event }
            return nil
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main,
        ) { _ in
            Task { @MainActor in await session.refresh() }
        }
        WindowCoordinator.shared.track(window) { [self] in
            session.close()
            monitor.map(NSEvent.removeMonitor)
            observer.map(NotificationCenter.default.removeObserver)
            monitor = nil
            observer = nil
            didClose(self)
        }
    }

    /// SwiftUI sometimes leaves out the first title of a window that it does not own.
    private func showTitle() {
        withObservationTracking {
            window.title = session.current.name
            window.representedURL = session.current.url
        } onChange: { [weak self] in
            Task { @MainActor in self?.showTitle() }
        }
    }

    func bringToFront() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard window.attachedSheet == nil else { return false }
        // The field of the find bar needs every key.
        if let text = window.firstResponder as? NSText, text.isFieldEditor { return false }
        guard let action = PreviewAction(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
            modifiers: event.modifierFlags.intersection([.command, .option, .control, .shift]),
            isMedia: session.kind?.isMedia == true,
        ) else { return false }
        if session.perform(action) { return true }
        guard action == .close || action == .dismiss else { return false }
        if action == .dismiss, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        } else {
            window.performClose(nil)
        }
        return true
    }

    // MARK: Size

    /// As large as the content, within the display.
    static func size(for urls: [URL]) async -> CGSize {
        guard urls.count == 1 else { return CGSize(width: 1000, height: 680) }
        let screen = NSScreen.withPointer ?? NSScreen.main
        let content: CGSize? = switch await kind(of: urls[0]) {
        case .folder: CGSize(width: 1000, height: 680)
        case .image: imageSize(urls[0], scale: screen?.backingScaleFactor ?? 2)
        case .video: await (try? VideoFile.info(of: urls[0])).map { CGSize(width: $0.width, height: $0.height) }
        case .audio: CGSize(width: 620, height: 280)
        case .other: CGSize(width: 520, height: 400)
        case .markdown, .text, .document: nil
        }
        return fit(content ?? CGSize(width: 860, height: 760), in: screen?.visibleFrame.size)
    }

    /// `chrome` is the title bar and the line below the content.
    static func fit(_ content: CGSize, in screen: CGSize?, chrome: CGFloat = 82) -> CGSize {
        let screen = screen ?? CGSize(width: 1280, height: 800)
        let factor = min(1, screen.width * 0.8 / content.width, (screen.height * 0.85 - chrome) / content.height)
        return CGSize(
            width: max(content.width * factor, 520).rounded(),
            height: max(content.height * factor + chrome, 280).rounded(),
        )
    }

    @concurrent private nonisolated static func kind(of url: URL) async -> FileKind {
        FileKind(of: url)
    }

    private static func imageSize(_ url: URL, scale: CGFloat) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let size = PreviewImage.pixelSize(of: source) else { return NSImage(contentsOf: url)?.size }
        return CGSize(width: size.width / scale, height: size.height / scale)
    }
}
