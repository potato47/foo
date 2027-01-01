import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

struct SpeechSettingsView: View {
    let speech: SpeechModule
    let settings: SettingsStore
    @State private var voices: [Voice] = []

    var body: some View {
        SettingsPage(title: tr("Speech")) {
            SettingsSection(footer: tr(
                "A voice reads only text in its own language. For other text, Foo uses the best voice of that language.",
            )) {
                SettingsPickerRow(tr("Voice"), selection: settings.binding(.speechVoice)) {
                    Text(tr("Automatic")).tag("")
                    ForEach(languages, id: \.self) { language in
                        Section(name(of: language)) {
                            ForEach(offered.filter { $0.info.language == language }) { voice in
                                Text(verbatim: title(of: voice)).tag(voice.id)
                            }
                        }
                    }
                }
                SettingsRow(tr("Speed")) {
                    HStack(spacing: 10) {
                        Slider(value: settings.binding(.speechRate), in: SpeakCommand.rates, step: 0.25)
                            .frame(width: 160)
                            .accessibilityLabel(tr("Speed"))
                        Text(verbatim: "\(settings[.speechRate].formatted())×")
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                SettingsRow(tr("Listen to it")) {
                    if speech.isSpeaking {
                        Button(tr("Stop"), action: speech.stopSpeaking)
                    } else {
                        Button(tr("Play"), action: play)
                    }
                }
            }
            SettingsSection {
                SettingsRow(
                    tr("More natural voices"),
                    subtitle: tr(
                        "Download an enhanced or premium voice in System Settings › Accessibility › Spoken Content. The voices of Siri are only for macOS.",
                    ),
                ) {
                    Button(tr("Open System Settings")) {
                        NSWorkspace.shared.open(
                            URL(
                                string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
                            )!,
                        )
                    }
                }
            }
        }
        .task { voices = await speech.voices() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { voices = await speech.voices() }
        }
    }

    /// Nearly 200 voices for 50 languages would hide the few that matter.
    private var offered: [Voice] {
        let wanted = Locale.preferredLanguages + ["en", "zh"]
        return voices.filter { voice in
            voice.id == settings[.speechVoice] || !voice.isNovelty && wanted.contains(where: voice.speaks)
        }
    }

    private var languages: [String] {
        Set(offered.map(\.info.language)).sorted()
    }

    private func name(of language: String) -> String {
        Localization.shared.locale.localizedString(forIdentifier: language) ?? language
    }

    private func title(of voice: Voice) -> String {
        switch voice.quality {
        case .standard: voice.info.name
        case .enhanced: tr("\(voice.info.name) (Enhanced)")
        case .premium: tr("\(voice.info.name) (Premium)")
        }
    }

    private func play() {
        let chosen = voices.first { $0.id == settings[.speechVoice] }
        // A voice in another language could not read the sentence.
        let language = chosen?.info.language ?? Localization.shared.locale.identifier
        var command = SpeakCommand(text: Self.sample(in: language))
        command.voice = chosen?.id
        Task {
            do {
                try await speech.say(command)
            } catch {
                if !FooError.isCancellation(error) { Toast.showError(error.localizedDescription) }
            }
        }
    }

    private static func sample(in language: String) -> String {
        language.hasPrefix("zh") ? "任务已经完成，请查看结果。" : "The task is finished. Please look at the result."
    }
}
