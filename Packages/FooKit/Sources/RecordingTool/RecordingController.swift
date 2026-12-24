import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import FooUI
import Observation
import OSLog
import SwiftUI

/// Runs one recording at a time.
@Observable
final class RecordingController {
    struct Options {
        var target: RecordStartCommand.Target
        var output: URL?
        var countdown = 0
        var configuration: RecordingConfiguration
        var showsKeystrokes = false
        var showsAllKeys = false
    }

    private(set) var state = RecordingState.idle
    private(set) var duration: Double = 0

    @ObservationIgnored private var session: RecordingSession?
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var output: URL?
    @ObservationIgnored private var keystrokes: KeystrokeDisplay?
    @ObservationIgnored private var outline: FloatingPanel?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var waiters: [CheckedContinuation<CaptureItem, any Error>] = []
    /// Called with every finished recording.
    @ObservationIgnored var didFinish: (CaptureItem) -> Void = { _ in }
    @ObservationIgnored private let logger = Logger(category: "recording")

    var status: RecordingStatus {
        RecordingStatus(state: state, duration: duration)
    }

    // MARK: Control

    func start(_ options: Options) async throws {
        guard state == .idle else { throw FooError.failed(tr("A recording is already in progress.")) }
        state = .preparing
        duration = 0
        do {
            try await begin(options)
            state = .recording
            startClock()
        } catch {
            await cleanUp()
            state = .idle
            throw error
        }
    }

    private func begin(_ options: Options) async throws {
        var configuration = options.configuration
        try await PermissionCenter.shared.require(.screenRecording)
        if configuration.capturesMicrophone { try await PermissionCenter.shared.require(.microphone) }

        let target = try await resolve(options.target)
        configuration.target = target.target
        let showsKeystrokes = options.showsKeystrokes && target.isDisplay
        if showsKeystrokes { try await PermissionCenter.shared.require(.inputMonitoring) }

        try await Countdown.run(seconds: options.countdown)

        let area = DisplayGeometry.flip(target.rect, mainHeight: NSScreen.screens[0].frame.height)
        if showsKeystrokes {
            let display = KeystrokeDisplay(area: area, showsAllKeys: options.showsAllKeys)
            keystrokes = display
        }
        configuration.includedOwnWindows = ownWindows
        if case .display(_, .some) = configuration.target { outline = makeOutline(around: area) }

        let folder = Self.partsFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        output = options.output

        let session = RecordingSession(configuration: configuration, folder: folder) { [weak self] reason in
            Task { @MainActor in await self?.streamEnded(reason) }
        }
        try await session.start()
        self.session = session
        keystrokes?.start()
    }

    func pause() async throws {
        guard state == .recording, let session else { throw noRecording }
        try await session.pause()
        state = .paused
        duration = await session.duration
    }

    func resume() async throws {
        guard state == .paused, let session else { throw noRecording }
        try await session.resume()
        state = .recording
    }

    /// Ends the recording and returns the finished file.
    @discardableResult
    func stop() async throws -> CaptureItem {
        guard state == .recording || state == .paused, let session else { throw noRecording }
        state = .finishing
        do {
            let parts = try await session.stop()
            let item = try await save(parts)
            await cleanUp()
            finish(with: .success(item))
            didFinish(item)
            return item
        } catch {
            // The parts stay on disk and are recovered at the next launch.
            folder = nil
            await cleanUp()
            finish(with: .failure(error))
            throw error
        }
    }

    func discard() async throws {
        guard state == .recording || state == .paused, let session else { throw noRecording }
        state = .finishing
        _ = try? await session.stop()
        await cleanUp()
        finish(with: .failure(FooError.cancelled))
    }

    /// Waits for the end of the running recording, whoever ends it.
    func waitUntilFinished() async throws -> CaptureItem {
        guard state != .idle else { throw noRecording }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    private var noRecording: FooError {
        .failed(tr("There is no recording in progress."))
    }

    private func finish(with result: Result<CaptureItem, any Error>) {
        state = .idle
        duration = 0
        let waiters = waiters
        self.waiters = []
        waiters.forEach { $0.resume(with: result) }
    }

    /// The system ended the stream. What was recorded so far is kept.
    private func streamEnded(_ reason: RecordingSession.StopReason) async {
        guard state == .recording || state == .paused else { return }
        do {
            try await stop()
            switch reason {
            case .userStoppedSharing: break
            case .insufficientStorage:
                Toast.showError(tr("The disk is full. The recording was saved up to this point."))
            case let .failed(message):
                Toast.showError(tr("The recording ended early: \(message)"))
            }
        } catch {
            logger.error("Cannot finish after the stream ended: \(error.localizedDescription, privacy: .public)")
            Toast.showError(error.localizedDescription)
        }
    }

    // MARK: Steps

    private struct ResolvedTarget {
        let target: RecordingConfiguration.Target
        /// In the global display space.
        let rect: CGRect
        var isDisplay: Bool {
            if case .display = target { true } else { false }
        }
    }

    private func resolve(_ target: RecordStartCommand.Target) async throws -> ResolvedTarget {
        let mainHeight = NSScreen.screens[0].frame.height
        func frame(of screen: NSScreen) -> CGRect {
            DisplayGeometry.flip(screen.frame, mainHeight: mainHeight)
        }

        switch target {
        case let .screen(id):
            let screen = id == nil ? NSScreen.withPointer : NSScreen.screens.first { $0.displayID == id }
            guard let screen else { throw FooError.invalid(tr("There is no such display.")) }
            return ResolvedTarget(target: .display(screen.displayID, area: nil), rect: frame(of: screen))
        case let .area(rect):
            let displays = NSScreen.screens.map { (id: $0.displayID, frame: frame(of: $0)) }
            guard let id = DisplayGeometry.bestDisplay(for: rect.cgRect, among: displays),
                  let display = displays.first(where: { $0.id == id }) else {
                throw FooError.invalid(tr("The area is not on any display."))
            }
            let area = rect.cgRect.intersection(display.frame)
            return ResolvedTarget(target: .display(id, area: area), rect: area)
        case .selectArea:
            let accessory = RecordingAccessory()
            let selection = try await SelectionOverlay.select(
                .area, freezes: false, accessory: accessory, onReady: accessory.attach,
            )
            return ResolvedTarget(target: .display(selection.displayID, area: selection.rect), rect: selection.rect)
        case let .window(id):
            guard let window = ScreenContent.visibleWindows(including: NSWindow.windowsInCaptures)
                .first(where: { $0.id == id }) else {
                throw FooError.invalid(tr("There is no such window."))
            }
            return ResolvedTarget(target: .window(id), rect: window.frame)
        case .selectWindow:
            guard let window = try await SelectionOverlay.select(.window, freezes: false).window else {
                throw FooError.cancelled
            }
            return ResolvedTarget(target: .window(window.id), rect: window.frame)
        }
    }

    private func save(_ parts: [URL]) async throws -> CaptureItem {
        let settings = SettingsStore.shared
        let name = FileNaming(template: settings[.fileNameTemplate]).name(kind: tr("Screen Recording"), date: .now)
        let url = output ?? FileNaming.availableURL(
            in: settings.folder(.recordingFolder), name: name, fileExtension: "mp4",
        )
        return try await Self.join(parts, to: url)
    }

    private static func join(_ parts: [URL], to url: URL) async throws -> CaptureItem {
        try await VideoFile.join(parts, to: url)
        let info = try await VideoFile.info(of: url)
        return CaptureLibrary.shared.add(
            kind: .recording, url: url, width: info.width, height: info.height, duration: info.duration,
            isTemporary: false,
        )
    }

    private func makeOutline(around area: CGRect) -> FloatingPanel {
        let panel = FloatingPanel(level: .statusBar)
        panel.ignoresMouseEvents = true
        panel.setContent(
            Rectangle()
                .strokeBorder(.red.opacity(0.85), lineWidth: 2)
                .frame(width: area.width + 6, height: area.height + 6),
        )
        panel.setFrame(area.insetBy(dx: -3, dy: -3), display: true)
        panel.orderFrontRegardless()
        return panel
    }

    /// The windows of Foo that belong in the recording.
    private var ownWindows: Set<CGWindowID> {
        ScreenContent.onScreen(NSWindow.windowsInCaptures).union(keystrokes.map { [$0.windowID] } ?? [])
    }

    private func startClock() {
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if state == .recording, let session {
                    duration = await session.duration
                    try? await session.include(ownWindows)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func cleanUp() async {
        clock?.cancel()
        clock = nil
        keystrokes?.stop()
        keystrokes = nil
        outline?.orderOut(nil)
        outline = nil
        session = nil
        output = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    // MARK: Recovery

    private static var partsFolder: URL {
        AppIdentity.current.supportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
    }

    /// Saves the parts of recordings that were interrupted by a crash.
    static func recoverInterruptedRecordings() async -> [CaptureItem] {
        let files = FileManager.default
        let folders = (try? files.contentsOfDirectory(
            at: partsFolder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles,
        )) ?? []
        var recovered: [CaptureItem] = []
        for folder in folders {
            let parts = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "mp4" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            var readable: [URL] = []
            for part in parts where await (try? VideoFile.info(of: part)) != nil {
                readable.append(part)
            }

            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            guard !readable.isEmpty else {
                // Nothing can be played. Keep it for a week in case the user
                // wants to try another tool.
                if parts.isEmpty || created < .now.addingTimeInterval(-7 * 86400) { try? files.removeItem(at: folder) }
                continue
            }
            let settings = SettingsStore.shared
            let name = FileNaming(template: settings[.fileNameTemplate]).name(
                kind: tr("Recovered Recording"),
                date: created,
            )
            let url = FileNaming.availableURL(in: settings.folder(.recordingFolder), name: name, fileExtension: "mp4")
            if let item = try? await join(readable, to: url) {
                recovered.append(item)
                try? files.removeItem(at: folder)
            }
        }
        return recovered
    }
}

/// The toolbar for choosing the area of a recording.
private final class RecordingAccessory: SelectionAccessory {
    private weak var overlay: SelectionOverlay?

    func attach(to overlay: SelectionOverlay) {
        self.overlay = overlay
    }

    func performDefaultAction() {
        overlay?.finish()
    }

    var toolbar: AnyView {
        AnyView(
            HStack(spacing: 4) {
                ToolbarIcon(tr("Cancel"), symbol: "xmark") { [weak self] in self?.overlay?.cancel() }
                Button { [weak self] in
                    self?.overlay?.finish()
                } label: {
                    Label(tr("Record"), systemImage: "record.circle")
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(.red, in: .capsule)
                        .contentShape(.capsule)
                }
                // The system style turns gray on displays without the key window.
                .buttonStyle(.plain)
            }
            .padding(6)
            .panelGlass(in: .capsule),
        )
    }
}
