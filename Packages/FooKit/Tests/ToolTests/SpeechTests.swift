@testable import FooCore
import FooProtocol
import Foundation
@testable import SpeechTool
import Testing

private func voice(
    _ id: String, _ language: String, _ quality: VoiceInfo.Quality = .standard, isNovelty: Bool = false,
) -> Voice {
    Voice(info: VoiceInfo(id: id, name: id, language: language, quality: quality), isNovelty: isNovelty)
}

struct VoicePickerTests {
    private var picker = VoicePicker(voices: [
        voice("bells", "en-US", .premium, isNovelty: true), voice("eddy", "en-US"), voice("samantha", "en-US"),
        voice("kate", "en-GB", .premium), voice("reed", "zh-CN"), voice("tingting", "zh-CN"),
        voice("sinji", "zh-HK", .premium), voice("meijia", "zh-TW"), voice("kyoko", "ja-JP"), voice("thomas", "fr-CA"),
    ]) { ["en-US": "samantha", "zh-CN": "tingting"][$0] }

    private func pick(_ text: String, preferred: String = "") -> String? {
        picker.voice(for: text, preferred: preferred, fallbackLanguage: "zh-Hans")?.id
    }

    @Test(arguments: [
        ("任务完成了，请查看结果。", "tingting"), ("任務已經完成，請查看結果。", "meijia"),
        ("The task is finished.", "samantha"), ("Done", "samantha"), ("42%", "tingting"),
        ("PR merged，build passed，tests passed，完成", "tingting"), ("タスクが完了しました。", "kyoko"),
        // No voice of the usual region.
        ("La tâche est terminée, merci beaucoup.", "thomas"),
    ]) func `suits the language`(text: String, id: String) {
        #expect(pick(text) == id)
    }

    @Test mutating func `prefers better voices`() {
        picker.voices.append(voice("yue", "zh-CN", .premium))
        picker.voices.append(voice("lili", "zh-CN", .enhanced))
        #expect(pick("任务完成了") == "yue")
    }

    @Test func `uses the chosen voice only for its language`() {
        #expect(pick("任务完成了", preferred: "reed") == "reed")
        #expect(pick("The task is finished.", preferred: "reed") == "samantha")
        #expect(pick("The task is finished.", preferred: "bells") == "bells")
        #expect(pick("任务完成了", preferred: "gone") == "tingting")
    }

    @Test func `leaves other languages to macOS`() {
        #expect(pick("Задача выполнена, посмотрите результат.") == nil)
    }
}

struct SpeechModuleTests {
    /// Each text takes until `finish`, or ends at once.
    private final class Engine: SpeechEngine {
        var endsAtOnce = false
        var failure: FooError?
        private(set) var spoken: [Utterance] = []
        private var current: CheckedContinuation<Void, any Error>?

        func voices() async -> [Voice] {
            [voice("samantha", "en-US"), voice("tingting", "zh-CN"), voice("yue", "zh-CN", .premium)]
        }

        func systemVoice(for _: String) -> String? {
            nil
        }

        func speak(_ utterance: Utterance) async throws {
            spoken.append(utterance)
            if let failure { throw failure }
            if endsAtOnce { return }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { current = $0 }
            } onCancel: {
                Task { @MainActor in self.end(.failure(CancellationError())) }
            }
        }

        func finish() {
            end(.success(()))
        }

        private func end(_ result: Result<Void, any Error>) {
            current?.resume(with: result)
            current = nil
        }
    }

    private let engine = Engine()
    private let settings: SettingsStore
    private let speech: SpeechModule
    private let router: RemoteRouter

    init() throws {
        settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-speech-\(UUID().uuidString)")))
        speech = SpeechModule(settings: settings, engine: engine)
        let folder = FileManager.default.temporaryDirectory.appending(path: "foo-speech-\(UUID().uuidString)")
        router = RemoteRouter(access: .init(storage: MemoryStorage()), audit: .init(folder: folder))
        speech.register(with: router, settings: settings)
    }

    private func command(_ text: String, waits: Bool = true) -> SpeakCommand {
        var command = SpeakCommand(text: text)
        command.waits = waits
        return command
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0 ..< 200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @Test func `reads one after another`() async throws {
        _ = try await router.send(command("one", waits: false))
        let second = Task { try await router.send(command("two")) }
        try await wait { engine.spoken.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(engine.spoken.map(\.text) == ["one"] && speech.isSpeaking)
        engine.finish()
        try await wait { engine.spoken.count == 2 }
        engine.finish()
        _ = try await second.value
        #expect(!speech.isSpeaking)
    }

    @Test func `stops everything`() async throws {
        let calls = ["one", "two"].map { text in Task { try await router.send(command(text)) } }
        try await wait { engine.spoken.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        _ = try await router.send(StopSpeakingCommand())
        for call in calls {
            await #expect { try await call.value } throws: { ($0 as? RemoteError)?.code == .cancelled }
        }
        #expect(engine.spoken.count == 1 && !speech.isSpeaking)
    }

    /// Ctrl-C in one terminal is not for the others.
    @Test func `A caller that leaves ends only its own text`() async throws {
        let first = Task { try await router.send(command("one")) }
        try await wait { engine.spoken.count == 1 }
        _ = try await router.send(command("two", waits: false))
        first.cancel()
        try await wait { engine.spoken.count == 2 }
        #expect(engine.spoken.last?.text == "two" && speech.isSpeaking)
        engine.finish()
        try await wait { !speech.isSpeaking }
    }

    @Test func `uses the settings unless told otherwise`() async throws {
        engine.endsAtOnce = true
        settings[.speechVoice] = "tingting"
        settings[.speechRate] = 1.5
        _ = try await router.send(command("任务完成了"))
        var own = command("任务完成了")
        (own.voice, own.rate, own.volume) = ("samantha", 0.5, 0.2)
        _ = try await router.send(own)
        #expect(engine.spoken == [
            Utterance(text: "任务完成了", voice: "tingting", rate: 1.5),
            Utterance(text: "任务完成了", voice: "samantha", rate: 0.5, volume: 0.2),
        ])
    }

    @Test func `reports mistakes even to those who do not wait`() async throws {
        var unknown = command("Hello", waits: false)
        unknown.voice = "nobody"
        for command in [unknown, command(" \n", waits: false)] {
            await #expect { try await router.send(command) } throws: { ($0 as? RemoteError)?.code == .invalidRequest }
        }
        #expect(engine.spoken.isEmpty)
        engine.failure = .failed("broken")
        await #expect { try await router.send(command("Hello")) } throws: { ($0 as? RemoteError)?.code == .failed }
        #expect(!speech.isSpeaking)
    }

    @Test func `lists the best voices first`() async throws {
        #expect(try await router.send(VoicesCommand()).map(\.id) == ["samantha", "yue", "tingting"])
    }

    @Test func `translates the speed`() {
        #expect(SystemSpeech.systemRate(1) == 0.5)
        let rates = [0.1, 0.5, 0.75, 1, 1.25, 1.6, 2, 9].map(SystemSpeech.systemRate)
        #expect(rates == rates.sorted() && rates.allSatisfy { (0.1 ... 0.66).contains($0) })
    }
}
