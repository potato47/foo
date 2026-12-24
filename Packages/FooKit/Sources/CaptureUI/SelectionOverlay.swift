import AppKit
import CaptureEngine
import FooCore
import FooUI
import SwiftUI

/// What the user selected.
public struct Selection {
    public let displayID: CGDirectDisplayID
    /// The frame of the display. Points, with the origin at the top left of the
    /// main display, like `rect`.
    public let displayFrame: CGRect
    public var rect: CGRect
    /// The window, if the user clicked one and did not change the rectangle.
    public var window: ScreenContent.Window?
    /// The display as it was when the selection began, if it was frozen.
    public let screenshot: CapturedImage?

    /// The selected part of the frozen display.
    public var image: CapturedImage? {
        guard let screenshot else { return nil }
        return screenshot.cropped(
            to: DisplayGeometry.pixelRect(of: rect, in: displayFrame, scale: screenshot.scale),
        )
    }
}

/// Controls and content that appear once there is a selection.
public protocol SelectionAccessory: AnyObject {
    /// Shown near the selection.
    var toolbar: AnyView { get }
    /// Lies on the selection and receives its mouse events.
    var canvas: NSView? { get }
    /// The selection can no longer change, for example because it has annotations.
    var locksSelection: Bool { get }
    /// Called before `toolbar` and `canvas` are read for the first time.
    func selectionWillAppear(_ selection: Selection)
    func selectionDidChange(_ selection: Selection)
    /// Return, or a double click in the selection.
    func performDefaultAction()
    /// Returns true if the event was used.
    func handleKeyDown(_ event: NSEvent) -> Bool
}

public extension SelectionAccessory {
    var canvas: NSView? {
        nil
    }

    var locksSelection: Bool {
        false
    }

    func selectionWillAppear(_: Selection) {}
    func selectionDidChange(_: Selection) {}
    func handleKeyDown(_: NSEvent) -> Bool {
        false
    }
}

/// Lets the user select an area or a window on any display.
public final class SelectionOverlay {
    public enum Mode {
        /// Drag an area or click a window.
        case area
        /// Click a window.
        case window
    }

    let mode: Mode
    let accessory: (any SelectionAccessory)?
    let windows: [ScreenContent.Window]

    private var panels: [SelectionPanel] = []
    private var continuation: CheckedContinuation<Selection, any Error>?
    private var previousApp: NSRunningApplication?

    private static var active: SelectionOverlay?

    /// Whether the user is selecting something right now.
    public static var isActive: Bool {
        active != nil
    }

    /// Without an accessory the selection ends when the mouse is released.
    /// Freezing shows the screen as it was, including open menus.
    public static func select(
        _ mode: Mode,
        freezes: Bool = true,
        showsCursor: Bool = false,
        accessory: (any SelectionAccessory)? = nil,
        onReady: (SelectionOverlay) -> Void = { _ in },
    ) async throws -> Selection {
        guard active == nil else { throw FooError.cancelled }
        // List the windows before anything of ours is on screen.
        let windows = ScreenContent.visibleWindows(including: NSWindow.windowsInCaptures)
        let overlay = SelectionOverlay(mode: mode, accessory: accessory, windows: windows)
        active = overlay
        defer { active = nil }

        var screenshots: [CGDirectDisplayID: CapturedImage] = [:]
        if freezes {
            screenshots = try await captureAllDisplays(showsCursor: showsCursor)
        }
        try Task.checkCancellation()
        onReady(overlay)
        return try await withTaskCancellationHandler {
            try await overlay.run(screenshots)
        } onCancel: {
            Task { @MainActor in overlay.cancel() }
        }
    }

    init(mode: Mode, accessory: (any SelectionAccessory)?, windows: [ScreenContent.Window]) {
        self.mode = mode
        self.accessory = accessory
        self.windows = windows
    }

    private static func captureAllDisplays(showsCursor: Bool) async throws -> [CGDirectDisplayID: CapturedImage] {
        let displays = NSScreen.screens.map(\.displayID)
        let ownWindows = FloatingPanel.windowsInScreenshots
        return try await Task.detached {
            try await withThrowingTaskGroup(of: (CGDirectDisplayID, CapturedImage).self) { group in
                for id in displays {
                    group.addTask {
                        try await (id, Screenshot.display(id, showsCursor: showsCursor, including: ownWindows))
                    }
                }
                var images: [CGDirectDisplayID: CapturedImage] = [:]
                for try await (id, image) in group {
                    images[id] = image
                }
                return images
            }
        }.value
    }

    private func run(_ screenshots: [CGDirectDisplayID: CapturedImage]) async throws -> Selection {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            for screen in NSScreen.screens {
                let panel = SelectionPanel(screen: screen, screenshot: screenshots[screen.displayID], overlay: self)
                panels.append(panel)
                panel.orderFrontRegardless()
            }
            let pointer = NSEvent.mouseLocation
            let panel = panels.first { NSMouseInRect(pointer, $0.frame, false) } ?? panels.first
            panel?.makeKeyAndOrderFront(nil)
            panel?.selectionView.updateHover()
            NSCursor.crosshair.set()
        }
    }

    // MARK: Called by the views and accessories

    /// Ends with the current selection.
    public func finish() {
        guard let selection = panels.lazy.compactMap(\.selectionView.selection).first else { return cancel() }
        close(with: .success(selection))
    }

    public func cancel() {
        close(with: .failure(FooError.cancelled))
    }

    /// Only one display can have a selection.
    func selectionBegan(in view: SelectionView) {
        for panel in panels where panel.selectionView !== view {
            panel.selectionView.clear()
        }
    }

    private func close(with result: Result<Selection, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        NSCursor.arrow.set()
        continuation.resume(with: result)
    }
}

final class SelectionPanel: FloatingPanel {
    let selectionView: SelectionView

    init(screen: NSScreen, screenshot: CapturedImage?, overlay: SelectionOverlay) {
        let mainHeight = NSScreen.screens[0].frame.height
        selectionView = SelectionView(
            displayID: screen.displayID,
            displayFrame: DisplayGeometry.flip(screen.frame, mainHeight: mainHeight),
            screenshot: screenshot,
            overlay: overlay,
        )
        super.init(level: .screenSaver, acceptsKeyboard: true)
        acceptsMouseMovedEvents = true
        contentView = selectionView
        setFrame(screen.frame, display: true)
        makeFirstResponder(selectionView)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        // The panel covers the menu bar.
        frameRect
    }
}
