import FooCore
import FooProtocol

/// The command line tool explains these mistakes in terms of its options. Others
/// send the commands themselves.
@MainActor extension Question {
    func check() throws {
        guard message.contains(where: { !$0.isWhitespace }) else {
            throw FooError.invalid(tr("“\("message")” is empty."))
        }
    }
}

@MainActor extension ConfirmCommand {
    func check() throws {
        let titles = buttons + [cancelButton].compactMap(\.self)
        guard titles.allSatisfy({ $0.contains { !$0.isWhitespace } }) else {
            throw FooError.invalid(tr("A button needs a title."))
        }
        guard Set(titles).count == titles.count else {
            throw FooError.invalid(tr("Two buttons have the same title."))
        }
        guard buttons.count <= 4 else { throw FooError.invalid(tr("There can be up to 4 buttons.")) }
    }
}

@MainActor extension ChooseCommand {
    func check() throws {
        guard !choices.isEmpty else { throw FooError.invalid(tr("“\("choices")” is empty.")) }
        if let unknown = selected.first(where: { !choices.contains($0) }) {
            throw FooError.invalid(tr("“\(unknown)” is not one of the choices."))
        }
        guard allowsMultiple || selected.count <= 1 else {
            throw FooError.invalid(tr("Several choices in “\("selected")” need “\("allowsMultiple")”."))
        }
    }
}
