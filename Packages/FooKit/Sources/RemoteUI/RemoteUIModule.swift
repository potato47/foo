import FooCore
import FooProtocol
import Foundation

/// User interface that other programs show with `foo ui`.
///
/// Each kind has its own command. To add one that asks something, write a
/// `Prompt` for it.
public final class RemoteUIModule: FooModule {
    public let id = "ui"
    public let commands: [FooCommand] = []

    private let queue = PromptQueue()
    private let isBlocked: () -> Bool
    private let willShow: () -> Void

    /// Nothing appears while `isBlocked` returns true. `willShow` closes what
    /// would cover the panel.
    public init(isBlocked: @escaping () -> Bool, willShow: @escaping () -> Void) {
        self.isBlocked = isBlocked
        self.willShow = willShow
    }

    public func register(with router: RemoteRouter, settings _: SettingsStore) {
        router.handle(ConfirmCommand.self) { [unowned self] command, caller in
            try command.check()
            return try await ask(command.question, from: caller) { ConfirmPrompt(command, answer: $0) }
        }
        router.handle(InputCommand.self) { [unowned self] command, caller in
            try await ask(command.question, from: caller) { InputPrompt(command, answer: $0) }
        }
        router.handle(ChooseCommand.self) { [unowned self] command, caller in
            try command.check()
            return try await ask(command.question, from: caller) { ChoosePrompt(command, answer: $0) }
        }
    }

    private func ask<Answer: Sendable>(
        _ question: Question, from caller: RemoteCaller,
        _ makePrompt: @escaping (@escaping (Answer?) -> Void) -> any Prompt,
    ) async throws -> Answer {
        try question.check()
        var question = question
        // The user must be able to rely on the name of a plugin.
        if case let .plugin(plugin) = caller { question.source = plugin.name }
        return try await Self.withTimeout(question.timeout) { [self] in
            try await queue.run {
                // A panel below the selection would take the keyboard from it.
                while isBlocked() {
                    try await Task.sleep(for: .milliseconds(200))
                }
                try Task.checkCancellation()
                willShow()
                return try await PromptSession().run(question, makePrompt)
            }
        }
    }

    /// Cancels the operation after a number of seconds.
    static func withTimeout<Value: Sendable>(
        _ seconds: Double?, _ operation: @escaping () async throws -> Value,
    ) async throws -> Value {
        let task = Task { try await operation() }
        let timer = Task {
            guard let seconds else { return false }
            try await Task.sleep(for: .seconds(seconds))
            task.cancel()
            return true
        }
        do {
            let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            timer.cancel()
            return value
        } catch {
            timer.cancel()
            if FooError.isCancellation(error), await (try? timer.value) == true {
                throw FooError.failed(tr("There was no answer in time."))
            }
            throw error
        }
    }
}
