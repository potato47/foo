import AppKit
import AVFoundation
import AVKit
import CaptureEngine
import CaptureUI
import FooCore
import FooUI
import Observation
import SwiftUI

/// A window for trimming a recording and converting it.
enum RecordingEditor {
    static func open(_ url: URL) async {
        guard let info = try? await VideoFile.info(of: url) else {
            Toast.showError(tr("“\(url.lastPathComponent)” could not be opened."))
            return
        }
        let model = RecordingEditorModel(url: url, info: info)
        let screen = NSScreen.withPointer?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let factor = min(
            1,
            screen.width * 0.7 / CGFloat(info.width),
            (screen.height * 0.75 - 60) / CGFloat(info.height),
        )
        let size = CGSize(
            width: max(CGFloat(info.width) * factor, 680), height: max(CGFloat(info.height) * factor + 60, 420),
        )
        let window = NSWindow.hosting(RecordingEditorView(model: model), title: url.lastPathComponent, size: size)
        window.minSize = CGSize(width: 640, height: 360)
        window.titlebarAppearsTransparent = true
        WindowCoordinator.shared.track(window) { model.close() }
    }
}

@Observable
final class RecordingEditorModel {
    enum Format: String, CaseIterable, Identifiable {
        case mp4, mov, gif
        var id: String {
            rawValue
        }
    }

    let url: URL
    let info: VideoFile.Info
    let player: AVPlayer
    /// Weak, because the view owns the model.
    @ObservationIgnored weak var playerView: AVPlayerView?

    var format = Format.mp4
    var range: ClosedRange<Double>
    var progress: Double?
    var estimatedByteCount: Int64?
    @ObservationIgnored private var export: Task<Void, Never>?

    init(url: URL, info: VideoFile.Info) {
        self.url = url
        self.info = info
        self.range = 0 ... info.duration
        self.player = AVPlayer(url: url)
    }

    var isTrimmed: Bool {
        range != 0 ... info.duration
    }

    func close() {
        player.pause()
        export?.cancel()
    }

    /// Shows the trimming controls of the system, as in QuickTime Player.
    func trim() {
        guard let playerView, playerView.canBeginTrimming else { return }
        Task {
            guard await playerView.beginTrimming() == .okButton, let item = player.currentItem else { return }
            let start = item.reversePlaybackEndTime.seconds
            let end = item.forwardPlaybackEndTime.seconds
            let lower = start.isFinite ? max(0, start) : 0
            let upper = end.isFinite ? min(info.duration, end) : info.duration
            if lower < upper { range = lower ... upper }
        }
    }

    func estimate(framesPerSecond: Int, width: Int) async {
        estimatedByteCount = nil
        guard format == .gif else { return }
        // Wait until the user has stopped changing the options.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let size = try? await VideoFile.estimatedGIFByteCount(
            url, range: range, framesPerSecond: framesPerSecond, width: min(width, info.width),
        )
        if !Task.isCancelled { estimatedByteCount = size }
    }

    func startExport() {
        let settings = SettingsStore.shared
        let isGIF = format == .gif
        let framesPerSecond = isGIF ? settings[.gifFrameRate] : nil
        let width = isGIF ? min(settings[.gifWidth], info.width) : nil
        let output = FileNaming.availableURL(
            in: url.deletingLastPathComponent(), name: url.deletingPathExtension().lastPathComponent,
            fileExtension: format.rawValue,
        )
        progress = 0
        export = Task {
            defer { progress = nil }
            do {
                try await VideoFile.convert(
                    url, to: output, range: range, framesPerSecond: framesPerSecond, width: width,
                ) { value in
                    Task { @MainActor in if self.progress != nil { self.progress = value } }
                }
                Toast.show(tr("Exported “\(output.lastPathComponent)”"))
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                try? FileManager.default.removeItem(at: output)
                if !FooError.isCancellation(error) { Toast.showError(error.localizedDescription) }
            }
        }
    }

    func cancelExport() {
        export?.cancel()
    }
}

private struct RecordingEditorView: View {
    @Bindable var model: RecordingEditorModel
    @State private var settings = SettingsStore.shared

    private struct GIFOptions: Equatable {
        let isGIF: Bool, range: ClosedRange<Double>, framesPerSecond: Int, width: Int
    }

    var body: some View {
        PlayerView(model: model)
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .task(id: GIFOptions(
                isGIF: model.format == .gif, range: model.range,
                framesPerSecond: settings[.gifFrameRate], width: settings[.gifWidth],
            )) {
                await model.estimate(framesPerSecond: settings[.gifFrameRate], width: settings[.gifWidth])
            }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button(tr("Trim"), systemImage: "timeline.selection", action: model.trim)
            Text(Duration.seconds(model.range.upperBound - model.range.lowerBound)
                .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2, fractionalSecondsLength: 1))))
                .monospacedDigit()
                .foregroundStyle(model.isTrimmed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Spacer()
            if model.format == .gif { gifOptions }
            Picker(tr("Format"), selection: $model.format) {
                ForEach(RecordingEditorModel.Format.allCases) { Text(verbatim: $0.rawValue.uppercased()).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if let progress = model.progress {
                ProgressView(value: model.format == .gif ? progress : nil)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                Button(tr("Cancel"), action: model.cancelExport)
            } else {
                Button(tr("Export"), systemImage: "square.and.arrow.up", action: model.startExport)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut("e")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var gifOptions: some View {
        HStack(spacing: 8) {
            if let size = model.estimatedByteCount {
                Text(tr("About \(size.formatted(.byteCount(style: .file)))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Picker(tr("Width"), selection: settings.binding(.gifWidth)) {
                ForEach([480, 640, 800, 1200], id: \.self) { Text(verbatim: "\($0) px").tag($0) }
            }
            Picker(tr("Frame rate"), selection: settings.binding(.gifFrameRate)) {
                ForEach([10, 15, 20, 25], id: \.self) { Text(tr("\($0) fps")).tag($0) }
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

private struct PlayerView: NSViewRepresentable {
    let model: RecordingEditorModel

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = model.player
        view.showsFullScreenToggleButton = false
        model.playerView = view
        return view
    }

    func updateNSView(_: AVPlayerView, context _: Context) {}
}
