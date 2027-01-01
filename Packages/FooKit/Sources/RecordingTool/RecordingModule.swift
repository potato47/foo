import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Screen recordings and their export.
public final class RecordingModule: FooModule {
    public let id = "recording"

    private let settings = SettingsStore.shared
    private let controller = RecordingController()

    public init() {
        controller.didFinish = { [unowned self] item in present(item) }
        Task {
            let recovered = await RecordingController.recoverInterruptedRecordings()
            guard !recovered.isEmpty else { return }
            Toast.show(tr("An interrupted recording was recovered"), symbol: "arrow.counterclockwise")
        }
    }

    public var status: RecordingStatus {
        controller.status
    }

    public private(set) lazy var commands: [FooCommand] = [
        FooCommand(
            id: "record.toggle",
            title: self.controller.state == .idle ? tr("Start Recording") : tr("Stop Recording"),
            // The panel shows the options first.
            panelTitle: { [self] in controller.state == .idle ? tr("Screen Recording") : tr("Stop Recording") },
            symbol: "record.circle",
            hotKey: HotKey(settingText: "opt+cmd+6"), isInPanel: true,
        ) { [self] in try await toggle() },
        FooCommand(
            id: "record.pause",
            title: self.controller.state == .paused ? tr("Resume Recording") : tr("Pause Recording"),
            symbol: "pause.circle",
            isAvailable: { [self] in controller.state == .recording || controller.state == .paused },
        ) { [self] in try await togglePause() },
    ]

    private func toggle() async throws {
        switch controller.state {
        case .idle: try await controller.start(options())
        case .recording, .paused: try await controller.stop()
        case .preparing, .finishing: break
        }
    }

    private func togglePause() async throws {
        if controller.state == .paused { try await controller.resume() } else { try await controller.pause() }
    }

    public func stop() async {
        // Quitting ends the recording and keeps it.
        _ = try? await controller.stop()
    }

    /// The options from the settings.
    private func options() -> RecordingController.Options {
        let target: RecordStartCommand.Target = switch settings[.recordingTarget] {
        case .screen: .screen(nil)
        case .window: .selectWindow
        case .area: .selectArea
        }
        // The controller replaces the target when it is known.
        var configuration = RecordingConfiguration(target: .display(CGMainDisplayID(), area: nil))
        configuration.framesPerSecond = settings[.recordingFrameRate]
        configuration.codec = settings[.recordingCodec]
        configuration.showsCursor = settings[.recordsCursor]
        configuration.showsClicks = settings[.recordsClicks]
        configuration.capturesSystemAudio = settings[.recordsSystemAudio]
        configuration.capturesMicrophone = settings[.recordsMicrophone]
        configuration.separatesAudioTracks = settings[.recordsSeparateTracks]
        let microphone = settings[.recordingMicrophoneID]
        configuration.microphoneID = microphone.isEmpty ? nil : microphone
        return .init(
            target: target, countdown: settings[.recordingCountdown], configuration: configuration,
            showsKeystrokes: settings[.recordsKeystrokes], showsAllKeys: settings[.recordsAllKeys],
        )
    }

    private func present(_ item: CaptureItem) {
        Task {
            await CaptureThumbnail.show(item, actions: [
                .init(tr("Trim and Export"), symbol: "timeline.selection") { [self] in open(item) },
                .init(tr("Show in Finder"), symbol: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                },
            ]) { [self] in open(item) }
        }
    }

    /// Opens a recording from the history.
    public func open(_ item: CaptureItem) {
        trim(item.url)
    }

    /// Opens any video in the editor, which writes a new file.
    public func trim(_ url: URL) {
        Task { await RecordingEditor.open(url) }
    }

    // MARK: Interface

    public var panelStatus: AnyView? {
        AnyView(RecordingStatusCard(controller: controller))
    }

    public func panelOptions(for command: String) -> PanelOptions? {
        guard command == "record.toggle", [.idle, .preparing].contains(controller.state) else { return nil }
        return PanelOptions(opensFirst: true) { RecordingOptions(controller: controller) }
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Recordings"), symbol: "record.circle", group: .tools) { RecordingSettingsView()
        }
    }

    public var statusIndicator: StatusIndicator? {
        switch controller.state {
        case .recording, .paused, .finishing:
            StatusIndicator(
                symbol: controller.state == .paused ? "pause.circle.fill" : "record.circle.fill",
                text: Duration.seconds(controller.duration)
                    .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))),
                isPaused: controller.state == .paused,
            )
        case .idle, .preparing: nil
        }
    }

    // MARK: Command line

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.recordingTarget)
        settings.register(.recordingFolder)
        settings.register(.recordingCodec)
        settings.register(.recordingFrameRate)
        settings.register(.recordingCountdown)
        settings.register(.recordingMicrophoneID)
        settings.register(.recordsMicrophone)
        settings.register(.recordsSystemAudio)
        settings.register(.recordsSeparateTracks)
        settings.register(.recordsCursor)
        settings.register(.recordsClicks)
        settings.register(.recordsKeystrokes)
        settings.register(.recordsAllKeys)
        settings.register(.gifFrameRate)
        settings.register(.gifWidth)

        router.handle(ListMicrophonesCommand.self) { _ in ScreenContent.microphones() }
        router.handle(RecordStartCommand.self) { [self] in try await start($0) }
        router.handle(PauseRecordingCommand.self) { [self] _ in
            try await controller.pause()
            return status(of: nil)
        }
        router.handle(ResumeRecordingCommand.self) { [self] _ in
            try await controller.resume()
            return status(of: nil)
        }
        router.handle(StopRecordingCommand.self) { [self] _ in try await status(of: controller.stop()) }
        router.handle(DiscardRecordingCommand.self) { [self] _ in
            try await controller.discard()
            return status(of: nil)
        }
        router.handle(RecordingStatusCommand.self) { [self] _ in status(of: nil) }
        router.handle(ExportCommand.self) { [self] in try await export($0) }
    }

    private func start(_ command: RecordStartCommand) async throws -> RecordingResult {
        var options = options()
        options.target = command.target
        options.output = try command.output.map { try URL(remotePath: $0) }
        // Scripts expect the recording to run when the command returns.
        options.countdown = 0
        if let value = command.framesPerSecond {
            guard (1 ... 120).contains(value)
            else { throw FooError.invalid(tr("The frame rate must be between 1 and 120.")) }
            options.configuration.framesPerSecond = value
        }
        if let value = command.duration, value <= 0 { throw FooError.invalid(tr("The duration must be positive.")) }
        if let value = command.showsCursor { options.configuration.showsCursor = value }
        if let value = command.showsClicks { options.configuration.showsClicks = value }
        if let value = command.showsKeystrokes { options.showsKeystrokes = value }
        if let value = command.capturesSystemAudio { options.configuration.capturesSystemAudio = value }
        if let value = command.capturesMicrophone { options.configuration.capturesMicrophone = value }
        if let value = command.microphoneID { options.configuration.microphoneID = value }
        try await controller.start(options)

        guard let duration = command.duration else {
            return RecordingResult(path: nil, state: controller.state, duration: 0)
        }
        let timer = Task {
            // Counts recorded time, so pauses do not shorten the result.
            while controller.duration < duration {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await controller.stop()
        }
        defer { timer.cancel() }
        return try await status(of: controller.waitUntilFinished())
    }

    /// The state now, or a finished file.
    private func status(of item: CaptureItem?) -> RecordingResult {
        guard let item else {
            return RecordingResult(path: nil, state: controller.state, duration: controller.duration)
        }
        return RecordingResult(path: item.url.path(percentEncoded: false), state: .idle, duration: item.duration ?? 0)
    }

    private func export(_ command: ExportCommand) async throws -> ExportCommand.Response {
        let input = try URL(remotePath: command.input), output = try URL(remotePath: command.output)
        guard input.standardizedFileURL != output.standardizedFileURL else {
            throw FooError.invalid(tr("The input and output must be different files."))
        }
        guard ["mp4", "m4v", "mov", "gif"].contains(output.pathExtension.lowercased()) else {
            throw FooError.invalid(tr("Foo can export mp4, mov and gif files."))
        }
        guard let info = try? await VideoFile.info(of: input) else {
            throw FooError.invalid(tr("“\(command.input)” is not a video Foo can read."))
        }
        let start = command.start ?? 0, end = min(command.end ?? info.duration, info.duration)
        guard start >= 0, start < end else { throw FooError.invalid(tr("The time range is empty.")) }
        guard (1 ... 120).contains(command.framesPerSecond ?? 30), (16 ... 8192).contains(command.width ?? 800) else {
            throw FooError.invalid(tr("The frame rate or width is out of range."))
        }
        let isGIF = output.pathExtension.lowercased() == "gif"
        try await VideoFile.convert(
            input, to: output, range: start ... end,
            framesPerSecond: command.framesPerSecond ?? (isGIF ? settings[.gifFrameRate] : nil),
            width: command.width ?? (isGIF ? min(settings[.gifWidth], info.width) : nil),
        )
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return .init(path: command.output, byteCount: Int64(size), duration: end - start)
    }
}

private struct RecordingOptions: View {
    let controller: RecordingController
    @State private var settings = SettingsStore.shared
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        VStack(spacing: 12) {
            Picker(tr("Record"), selection: settings.binding(.recordingTarget)) {
                Text(tr("Screen")).tag(RecordingTarget.screen)
                Text(tr("Window")).tag(RecordingTarget.window)
                Text(tr("Area")).tag(RecordingTarget.area)
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            HStack(spacing: 8) {
                PanelToggle(
                    tr("Microphone"), symbol: "mic.fill", offSymbol: "mic.slash",
                    isOn: settings.binding(.recordsMicrophone),
                )
                PanelToggle(
                    tr("System Audio"), symbol: "speaker.wave.2.fill", offSymbol: "speaker.slash",
                    isOn: settings.binding(.recordsSystemAudio),
                )
                PanelToggle(
                    tr("Keystrokes"), symbol: "keyboard.fill", offSymbol: "keyboard",
                    isOn: settings.binding(.recordsKeystrokes),
                )
                .disabled(settings[.recordingTarget] == .window)
                PanelToggle(
                    tr("Clicks"), symbol: "cursorarrow.click.2", offSymbol: "cursorarrow",
                    isOn: settings.binding(.recordsClicks),
                )
                Spacer(minLength: 4)
                Button {
                    registry.run("record.toggle")
                } label: {
                    Label(tr("Record"), systemImage: "record.circle")
                        .padding(.horizontal, 2)
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(controller.state == .preparing)
            }
        }
    }
}

private struct RecordingStatusCard: View {
    let controller: RecordingController
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        switch controller.state {
        case .idle, .preparing: EmptyView()
        case .recording, .paused, .finishing: PanelCard { controls }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 9))
                .foregroundStyle(controller.state == .paused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .symbolEffect(.pulse, isActive: controller.state == .recording)
            Text(Duration.seconds(controller.duration).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
                .font(.title2.monospacedDigit().weight(.medium))
                .contentTransition(.numericText())
            Spacer()
            Button(tr("Discard"), systemImage: "trash") { perform { try await controller.discard() } }
                .glassButton()
            Button(
                controller.state == .paused ? tr("Resume") : tr("Pause"),
                systemImage: controller.state == .paused ? "play.fill" : "pause.fill",
            ) {
                // The panel stays open, unlike with a command.
                perform { controller.state == .paused ? try await controller.resume() : try await controller.pause() }
            }
            .glassButton()
            Button(tr("Stop"), systemImage: "stop.fill") { registry.run("record.toggle") }
                .buttonStyle(.glassProminent)
                .tint(.red)
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .disabled(controller.state == .finishing)
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { registry.didFail(error) }
        }
    }
}
