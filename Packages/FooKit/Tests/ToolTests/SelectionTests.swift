import AppKit
@testable import CaptureEngine
@testable import CaptureUI
import FooCore
import FooUI
@testable import ScreenshotTool
import SwiftUI
import Testing

struct CapturedWindowsTests {
    @Test func `only marked windows that are visible appear`() {
        let window = NSWindow()
        #expect(!window.appearsInCaptures)
        window.appearsInCaptures = true
        #expect(window.appearsInCaptures)
        #expect(NSWindow.windowsInCaptures.isEmpty)

        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.close() }
        #expect(NSWindow.windowsInCaptures == [CGWindowID(window.windowNumber)])
        window.appearsInCaptures = false
        #expect(NSWindow.windowsInCaptures.isEmpty)
    }

    @Test func `regular windows of Foo appear but panels do not`() {
        let size = CGSize(width: 100, height: 100)
        #expect(NSWindow.hosting(Text(verbatim: "Settings"), title: "Settings", size: size).appearsInCaptures)
        #expect(!FloatingPanel().appearsInCaptures)
    }
}

/// Sends mouse and keyboard events to the selection without showing it.
struct SelectionTests {
    private final class Accessory: SelectionAccessory {
        var toolbar: AnyView {
            AnyView(Text(verbatim: "Toolbar"))
        }

        var defaultActions = 0
        func performDefaultAction() {
            defaultActions += 1
        }
    }

    private let accessory = Accessory()
    private let overlay: SelectionOverlay
    private let view: SelectionView
    private let window: NSWindow
    private let screenshot: CapturedImage
    /// A display to the left of the main one.
    private let display = CGRect(x: -800, y: 100, width: 800, height: 600)
    private let target = ScreenContent.Window(
        id: 42, processID: 1, app: "App", title: "Title", frame: CGRect(x: -700, y: 200, width: 300, height: 200),
    )

    init() {
        overlay = SelectionOverlay(mode: .area, accessory: accessory, windows: [target])
        let context = CGContext(
            data: nil, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        )!
        screenshot = CapturedImage(image: context.makeImage()!, scale: 2)
        view = SelectionView(
            displayID: 7, displayFrame: display, screenshot: screenshot,
            overlay: overlay,
        )
        window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
    }

    /// `x` and `y` are relative to the top left of the display.
    private func mouseEvent(
        _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = [],
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: CGPoint(x: x, y: 600 - y), modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1,
        )!
    }

    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) {
        let event = mouseEvent(type, x, y, flags)
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: view.mouseMoved(with: event)
        }
    }

    private func drag(from: CGPoint, to: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, from.x, from.y)
        mouse(.leftMouseDragged, (from.x + to.x) / 2, (from.y + to.y) / 2, flags)
        mouse(.leftMouseDragged, to.x, to.y, flags)
        mouse(.leftMouseUp, to.x, to.y, flags)
    }

    private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        view.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code,
        )!)
    }

    @Test func `dragging selects an area`() throws {
        drag(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 70))
        let selection = try #require(view.selection)
        #expect(selection.rect == CGRect(x: -790, y: 120, width: 100, height: 50))
        #expect(selection.window == nil)
        #expect(selection.displayID == 7)
        // Two pixels for each point.
        #expect(selection.image?.image.width == 200 && selection.image?.image.height == 100)
    }

    @Test func `clicking selects the window below`() {
        mouse(.mouseMoved, 150, 150)
        mouse(.leftMouseDown, 150, 150)
        mouse(.leftMouseUp, 150, 150)
        #expect(view.selection?.window == target)
        #expect(view.selection?.rect == target.frame)
    }

    @Test func `clicking the desktop selects the display`() {
        mouse(.mouseMoved, 700, 500)
        mouse(.leftMouseDown, 700, 500)
        mouse(.leftMouseUp, 700, 500)
        #expect(view.selection?.rect == display)
    }

    @Test func `a selection can be adjusted`() {
        drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        drag(from: CGPoint(x: 150, y: 150), to: CGPoint(x: 160, y: 170))
        #expect(view.selection?.rect == CGRect(x: -690, y: 220, width: 100, height: 100))
        drag(from: CGPoint(x: 210, y: 220), to: CGPoint(x: 260, y: 230))
        #expect(view.selection?.rect == CGRect(x: -690, y: 220, width: 150, height: 110))
        key(124)
        key(125, .shift)
        key(123, .option)
        #expect(view.selection?.rect == CGRect(x: -689, y: 230, width: 149, height: 110))
    }

    @Test func `changing A window selection makes it an area`() {
        mouse(.mouseMoved, 150, 150)
        mouse(.leftMouseDown, 150, 150)
        mouse(.leftMouseUp, 150, 150)
        key(124)
        #expect(view.selection?.window == nil)
    }

    @Test func `a new drag replaces the selection`() {
        drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        drag(from: CGPoint(x: 400, y: 400), to: CGPoint(x: 450, y: 450))
        #expect(view.selection?.rect == CGRect(x: -400, y: 500, width: 50, height: 50))
    }

    @Test func `return runs the default action`() {
        key(36)
        #expect(accessory.defaultActions == 0)
        drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        key(36)
        #expect(accessory.defaultActions == 1)
    }

    /// The toolbar must not jump after it has appeared.
    @Test func `the toolbar appears in its place`() async throws {
        let accessory = ScreenshotAccessory()
        let overlay = SelectionOverlay(mode: .area, accessory: accessory, windows: [])
        let view = SelectionView(displayID: 7, displayFrame: display, screenshot: screenshot, overlay: overlay)
        window.contentView = view
        let selection = CGRect(x: 100, y: 100, width: 300, height: 200)
        view.mouseDown(with: mouseEvent(.leftMouseDown, 100, 100))
        view.mouseDragged(with: mouseEvent(.leftMouseDragged, 200, 200))
        view.mouseDragged(with: mouseEvent(.leftMouseDragged, 400, 300))
        view.mouseUp(with: mouseEvent(.leftMouseUp, 400, 300))
        let toolbar = try #require(view.subviews.last)
        let first = toolbar.frame
        try await Task.sleep(for: .milliseconds(300))
        #expect(first == toolbar.frame)
        #expect(first.height > 30 && first.width > 300)
        #expect(first.minY == selection.maxY + 10)
    }
}
