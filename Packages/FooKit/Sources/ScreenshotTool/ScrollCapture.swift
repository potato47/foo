import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooUI
import ImageStitching
import Observation
import SwiftUI

/// Joins what appears in an area while its content scrolls.
final class ScrollCapture {
    @Observable
    fileprivate final class Model {
        var height = 0
        var preview: CGImage?
        var isLost = false
        var isFull = false
        var isAutomatic = false
    }

    /// In the global display space.
    private let rect: CGRect
    private let displayID: CGDirectDisplayID
    private let model = Model()
    private var isFinished = false
    private var isCancelled = false

    static func run(_ rect: CGRect, on displayID: CGDirectDisplayID) async throws -> CapturedImage {
        try await ScrollCapture(rect, on: displayID).run()
    }

    private init(_ rect: CGRect, on displayID: CGDirectDisplayID) {
        self.rect = rect
        self.displayID = displayID
    }

    private func run() async throws -> CapturedImage {
        let capturer = try await AreaCapturer(rect: rect, display: displayID, including: NSWindow.windowsInCaptures)
        let worker = StitchWorker()
        let outline = makeOutline()
        let controls = makeControls()
        defer {
            outline.orderOut(nil)
            controls.orderOut(nil)
        }

        var scale: CGFloat = 1
        var idleFrames = 0
        var lastPreview = ContinuousClock.now - .seconds(10)
        while !isFinished {
            try Task.checkCancellation()
            if isCancelled { throw FooError.cancelled }

            let frame = try await capturer.capture()
            scale = frame.scale
            let outcome = await worker.add(frame)
            idleFrames = outcome == .unchanged ? idleFrames + 1 : 0
            model.isLost = outcome == .lost
            model.height = await worker.height
            if outcome == .full {
                model.isFull = true
                break
            }
            if outcome == .extended, lastPreview.duration(to: .now) > .milliseconds(400) {
                model.preview = await worker.preview()
                lastPreview = .now
            }

            if model.isAutomatic {
                // Unchanged frames after scrolling mean the end was reached.
                if idleFrames >= 4 { break }
                scroll(back: outcome == .lost)
                try await Task.sleep(for: .milliseconds(160))
            } else {
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        if isCancelled { throw FooError.cancelled }
        if model.isFull { Toast.show(tr("The maximum length was reached"), symbol: "ruler") }
        guard let image = await worker.image()
        else { throw FooError.failed(tr("The screenshots could not be joined.")) }
        return CapturedImage(image: image, scale: scale)
    }

    /// Scrolls less than half of the area, so that frames overlap well.
    private func scroll(back: Bool) {
        let distance = Int32(max(20, min(rect.height * 0.35, 400)))
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: back ? distance : -distance, wheel2: 0,
            wheel3: 0,
        ) else { return }
        event.location = CGPoint(x: rect.midX, y: rect.midY)
        event.post(tap: .cghidEventTap)
    }

    private func makeOutline() -> FloatingPanel {
        let panel = FloatingPanel(level: .statusBar)
        panel.ignoresMouseEvents = true
        panel.setContent(
            Rectangle()
                .strokeBorder(.tint, lineWidth: 2)
                .frame(width: rect.width + 8, height: rect.height + 8),
        )
        let frame = appKitFrame.insetBy(dx: -4, dy: -4)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return panel
    }

    private func makeControls() -> FloatingPanel {
        let panel = FloatingPanel(level: .statusBar, acceptsKeyboard: true)
        panel.setContent(ScrollCaptureControls(
            model: model,
            toggleAutomatic: { [self] in toggleAutomatic() },
            finish: { [self] in isFinished = true },
            cancel: { [self] in isCancelled = true },
        ))
        let screen = NSScreen.screens.first { $0.displayID == displayID } ?? NSScreen.screens[0]
        let area = appKitFrame
        let size = panel.frame.size
        let visible = screen.visibleFrame
        // Beside the area, or inside it when it is as wide as the screen. Foo
        // is not part of the capture, so covering the area does no harm.
        var x = area.maxX + 12
        if x + size.width > visible.maxX { x = area.minX - size.width - 12 }
        if x < visible.minX { x = min(area.maxX, visible.maxX) - size.width - 12 }
        let y = min(max(area.midY - size.height / 2, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(CGPoint(x: x, y: y))
        panel.fadeIn()
        return panel
    }

    private var appKitFrame: CGRect {
        DisplayGeometry.flip(rect, mainHeight: NSScreen.screens[0].frame.height)
    }

    private func toggleAutomatic() {
        if model.isAutomatic {
            model.isAutomatic = false
            return
        }
        Task {
            if await PermissionCenter.shared.request(.accessibility) {
                model.isAutomatic = true
            } else {
                Toast.showError(FooError.permissionDenied(.accessibility).localizedDescription)
            }
        }
    }
}

/// Keeps the matching off the main thread.
private actor StitchWorker {
    private var stitcher = Stitcher()

    var height: Int {
        stitcher.height
    }

    func add(_ frame: CapturedImage) -> Stitcher.Outcome {
        stitcher.add(frame.image)
    }

    func image() -> CGImage? {
        stitcher.makeImage()
    }

    func preview() -> CGImage? {
        stitcher.makePreview(width: 240)
    }
}

private struct ScrollCaptureControls: View {
    @Bindable var model: ScrollCapture.Model
    let toggleAutomatic: () -> Void
    let finish: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Group {
                if let preview = model.preview {
                    Image(decorative: preview, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .symbolEffect(.wiggle.down, options: .repeat(.continuous))
                }
            }
            .frame(width: 120, height: 150)
            .clipShape(.rect(cornerRadius: 8))

            Text(status)
                .font(.caption)
                .foregroundStyle(model.isLost ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.center)
                .frame(width: 130, height: 32)

            Button(action: toggleAutomatic) {
                Label(
                    model.isAutomatic ? tr("Pause") : tr("Auto Scroll"),
                    systemImage: model.isAutomatic ? "pause.fill" : "arrow.down.to.line",
                )
                .frame(maxWidth: .infinity)
            }
            .glassButton()
            HStack {
                Button(tr("Cancel"), role: .cancel, action: cancel)
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button(tr("Done"), action: finish)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 170)
        .panelGlass(in: .rect(cornerRadius: 22))
        .padding(12)
    }

    private var status: String {
        if model.isLost { return tr("Too fast. Scroll back a little.") }
        if model.preview == nil { return tr("Scroll the content slowly") }
        return tr("\(model.height) pixels")
    }
}
