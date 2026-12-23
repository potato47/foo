import AppKit
import FooCore
import FooProtocol
import FooUI
import Observation
import SwiftUI

/// A list with a field that filters it.
@Observable
final class ChoosePrompt: Prompt {
    struct Choice: Identifiable {
        let id: Int
        let title: String
    }

    var query = "" {
        didSet { if query != oldValue { update() } }
    }

    private(set) var results: [Choice]
    /// The position in `results`.
    private(set) var selection = 0
    private(set) var checked: Set<Int> = []

    @ObservationIgnored let choices: [Choice]
    @ObservationIgnored let allowsMultiple: Bool
    @ObservationIgnored private let answer: (ChooseCommand.Response?) -> Void
    /// Reading pinyin takes too long for many choices, so these come later.
    @ObservationIgnored private var texts: [SearchText]?

    init(_ command: ChooseCommand, answer: @escaping (ChooseCommand.Response?) -> Void) {
        choices = command.choices.enumerated().map { Choice(id: $0, title: $1) }
        results = choices
        allowsMultiple = command.allowsMultiple
        self.answer = answer
        let selected = choices.filter { command.selected.contains($0.title) }.map(\.id)
        if allowsMultiple { checked = Set(selected) }
        selection = selected.first ?? 0
    }

    var selected: Choice? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    var content: AnyView? {
        AnyView(ChoiceList(prompt: self))
    }

    var buttons: [PromptButton] {
        [
            PromptButton(id: 0, title: tr("Cancel")) { [weak self] in self?.cancel() },
            PromptButton(
                id: 1, title: allowsMultiple ? tr("Done") : tr("Choose"), shortcut: allowsMultiple ? "⌘↩" : nil,
                isProminent: true,
            ) { [weak self] in self?.handle(.commit) },
        ]
    }

    func handle(_ key: PromptKey) {
        switch key {
        case .up, .left: move(by: -1)
        case .down, .right: move(by: 1)
        case .submit: pick(selected)
        case .commit: if allowsMultiple { finish(choices.filter { checked.contains($0.id) }) } else { pick(selected) }
        }
    }

    func cancel() {
        answer(nil)
    }

    /// Return or a click: the answer, or a check mark if there can be several.
    func pick(_ choice: Choice?) {
        guard let choice else { return }
        guard allowsMultiple else { return finish([choice]) }
        checked.formSymmetricDifference([choice.id])
        selection = results.firstIndex { $0.id == choice.id } ?? selection
    }

    private func finish(_ choices: [Choice]) {
        answer(.init(values: choices.map(\.title)))
    }

    /// Continues at the other end.
    private func move(by offset: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + offset + results.count) % results.count
        NSAccessibility.announce(results[selection].title)
    }

    /// Makes the choices searchable by pinyin and initials.
    func readTexts() async {
        let titles = choices.map(\.title)
        texts = await Task.detached { titles.map(SearchText.init) }.value
        if !query.isEmpty { update() }
    }

    private func update() {
        let previous = selected?.id
        results = matches()
        // While the user types, the best match is the one they mean.
        selection = query.isEmpty ? results.firstIndex { $0.id == previous } ?? 0 : 0
    }

    private func matches() -> [Choice] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return choices }
        let characters = SearchText.query(query)
        let ranked = choices.compactMap { choice -> (choice: Choice, score: Double)? in
            if let text = texts?[choice.id], let score = Matcher.score(characters, in: text) { return (choice, score) }
            // Also finds punctuation, which the matcher ignores.
            return choice.title.localizedStandardContains(query) ? (choice, 0) : nil
        }
        return ranked.sorted { ($1.score, $0.choice.id) < ($0.score, $1.choice.id) }.map(\.choice)
    }
}

private struct ChoiceList: View {
    private static let rowHeight: CGFloat = 34
    private static let visibleRows = 8

    @Bindable var prompt: ChoosePrompt

    var body: some View {
        VStack(spacing: 8) {
            PanelTextField(text: $prompt.query, placeholder: tr("Filter"), fontSize: 15) { key in
                switch key {
                case .up: prompt.handle(.up)
                case .down: prompt.handle(.down)
                case .submit: prompt.handle(.submit)
                case .close: prompt.cancel()
                }
            }
            .promptField()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(prompt.results.enumerated()), id: \.element.id) { index, choice in
                            ChoiceRow(
                                title: choice.title, isSelected: index == prompt.selection,
                                isChecked: prompt.allowsMultiple ? prompt.checked.contains(choice.id) : nil,
                            ) { prompt.pick(choice) }
                                .frame(height: Self.rowHeight)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .overlay {
                    if prompt.results.isEmpty { Text(tr("Nothing found")).foregroundStyle(.secondary) }
                }
                // The panel keeps its size while the list is filtered.
                .frame(height: CGFloat(min(prompt.choices.count, Self.visibleRows)) * Self.rowHeight)
                .onAppear { proxy.scrollTo(prompt.selected?.id) }
                .onChange(of: prompt.selected?.id) { proxy.scrollTo(prompt.selected?.id) }
            }
        }
        .task { await prompt.readTexts() }
    }
}

private struct ChoiceRow: View {
    let title: String
    let isSelected: Bool
    /// Nil when only one can be chosen.
    let isChecked: Bool?
    let pick: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 10) {
                if let isChecked {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                Text(verbatim: title)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .background(
                isSelected ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.primary.opacity(isHovered ? 0.06 : 0)),
                in: .rect(cornerRadius: 10),
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityAddTraits(isSelected || isChecked == true ? .isSelected : [])
    }
}
