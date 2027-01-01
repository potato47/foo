import FooCore
import FooProtocol
import FooUI
import Foundation
import OSLog
import SwiftUI

public extension SettingKey where Value == String {
    /// Empty to choose one for each text.
    static var speechVoice: Self {
        .init("speech.voice", default: "")
    }
}

public extension SettingKey where Value == Double {
    static var speechRate: Self {
        .init("speech.rate", default: 1, in: SpeakCommand.rates)
    }
}

/// Reads text aloud with the voices of macOS.
@Observable
public final class SpeechModule: FooModule {
    public let id = "speech"

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let queue = TurnQueue()
    @ObservationIgnored private let logger = Logger(category: "speech")
    /// Everything that is read or waits, also when nobody waits for its end.
    private var speeches: [UUID: Task<Void, any Error>] = [:]

    public convenience init() {
        self.init(settings: .shared, engine: SystemSpeech())
    }

    init(settings: SettingsStore, engine: any SpeechEngine) {
        self.settings = settings
        self.engine = engine
    }

    public var commands: [FooCommand] {
        [FooCommand(
            id: "speech.stop", title: tr("Stop Speaking"), symbol: "speaker.slash", isInMenu: false,
            isAvailable: { [unowned self] in isSpeaking },
        ) { [unowned self] in stopSpeaking() }]
    }

    public var panelStatus: AnyView? {
        AnyView(SpeechStatus(speech: self))
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Speech"), symbol: "speaker.wave.2", group: .tools) { [unowned self] in
            SpeechSettingsView(speech: self, settings: settings)
        }
    }

    public func stop() async {
        stopSpeaking()
    }

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.speechVoice)
        settings.register(.speechRate)
        router.handle(SpeakCommand.self) { [unowned self] command in
            try await say(command)
            return Acknowledgement()
        }
        router.handle(StopSpeakingCommand.self) { [unowned self] _ in
            stopSpeaking()
            return Acknowledgement()
        }
        router.handle(VoicesCommand.self) { [unowned self] _ in await voices().map(\.info) }
    }

    // MARK: Speaking

    var isSpeaking: Bool {
        !speeches.isEmpty
    }

    /// The best ones of each language first.
    func voices() async -> [Voice] {
        await engine.voices().sorted {
            ($0.info.language, -$0.quality.rank, $0.info.name, $0.id)
                < ($1.info.language, -$1.quality.rank, $1.info.name, $1.id)
        }
    }

    func say(_ command: SpeakCommand) async throws {
        // Mistakes are reported even if the caller does not wait.
        let utterance = try await utterance(for: command)
        try Task.checkCancellation()
        let id = UUID()
        let speech = Task { [queue, engine] in
            defer { speeches[id] = nil }
            do {
                try await queue.run { try await engine.speak(utterance) }
            } catch {
                if !FooError.isCancellation(error) {
                    logger.error("Cannot speak: \(error.localizedDescription, privacy: .public)")
                }
                throw error
            }
        }
        speeches[id] = speech
        guard command.waits else { return }
        try await withTaskCancellationHandler { try await speech.value } onCancel: { speech.cancel() }
    }

    func stopSpeaking() {
        for speech in speeches.values {
            speech.cancel()
        }
    }

    private func utterance(for command: SpeakCommand) async throws -> Utterance {
        guard command.text.contains(where: { !$0.isWhitespace }) else {
            throw FooError.invalid(tr("“\("text")” is empty."))
        }
        let picker = await VoicePicker(voices: engine.voices(), systemVoice: engine.systemVoice)
        if let voice = command.voice, !picker.voices.contains(where: { $0.id == voice }) {
            throw FooError.invalid(tr("There is no voice “\(voice)”. See `foo tool speech voices`."))
        }
        return Utterance(
            text: command.text,
            voice: command.voice ?? picker.voice(
                for: command.text, preferred: settings[.speechVoice],
                fallbackLanguage: Localization.shared.locale.identifier,
            )?.id,
            rate: command.rate ?? settings[.speechRate],
            volume: command.volume,
        )
    }
}

private struct SpeechStatus: View {
    let speech: SpeechModule

    var body: some View {
        if speech.isSpeaking {
            PanelCard {
                HStack {
                    Label(tr("Speaking"), systemImage: "speaker.wave.2.fill")
                    Spacer()
                    Button(tr("Stop"), systemImage: "stop.fill", action: speech.stopSpeaking)
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .glassButton()
                }
            }
        }
    }
}
