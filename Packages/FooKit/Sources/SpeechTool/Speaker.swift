import AVFAudio
import FooCore
import FooProtocol

/// What is read, with everything decided.
struct Utterance: Equatable {
    var text: String
    /// Nil for the voice of macOS.
    var voice: String?
    /// 1 is the normal speed.
    var rate = 1.0
    var volume = 1.0
}

/// The voices of macOS. The tests replace them, so that they make no sound.
protocol SpeechEngine {
    func voices() async -> [Voice]
    func systemVoice(for language: String) -> String?
    /// Returns when the text has been read. Falls silent when its task is cancelled.
    func speak(_ utterance: Utterance) async throws
}

struct SystemSpeech: SpeechEngine {
    /// The list comes from another process, and the first time takes a while.
    @concurrent func voices() async -> [Voice] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            Voice(
                info: VoiceInfo(
                    id: voice.identifier, name: voice.name, language: voice.language, quality: .init(voice.quality),
                ),
                isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
            )
        }
    }

    func systemVoice(for language: String) -> String? {
        AVSpeechSynthesisVoice(language: language)?.identifier
    }

    func speak(_ utterance: Utterance) async throws {
        let speech = AVSpeechUtterance(string: utterance.text)
        speech.voice = utterance.voice.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        speech.rate = Self.systemRate(utterance.rate)
        speech.volume = Float(utterance.volume)
        try await SpeechSession().speak(speech)
    }

    /// macOS has a scale from 0 to 1 of its own. These are measured: at 0.6, a
    /// text takes about 1/1.6 of the time. Voices differ a little.
    static func systemRate(_ rate: Double) -> Float {
        let scale: [(rate: Double, system: Double)] = [
            (0.5, 0.1),
            (0.75, 0.3),
            (1, 0.5),
            (1.25, 0.55),
            (1.6, 0.6),
            (2, 0.66),
        ]
        for (low, high) in zip(scale, scale.dropFirst()) where rate <= high.rate {
            let part = max(0, (rate - low.rate) / (high.rate - low.rate))
            return Float(low.system + part * (high.system - low.system))
        }
        return Float(scale.last!.system)
    }
}

private extension VoiceInfo.Quality {
    nonisolated init(_ quality: AVSpeechSynthesisVoiceQuality) {
        self = switch quality {
        case .premium: .premium
        case .enhanced: .enhanced
        default: .standard
        }
    }
}

/// Reads one text. The delegate is `Sendable`, which would turn off the default isolation.
@MainActor private final class SpeechSession: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, any Error>?
    private var watchdog: Task<Void, any Error>?

    func speak(_ utterance: AVSpeechUtterance) async throws {
        try Task.checkCancellation()
        synthesizer.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                // macOS reports no errors, and everything that waits would wait forever.
                watchdog = Task { [weak self] in
                    try await Task.sleep(for: .seconds(10))
                    self?.end(.failure(FooError.failed(tr("The voice did not start to speak."))))
                }
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor in self.end(.failure(CancellationError())) }
        }
    }

    private func end(_ result: Result<Void, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        watchdog?.cancel()
        synthesizer.stopSpeaking(at: .immediate)
        continuation.resume(with: result)
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didStart _: AVSpeechUtterance) {
        Task { @MainActor in watchdog?.cancel() }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) {
        Task { @MainActor in end(.success(())) }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel _: AVSpeechUtterance) {
        Task { @MainActor in end(.failure(CancellationError())) }
    }
}
