import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import SwiftUI

public nonisolated enum RecordingTarget: String, CaseIterable, SettingValue {
    case screen, window, area
}

extension RecordingConfiguration.Codec: SettingValue {}

extension SettingKey where Value == RecordingTarget {
    static var recordingTarget: Self {
        .init("recording.target", default: .screen)
    }
}

extension SettingKey where Value == RecordingConfiguration.Codec {
    static var recordingCodec: Self {
        .init("recording.codec", default: .hevc)
    }
}

extension SettingKey where Value == Int {
    static var recordingFrameRate: Self {
        .init("recording.fps", default: 60, in: 1 ... 120)
    }

    static var recordingCountdown: Self {
        .init("recording.countdown", default: 3, oneOf: [0, 3, 5, 10])
    }

    static var gifFrameRate: Self {
        .init("gif.fps", default: 15, in: 1 ... 50)
    }

    static var gifWidth: Self {
        .init("gif.width", default: 800, in: 100 ... 4000)
    }
}

extension SettingKey where Value == String {
    /// The default microphone when empty.
    static var recordingMicrophoneID: Self {
        .init("recording.microphoneID", default: "")
    }
}

extension SettingKey where Value == Bool {
    static var recordsMicrophone: Self {
        .init("recording.microphone", default: false)
    }

    static var recordsSystemAudio: Self {
        .init("recording.systemAudio", default: true)
    }

    static var recordsSeparateTracks: Self {
        .init("recording.separateTracks", default: false)
    }

    static var recordsCursor: Self {
        .init("recording.cursor", default: true)
    }

    static var recordsClicks: Self {
        .init("recording.clicks", default: false)
    }

    static var recordsKeystrokes: Self {
        .init("recording.keystrokes", default: false)
    }

    static var recordsAllKeys: Self {
        .init("recording.allKeys", default: false)
    }
}

struct RecordingSettingsView: View {
    @State private var settings = SettingsStore.shared
    @State private var microphones: [MicrophoneInfo] = []

    var body: some View {
        Form {
            Section {
                FolderPicker(tr("Save to"), key: .recordingFolder)
                Picker(tr("Video format"), selection: settings.binding(.recordingCodec)) {
                    Text(tr("HEVC (smaller files)")).tag(RecordingConfiguration.Codec.hevc)
                    Text(tr("H.264 (most compatible)")).tag(RecordingConfiguration.Codec.h264)
                }
                Picker(tr("Frame rate"), selection: settings.binding(.recordingFrameRate)) {
                    ForEach([30, 60], id: \.self) { Text(tr("\($0) fps")).tag($0) }
                }
                Picker(tr("Countdown"), selection: settings.binding(.recordingCountdown)) {
                    Text(tr("None")).tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text(tr("\($0) seconds")).tag($0) }
                }
            }
            Section {
                Toggle(tr("Record system audio"), isOn: settings.binding(.recordsSystemAudio))
                Toggle(tr("Record microphone"), isOn: settings.binding(.recordsMicrophone))
                Picker(tr("Microphone"), selection: settings.binding(.recordingMicrophoneID)) {
                    Text(tr("System default")).tag("")
                    ForEach(microphones, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
                }
                .disabled(!settings[.recordsMicrophone])
                Toggle(isOn: settings.binding(.recordsSeparateTracks)) {
                    Text(tr("Keep separate audio tracks"))
                    Text(tr("For editing later. Some players play only the first track."))
                }
            } header: {
                Text(tr("Audio"))
            }
            Section {
                Toggle(tr("Show the pointer"), isOn: settings.binding(.recordsCursor))
                Toggle(tr("Highlight clicks"), isOn: settings.binding(.recordsClicks))
                Toggle(isOn: settings.binding(.recordsKeystrokes)) {
                    Text(tr("Show keystrokes"))
                    Text(tr("Only when you record a screen or an area."))
                }
                Toggle(isOn: settings.binding(.recordsAllKeys)) {
                    Text(tr("Include keys without modifiers"))
                    Text(tr("Everything you type will be visible in the recording."))
                }
                .disabled(!settings[.recordsKeystrokes])
            } header: {
                Text(tr("Presentation"))
            }
        }
        .formStyle(.grouped)
        .task { microphones = ScreenContent.microphones() }
    }
}
