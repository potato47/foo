import FooCore
import FooProtocol
import SwiftUI

public extension SettingKey where Value == Bool {
    /// Only for the settings window, because turning it on downloads a program.
    static var usesAI: Self {
        .init("ai.enabled", default: false)
    }
}

public extension SettingKey where Value == String {
    /// For requests that do not name a model. Empty if there is none.
    static var aiModel: Self {
        .init("ai.model", default: "")
    }
}

/// Lets scripts and plugins use AI models with the accounts of the user.
///
/// The work is done by pi-ai, a library in JavaScript, in a program of its own.
/// Its source is in `sidecar`.
public final class AIModule: FooModule {
    public let id = "ai"
    private let settings: SettingsStore
    private let runtime: BunRuntime
    private let service: AIService
    private let usage: AIUsage

    public convenience init() {
        let support = AppIdentity.current.supportDirectory
        let sidecar = Bundle.main.resourceURL!.appending(path: "sidecar", directoryHint: .isDirectory)
        // Both files are part of the app.
        let release = try! JSONDecoder().decode(
            BunRuntime.Release.self, from: Data(contentsOf: sidecar.appending(path: "runtime.json")),
        )
        let runtime = BunRuntime(
            release: release, folder: support.appending(path: "Runtime", directoryHint: .isDirectory),
        )
        let accounts = AIAccounts(storage: KeychainItem(
            service: "\(AppIdentity.current.bundleID).ai", account: "accounts", label: "Foo AI Accounts",
        ))
        self.init(settings: .shared, runtime: runtime, service: AIService(
            accounts: accounts,
            program: .init(
                executable: runtime.executable,
                arguments: ["--no-install", sidecar.appending(path: "main.js").path(percentEncoded: false)],
                log: support.appending(path: "AI/sidecar.log"),
            ),
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
        ), usage: AIUsage(file: support.appending(path: "AI/usage.json")))
    }

    init(settings: SettingsStore, runtime: BunRuntime, service: AIService, usage: AIUsage) {
        self.settings = settings
        self.runtime = runtime
        self.service = service
        self.usage = usage
        settings.observe(.usesAI) { [runtime, service] isOn in
            Task {
                if isOn {
                    // The settings show a failure.
                    try? await runtime.install()
                } else {
                    runtime.cancel()
                    await service.stop()
                }
            }
        }
    }

    public var commands: [FooCommand] {
        []
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("AI"), symbol: "sparkles", tint: .pink) { [settings, runtime, service, usage] in
            AISettings(settings: settings, runtime: runtime, service: service, usage: usage)
        }
    }

    public func stop() async {
        await service.stop()
    }

    // MARK: Command line

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.aiModel)
        router.handle(AIModelsCommand.self) { [unowned self] _ in
            try checkIsOn()
            return try await .init(models: service.models(), defaultModel: defaultModel)
        }
        router.handle(AIStreamCommand.self) { [unowned self] command, emit in
            try await stream(command.request) { try await emit(Data($0.utf8)) }
            return Acknowledgement()
        }
        router.handle(AICompleteCommand.self) { [unowned self] command in
            var last = ""
            try await stream(command.request) { last = $0 }
            struct Done: Decodable { let message: JSONValue }
            // Anything else would have been an error.
            guard let done = try? JSONDecoder().decode(Done.self, from: Data(last.utf8)) else {
                throw FooError.failed(tr("The model did not send an answer."))
            }
            return done.message
        }
    }

    private func stream(_ request: AIRequest, onEvent: @escaping (String) async throws -> Void) async throws {
        try checkIsOn()
        try await withTimeLimit(request.timeout) { [self] in
            try await service.stream(
                String(decoding: request.json, as: UTF8.self), defaultModel: defaultModel,
            ) { [usage] event in
                usage.record(event: event)
                try await onEvent(event)
            }
        }
    }

    private var defaultModel: String? {
        settings[.aiModel].isEmpty ? nil : settings[.aiModel]
    }

    private func checkIsOn() throws {
        guard settings[.usesAI] else {
            throw FooError.failed(tr("AI models are turned off. Turn them on in Foo › Settings › AI."))
        }
    }

    private func withTimeLimit(_ seconds: Double?, _ body: @escaping () async throws -> Void) async throws {
        guard let seconds else { return try await body() }
        let task = Task { try await body() }
        var isLate = false
        let timer = Task {
            try await Task.sleep(for: .seconds(seconds))
            isLate = true
            task.cancel()
        }
        defer { timer.cancel() }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            throw isLate ? FooError.failed(tr("The model did not finish in time.")) : error
        }
    }
}
