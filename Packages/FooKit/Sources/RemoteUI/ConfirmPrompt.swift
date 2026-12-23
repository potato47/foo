import AppKit
import FooProtocol
import FooUI
import Observation
import SwiftUI

/// Buttons to choose from. Arrows move between them, Return presses one.
@Observable
final class ConfirmPrompt: Prompt {
    private struct Option {
        let title: String
        var isCancel = false
        var isDestructive = false
    }

    /// From left to right. The main button is the last one.
    @ObservationIgnored private let options: [Option]
    @ObservationIgnored private let canCancel: Bool
    @ObservationIgnored private let answer: (ConfirmCommand.Response?) -> Void
    private(set) var selection: Int

    init(_ command: ConfirmCommand, answer: @escaping (ConfirmCommand.Response?) -> Void) {
        let titles = command.buttons.isEmpty ? [tr("OK")] : command.buttons
        var options = titles.enumerated().reversed().map { index, title in
            Option(title: title, isDestructive: index == 0 && command.isDestructive)
        }
        if command.canCancel {
            options.insert(Option(title: command.cancelButton ?? tr("Cancel"), isCancel: true), at: 0)
        }
        self.options = options
        self.canCancel = command.canCancel
        self.answer = answer
        // Return alone must not do something that cannot be undone.
        selection = command.isDestructive ? 0 : options.count - 1
    }

    var content: AnyView? {
        nil
    }

    var buttons: [PromptButton] {
        options.enumerated().map { index, option in
            PromptButton(
                id: index, title: option.title, isProminent: index == selection, isDestructive: option.isDestructive,
            ) { [weak self] in self?.press(index) }
        }
    }

    func handle(_ key: PromptKey) {
        switch key {
        case .left, .up: select(selection - 1)
        case .right, .down: select(selection + 1)
        case .submit, .commit: press(selection)
        }
    }

    /// Escape closes a message that cannot be cancelled.
    func cancel() {
        if canCancel { answer(nil) } else { press(options.count - 1) }
    }

    /// Continues at the other end, so that Tab reaches every button.
    private func select(_ index: Int) {
        guard options.count > 1 else { return }
        selection = (index + options.count) % options.count
        NSAccessibility.announce(options[selection].title)
    }

    private func press(_ index: Int) {
        answer(options[index].isCancel ? nil : .init(button: options[index].title))
    }
}
