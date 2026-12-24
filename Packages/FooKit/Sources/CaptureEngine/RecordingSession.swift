import AVFoundation
import FooProtocol
import OSLog
import ScreenCaptureKit

public struct RecordingConfiguration: Sendable, Equatable {
    public enum Target: Sendable, Equatable {
        /// A display, or a part of it in points of the global display space.
        case display(CGDirectDisplayID, area: CGRect?)
        case window(CGWindowID)
    }

    public enum Codec: String, Sendable, CaseIterable {
        case hevc, h264

        var type: AVVideoCodecType {
            self == .hevc ? .hevc : .h264
        }
    }

    public var target: Target
    public var framesPerSecond = 60
    public var codec = Codec.hevc
    public var showsCursor = true
    public var showsClicks = false
    public var capturesSystemAudio = false
    public var capturesMicrophone = false
    /// The default microphone when nil.
    public var microphoneID: String?
    /// Keeps the microphone and the system audio on separate tracks.
    public var separatesAudioTracks = false
    /// Windows of Foo that belong in the recording, such as the keystroke display.
    public var includedOwnWindows: Set<CGWindowID> = []

    public init(target: Target) {
        self.target = target
    }
}

/// Records a stream into one or more files.
///
/// Pausing ends the current file and resuming starts another one. The files
/// are joined without encoding them again, and those already finished survive
/// a crash.
public actor RecordingSession {
    public enum StopReason: Sendable {
        /// The user stopped sharing from the system menu.
        case userStoppedSharing
        case insufficientStorage
        case failed(String)
    }

    private var configuration: RecordingConfiguration
    private let folder: URL
    private let onSystemStop: @Sendable (StopReason) -> Void

    private var stream: SCStream?
    private var streamObserver: StreamObserver?
    private var current: Segment?
    private var finished: [URL] = []
    private var finishedDuration: Double = 0

    private struct Segment {
        let url: URL
        let output: SCRecordingOutput
        let observer: RecordingObserver
    }

    /// `folder` receives the files. It must exist.
    public init(
        configuration: RecordingConfiguration,
        folder: URL,
        onSystemStop: @escaping @Sendable (StopReason) -> Void,
    ) {
        self.configuration = configuration
        self.folder = folder
        self.onSystemStop = onSystemStop
    }

    public var duration: Double {
        let running = current?.output.recordedDuration.seconds ?? 0
        return finishedDuration + (running.isFinite ? running : 0)
    }

    public func start() async throws {
        let (filter, streamConfiguration) = try await Self.makeStreamSetup(configuration)
        let observer = StreamObserver(onStop: onSystemStop)
        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: observer)
        let segment = makeSegment()
        try stream.addRecordingOutput(segment.output)
        try await stream.startCapture()
        self.stream = stream
        streamObserver = observer
        current = segment
        do {
            try await segment.observer.waitForStart()
        } catch {
            try? await stream.stopCapture()
            throw error
        }
    }

    /// The stream only knows the windows from its start, so those of Foo that
    /// open later have to be added.
    public func include(_ ownWindows: Set<CGWindowID>) async throws {
        guard let stream, case .display = configuration.target, ownWindows != configuration.includedOwnWindows
        else { return }
        var changed = configuration
        changed.includedOwnWindows = ownWindows
        let (filter, _) = try await Self.makeStreamSetup(changed)
        try await stream.updateContentFilter(filter)
        configuration = changed
    }

    public func pause() async throws {
        guard let stream, let segment = current else { return }
        try stream.removeRecordingOutput(segment.output)
        try await finish(segment)
    }

    public func resume() async throws {
        guard let stream, current == nil else { return }
        let segment = makeSegment()
        try stream.addRecordingOutput(segment.output)
        current = segment
        try await segment.observer.waitForStart()
    }

    /// Ends the recording and returns its files in order.
    public func stop() async throws -> [URL] {
        streamObserver?.ignoresStop = true
        if let stream, let segment = current {
            // Fails when the system has already ended the stream, which also
            // finishes the file.
            try? stream.removeRecordingOutput(segment.output)
            try await finish(segment)
        }
        try? await stream?.stopCapture()
        stream = nil
        return finished
    }

    private func finish(_ segment: Segment) async throws {
        let duration = segment.output.recordedDuration.seconds
        current = nil
        try await segment.observer.waitForFinish()
        finished.append(segment.url)
        finishedDuration += duration.isFinite ? duration : 0
    }

    private func makeSegment() -> Segment {
        let url = folder.appending(path: String(format: "%03d.mp4", finished.count + 1))
        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = url
        recording.outputFileType = .mp4
        recording.videoCodecType = configuration.codec.type
        recording.mixesAudioWithMicrophone = !configuration.separatesAudioTracks
        let observer = RecordingObserver()
        return Segment(
            url: url,
            output: SCRecordingOutput(configuration: recording, delegate: observer),
            observer: observer,
        )
    }

    private static func makeStreamSetup(
        _ configuration: RecordingConfiguration,
    ) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await ScreenContent.shareable()
        let filter: SCContentFilter
        let stream = SCStreamConfiguration()
        var size: CGSize

        switch configuration.target {
        case let .display(id, area):
            let display = try ScreenContent.display(id, in: content)
            filter = SCContentFilter(
                display: display,
                excludingApplications: ScreenContent.ownApplication(in: content),
                exceptingWindows: content.windows.filter { configuration.includedOwnWindows.contains($0.windowID) },
            )
            size = display.frame.size
            if let area {
                stream.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                size = area.size
            }
        case let .window(id):
            filter = try SCContentFilter(desktopIndependentWindow: ScreenContent.window(id, in: content))
            stream.ignoreShadowsSingleWindow = true
            size = filter.contentRect.size
        }

        let scale = CGFloat(filter.pointPixelScale)
        let pixels = DisplayGeometry.evenSize(CGSize(width: size.width * scale, height: size.height * scale))
        stream.width = pixels.width
        stream.height = pixels.height
        stream.scalesToFit = true
        stream.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(configuration.framesPerSecond))
        stream.queueDepth = 6
        stream.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        stream.colorSpaceName = CGColorSpace.sRGB
        stream.showsCursor = configuration.showsCursor
        stream.showMouseClicks = configuration.showsClicks
        stream.capturesAudio = configuration.capturesSystemAudio
        stream.excludesCurrentProcessAudio = true
        stream.captureMicrophone = configuration.capturesMicrophone
        stream.microphoneCaptureDeviceID = configuration.microphoneID
        return (filter, stream)
    }
}

/// Reports when the system ends a stream.
private final class StreamObserver: NSObject, SCStreamDelegate, @unchecked Sendable {
    private let onStop: @Sendable (RecordingSession.StopReason) -> Void
    private let ignores = OSAllocatedUnfairLock(initialState: false)

    var ignoresStop: Bool {
        get { ignores.withLock { $0 } }
        set { ignores.withLock { $0 = newValue } }
    }

    init(onStop: @escaping @Sendable (RecordingSession.StopReason) -> Void) {
        self.onStop = onStop
    }

    func stream(_: SCStream, didStopWithError error: any Error) {
        guard !ignoresStop else { return }
        switch (error as? SCStreamError)?.code {
        case .userStopped: onStop(.userStoppedSharing)
        case .insufficientStorage: onStop(.insufficientStorage)
        default: onStop(.failed(error.localizedDescription))
        }
    }
}

/// Turns the callbacks of a recording output into values that can be awaited.
private final class RecordingObserver: NSObject, SCRecordingOutputDelegate, Sendable {
    private enum Event {
        case started, finished
    }

    private struct State {
        var hasStarted = false
        var hasFinished = false
        var error: (any Error)?
        var waiters: [(event: Event, continuation: CheckedContinuation<Void, any Error>)] = []
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    func waitForStart() async throws {
        try await wait(for: .started)
    }

    func waitForFinish() async throws {
        try await wait(for: .finished)
    }

    func recordingOutputDidStartRecording(_: SCRecordingOutput) {
        update { $0.hasStarted = true }
    }

    func recordingOutputDidFinishRecording(_: SCRecordingOutput) {
        update { $0.hasFinished = true }
    }

    func recordingOutput(_: SCRecordingOutput, didFailWithError error: any Error) {
        update { $0.error = error }
    }

    private func wait(for event: Event) async throws {
        try await withCheckedThrowingContinuation { continuation in
            update { $0.waiters.append((event, continuation)) }
        }
    }

    /// Changes the state and resumes every waiter whose event has happened.
    private func update(_ change: (inout State) -> Void) {
        let ready = state.withLockUnchecked { state in
            change(&state)
            var ready: [(CheckedContinuation<Void, any Error>, Result<Void, any Error>)] = []
            state.waiters.removeAll { waiter in
                let happened = waiter.event == .started ? state.hasStarted || state.hasFinished : state.hasFinished
                if happened {
                    ready.append((waiter.continuation, .success(())))
                } else if let error = state.error {
                    ready.append((waiter.continuation, .failure(error)))
                } else {
                    return false
                }
                return true
            }
            return ready
        }
        for (continuation, result) in ready {
            continuation.resume(with: result)
        }
    }
}
