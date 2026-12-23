import FooProtocol
import FooUI
import Observation
import SwiftUI

/// A field for text.
@Observable
final class InputPrompt: Prompt {
    var text: String
    @ObservationIgnored let command: InputCommand
    @ObservationIgnored private let answer: (InputCommand.Response?) -> Void

    init(_ command: InputCommand, answer: @escaping (InputCommand.Response?) -> Void) {
        self.command = command
        self.answer = answer
        text = command.text
    }

    var content: AnyView? {
        AnyView(InputField(prompt: self))
    }

    var buttons: [PromptButton] {
        [
            PromptButton(id: 0, title: tr("Cancel")) { [weak self] in self?.cancel() },
            PromptButton(
                id: 1,
                title: tr("OK"),
                shortcut: command.style == .multiline ? "⌘↩" : nil,
                isProminent: true,
            ) {
                [weak self] in self?.finish()
            },
        ]
    }

    func handle(_ key: PromptKey) {
        if key == .submit || key == .commit { finish() }
    }

    func cancel() {
        answer(nil)
    }

    private func finish() {
        answer(.init(text: text))
    }
}

private struct InputField: View {
    @Bindable var prompt: InputPrompt

    var body: some View {
        if prompt.command.style == .multiline {
            TextEditor(text: $prompt.text)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .frame(height: 130)
                .overlay(alignment: .topLeading) {
                    if prompt.text.isEmpty {
                        Text(verbatim: prompt.command.placeholder)
                            .font(.system(size: 14))
                            .foregroundStyle(.tertiary)
                            // Where the text editor begins its first line.
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(prompt.command.question.message)
                .promptField()
        } else {
            PanelTextField(
                text: $prompt.text, placeholder: prompt.command.placeholder, label: prompt.command.question.message,
                fontSize: 15, isSecure: prompt.command.style == .secure,
            ) { key in
                switch key {
                case .submit: prompt.handle(.submit)
                case .close: prompt.cancel()
                case .up, .down: break
                }
            }
            .promptField()
        }
    }
}
