import AVFoundation
import AVKit
import FooCore
import SwiftUI

/// Plays video and sound.
@Observable
final class MediaPlayer: PreviewViewer {
    let player: AVPlayer
    private(set) var time = 0.0
    private(set) var isPlaying = false
    var duration = 0.0
    @ObservationIgnored private var timer: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?

    init(_ url: URL) {
        player = AVPlayer(url: url)
        timer = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 20), queue: .main,
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.time = time.seconds }
        }
        status = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let isPlaying = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = isPlaying }
        }
    }

    func setSpeed(_ speed: Float) {
        player.defaultRate = speed
        if player.rate != 0 { player.rate = speed }
    }

    func toggle() {
        if player.rate != 0 { return player.pause() }
        // Playing again from the end starts over.
        if duration > 0, time >= duration - 0.05 { seek(to: 0) }
        player.play()
    }

    func seek(to seconds: Double) {
        time = min(max(0, seconds), duration)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player.pause()
    }

    /// Without this, the player would keep the observer.
    func invalidate() {
        stop()
        timer.map(player.removeTimeObserver)
        timer = nil
        status = nil
    }

    func perform(_ action: PreviewAction) -> Bool {
        switch action {
        case .togglePlay: toggle()
        case let .seek(offset): seek(to: player.currentTime().seconds + offset)
        case let .frame(count):
            player.pause()
            player.currentItem?.step(byCount: count)
        case .stop: stop()
        default: return false
        }
        return true
    }
}

struct MediaContent: View {
    let session: PreviewSession
    let url: URL
    let isVideo: Bool
    @State private var media: MediaPlayer?
    @State private var hasFailed = false

    var body: some View {
        Group {
            if let media {
                if isVideo {
                    PlayerView(player: media.player)
                } else {
                    AudioPlayer(media: media, url: url)
                }
            } else if hasFailed {
                FileInfo(entry: session.current, problem: tr("macOS cannot play this format."))
            } else {
                Color.clear
            }
        }
        .task { await load() }
        .onChange(of: session.speed) { _, speed in media?.setSpeed(speed) }
        .onDisappear { media?.invalidate() }
    }

    private func load() async {
        let asset = AVURLAsset(url: url)
        guard let (isPlayable, duration, tracks) = try? await asset.load(.isPlayable, .duration, .tracks), isPlayable
        else {
            hasFailed = !Task.isCancelled
            return
        }
        guard !Task.isCancelled else { return }
        var details: [String] = []
        if let video = tracks.first(where: { $0.mediaType == .video }),
           let (size, transform) = try? await video.load(.naturalSize, .preferredTransform) {
            let turned = size.applying(transform)
            details.append("\(Int(abs(turned.width))) × \(Int(abs(turned.height)))")
        } else if let audio = tracks.first(where: { $0.mediaType == .audio }),
                  let format = try? await audio.load(.formatDescriptions).first?.audioStreamBasicDescription {
            details.append("\((format.mSampleRate / 1000).formatted(.number.precision(.fractionLength(0 ... 1)))) kHz")
        }
        guard !Task.isCancelled else { return }
        details.append(Self.text(duration.seconds))
        session.details = details
        let media = MediaPlayer(url)
        media.duration = duration.seconds.isFinite ? duration.seconds : 0
        media.setSpeed(session.speed)
        session.viewer = media
        self.media = media
    }

    static func text(_ seconds: Double) -> String {
        let seconds = seconds.isFinite ? max(0, seconds) : 0
        return Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        view.showsFullScreenToggleButton = true
        // The toolbar has the speed.
        view.speeds = []
        return view
    }

    func updateNSView(_: AVPlayerView, context _: Context) {}
}

private struct AudioPlayer: View {
    static let bars = 160
    let media: MediaPlayer
    let url: URL
    @State private var levels: [Float] = []

    var body: some View {
        VStack(spacing: 16) {
            waveform
            HStack(spacing: 14) {
                Button {
                    media.toggle()
                } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22))
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(media.isPlaying ? tr("Pause") : tr("Play"))
                Spacer()
                Text(verbatim: "\(MediaContent.text(media.time)) / \(MediaContent.text(media.duration))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .task { levels = await (try? Waveform.levels(of: url, count: Self.bars)) ?? [] }
    }

    private var waveform: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let step = size.width / CGFloat(Self.bars)
                let played = media.duration > 0 ? media.time / media.duration : 0
                for index in 0 ..< Self.bars {
                    let level = levels.indices.contains(index) ? CGFloat(levels[index]) : 0
                    let height = max(2, level * size.height)
                    let bar = CGRect(
                        x: CGFloat(index) * step, y: (size.height - height) / 2, width: max(1, step - 1.5),
                        height: height,
                    )
                    let isPlayed = Double(index) / Double(Self.bars) < played
                    context.fill(
                        Path(roundedRect: bar, cornerRadius: 1),
                        with: isPlayed ? .style(.tint) : .style(.quaternary),
                    )
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                media.seek(to: Double(drag.location.x / geometry.size.width) * media.duration)
            })
        }
        .frame(maxHeight: 160)
        .accessibilityElement()
        .accessibilityLabel(tr("Position"))
        .accessibilityValue(MediaContent.text(media.time))
        .accessibilityAdjustableAction { direction in
            media.seek(to: media.time + (direction == .increment ? 5 : -5))
        }
    }
}
