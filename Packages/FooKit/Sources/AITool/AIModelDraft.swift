import FooCore
import FooProtocol
import SwiftUI

/// A model of an own server while the user writes what it can do.
struct AIModelDraft: Identifiable {
    /// From the least to the most, without “off”.
    static let levels = ["minimal", "low", "medium", "high", "xhigh", "max"]

    let id = UUID()
    /// What the server calls it.
    var identifier = ""
    var name = ""
    var readsImages = false
    var thinks = false
    /// What most servers know.
    var levels: Set<String> = ["minimal", "low", "medium", "high"]
    var alwaysThinks = false
    var contextWindow = ""
    var maxTokens = ""
    var inputPrice = ""
    var outputPrice = ""
    var cachePrice = ""

    init() {}

    init(_ model: AIEndpoint.Model) {
        identifier = model.id
        name = model.name ?? ""
        readsImages = model.readsImages
        if let reasoning = model.reasoning {
            thinks = true
            levels = Set(reasoning).intersection(Self.levels)
            alwaysThinks = !reasoning.contains("off")
        }
        contextWindow = model.contextWindow.map(String.init) ?? ""
        maxTokens = model.maxTokens.map(String.init) ?? ""
        inputPrice = Self.text(model.price?.input)
        outputPrice = Self.text(model.price?.output)
        cachePrice = Self.text(model.price?.cacheRead)
    }

    /// Nil while something is missing or wrong.
    var model: AIEndpoint.Model? {
        let identifier = Self.trimmed(identifier), name = Self.trimmed(name)
        let numbers = [contextWindow, maxTokens], prices = [inputPrice, outputPrice, cachePrice]
        guard !identifier.isEmpty, !thinks || !levels.isEmpty,
              numbers.allSatisfy({ Self.trimmed($0).isEmpty || Self.tokens($0) != nil }),
              prices.allSatisfy({ Self.trimmed($0).isEmpty || Self.price($0) != nil }) else { return nil }
        var price: AIEndpoint.Model.Price?
        if !prices.allSatisfy({ Self.trimmed($0).isEmpty }) {
            // One without the other would make every sum wrong.
            guard let input = Self.price(inputPrice), let output = Self.price(outputPrice) else { return nil }
            price = .init(input: input, output: output, cacheRead: Self.price(cachePrice))
        }
        return .init(
            id: identifier, name: name.isEmpty ? nil : name, readsImages: readsImages,
            reasoning: thinks ? (alwaysThinks ? [] : ["off"]) + Self.levels.filter(levels.contains) : nil,
            contextWindow: Self.tokens(contextWindow), maxTokens: Self.tokens(maxTokens), price: price,
        )
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokens(_ text: String) -> Int? {
        // People also write 128,000.
        Int(text.filter { !$0.isWhitespace && $0 != "," && $0 != "，" }).flatMap { $0 > 0 ? $0 : nil }
    }

    private static func price(_ text: String) -> Double? {
        Double(trimmed(text)).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    private static func text(_ price: Double?) -> String {
        price?.formatted(.number.grouping(.never).precision(.fractionLength(0 ... 6))
            .locale(Locale(identifier: "en_US_POSIX"))) ?? ""
    }
}

/// What a model can do, below its name.
struct AIModelDraftEditor: View {
    @Binding var draft: AIModelDraft
    /// Nil for the only one.
    let remove: (() -> Void)?
    @State private var isExpanded: Bool

    init(draft: Binding<AIModelDraft>, isExpanded: Bool, remove: (() -> Void)?) {
        _draft = draft
        _isExpanded = State(initialValue: isExpanded)
        self.remove = remove
    }

    var body: some View {
        HStack {
            // A disclosure group would leave no space between its rows, and only its arrow could be clicked.
            Button { isExpanded.toggle() } label: {
                HStack {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(verbatim: draft.identifier.isEmpty ? tr("New Model") : draft.identifier)
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? tr("Expanded") : tr("Collapsed"))
            if let remove {
                Button(tr("Remove"), systemImage: "trash", action: remove).labelStyle(.iconOnly).help(tr("Remove"))
            }
        }
        if isExpanded {
            TextField(tr("Identifier"), text: $draft.identifier, prompt: Text(verbatim: "qwen3"))
            TextField(tr("Name"), text: $draft.name, prompt: optional)
            Toggle(tr("Can read images"), isOn: $draft.readsImages)
            Toggle(tr("Can think"), isOn: $draft.thinks)
            if draft.thinks {
                LabeledContent(tr("Levels of thinking")) {
                    HStack(spacing: 4) {
                        ForEach(AIModelDraft.levels, id: \.self) { level in
                            Toggle(isOn: isOn(level)) { Text(verbatim: level) }
                        }
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                }
                Toggle(tr("Always thinks"), isOn: $draft.alwaysThinks)
            }
            TextField(tr("Context window"), text: $draft.contextWindow, prompt: optional)
            TextField(tr("Longest answer"), text: $draft.maxTokens, prompt: optional)
            TextField(tr("Price of the input"), text: $draft.inputPrice, prompt: optional)
            TextField(tr("Price of the output"), text: $draft.outputPrice, prompt: optional)
            TextField(tr("Price from the cache"), text: $draft.cachePrice, prompt: optional)
        }
    }

    private var optional: Text {
        Text(tr("Optional"))
    }

    private func isOn(_ level: String) -> Binding<Bool> {
        Binding { draft.levels.contains(level) } set: { isOn in
            if isOn { draft.levels.insert(level) } else { draft.levels.remove(level) }
        }
    }
}
