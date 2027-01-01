import FooCore
import FooProtocol
import FooUI
import SwiftUI

extension AIModel {
    /// The values of `reasoning`, as a caller writes them.
    var thinking: String {
        let levels = reasoning.filter { $0 != "off" }
        guard let first = levels.first, let last = levels.last else { return tr("No") }
        return first == last ? first : "\(first) – \(last)"
    }

    var alwaysThinks: Bool {
        !reasoning.contains("off")
    }

    static func price(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(0 ... 3))
            .locale(Localization.shared.locale))
    }
}

/// What the default model can do, in the page itself.
struct AIModelDetails: View {
    let model: AIModel

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 12) {
            GridRow {
                fact(tr("Context window"), model.contextWindow.map(AIModel.format(tokens:)))
                fact(tr("Longest answer"), model.maxTokens.map(AIModel.format(tokens:)))
                fact(tr("Images"), model.readsImages ? tr("Yes") : tr("No"))
            }
            GridRow {
                fact(
                    tr("Thinking"), model.thinking,
                    note: model.alwaysThinks ? tr("Cannot be turned off") : nil,
                )
                fact(
                    tr("Price per million tokens"),
                    model.cost.map { "\(AIModel.price($0.input)) / \(AIModel.price($0.output))" },
                    note: model.cost == nil ? nil : tr("Input / output"),
                )
                fact(
                    tr("From the cache"), model.cost.map { AIModel.price($0.cacheRead) },
                    note: model.cacheLifetime.flatMap(lifetime),
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func fact(_ title: String, _ value: String?, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value ?? tr("Unknown")).foregroundStyle(value == nil ? .secondary : .primary)
            if let note { Text(verbatim: note).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func lifetime(_ lifetime: AIModel.CacheLifetime) -> String? {
        let times = [lifetime.short, lifetime.long].compactMap(\.self).map {
            Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)
                .locale(Localization.shared.locale))
        }
        return times.isEmpty ? nil : tr("Kept for \(times.joined(separator: " / "))")
    }
}

/// All models side by side, to choose the default one.
struct AIModelBrowser: View {
    let models: [AIModel]
    let choose: (AIModel) -> Void
    @State private var selection: AIModel.ID?
    @State private var search = ""
    @State private var order = [KeyPathComparator(\AIModel.name, comparator: .localizedStandard)]
    @Environment(\.dismiss) private var dismiss

    init(models: [AIModel], current: AIModel.ID, choose: @escaping (AIModel) -> Void) {
        self.models = models
        self.choose = choose
        _selection = State(initialValue: current)
    }

    private var matches: [AIModel] {
        let words = search.split(separator: " ")
        return models.filter { model in
            words.allSatisfy { "\(model.id) \(model.name) \(model.provider)".localizedStandardContains($0) }
        }
        .sorted(using: order)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("Models")).font(.headline)
                Spacer()
                TextField(tr("Search"), text: $search).textFieldStyle(.roundedBorder).frame(width: 220)
            }
            .padding(16)
            ScrollViewReader { proxy in
                Table(matches, selection: $selection, sortOrder: $order) {
                    TableColumn(tr("Model"), sortUsing: KeyPathComparator(
                        \.name,
                        comparator: .localizedStandard,
                    )) { model in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: model.name)
                            Text(verbatim: model.id).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .help(model.id)
                    }
                    .width(min: 150, ideal: 185)
                    TableColumn(tr("Context"), sortUsing: KeyPathComparator(\.contextWindow)) {
                        number($0.contextWindow)
                    }
                    .width(min: 40, ideal: 46)
                    TableColumn(tr("Longest answer"), sortUsing: KeyPathComparator(\.maxTokens)) { number($0.maxTokens)
                    }
                    .width(min: 50, ideal: 54)
                    TableColumn(tr("Thinking")) { Text(verbatim: $0.thinking) }
                        .width(min: 80, ideal: 100)
                    TableColumn(tr("Images")) { Text($0.readsImages ? tr("Yes") : tr("No")) }
                        .width(min: 34, ideal: 38)
                    TableColumn(tr("Input price"), sortUsing: KeyPathComparator(\.cost?.input)) { price($0.cost?.input)
                    }
                    .width(min: 42, ideal: 46)
                    TableColumn(tr("Output price"), sortUsing: KeyPathComparator(\.cost?.output)) {
                        price($0.cost?.output)
                    }
                    .width(min: 42, ideal: 46)
                    TableColumn(tr("Cache price"), sortUsing: KeyPathComparator(\.cost?.cacheRead)) {
                        price($0.cost?.cacheRead)
                    }
                    .width(min: 42, ideal: 46)
                }
                .contextMenu(forSelectionType: AIModel.ID.self) { _ in } primaryAction: { _ in chooseSelection() }
                .task {
                    // The table has no rows yet when it appears.
                    try? await Task.sleep(for: .milliseconds(50))
                    // An optional would count as another identifier than that of the row.
                    if let selection { proxy.scrollTo(selection, anchor: .center) }
                }
            }
            Divider()
            HStack {
                Text(tr("Prices are in US dollars for a million tokens.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Use as Default"), action: chooseSelection).keyboardShortcut(.defaultAction)
                    .disabled(!matches.contains { $0.id == selection })
            }
            .padding(16)
        }
        .frame(width: 760, height: 520)
    }

    private func number(_ tokens: Int?) -> some View {
        Text(verbatim: tokens.map(AIModel.format(tokens:)) ?? "—").monospacedDigit()
    }

    private func price(_ dollars: Double?) -> some View {
        Text(verbatim: dollars.map(AIModel.price) ?? "—").monospacedDigit()
    }

    private func chooseSelection() {
        guard let model = matches.first(where: { $0.id == selection }) else { return }
        choose(model)
        dismiss()
    }
}

/// What the requests have used. The rate of the cache shows whether an agent sends its conversations well.
struct AIUsageSection: View {
    let usage: AIUsage

    var body: some View {
        let totals = usage.totals()
        SettingsSection(
            tr("Last 30 Days"),
            footer: tr("Input includes the cache. The cost is an estimate, and cancelled requests are missing."),
        ) {
            if totals.isEmpty {
                Text(tr("No requests yet"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text(tr("Model")).gridColumnAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Text(tr("Requests"))
                        Text(tr("Input"))
                        Text(tr("Output"))
                        Text(tr("Cache hits"))
                        Text(tr("Cost"))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    ForEach(totals, id: \.model) { row($0.model, $0.total) }
                    if totals.count > 1 {
                        Divider()
                        row(tr("Total"), totals.reduce(into: .init()) { $0 += $1.total }).fontWeight(.medium)
                    }
                }
                .monospacedDigit()
                .padding(.vertical, 4)
                SettingsRow {
                    Text(tr("Only numbers are kept, and only on this Mac."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } control: {
                    Button(tr("Clear")) { usage.clear() }
                }
            }
        }
    }

    private func row(_ name: String, _ total: AIUsage.Total) -> some View {
        GridRow {
            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading).help(name)
            Text(verbatim: total.requests.formatted())
            Text(verbatim: AIModel.format(
                tokens: total.tokens.input + total.tokens.cacheRead + total.tokens.cacheWrite,
            ))
            Text(verbatim: AIModel.format(tokens: total.tokens.output))
            Text(verbatim: total.cacheHitRate?.formatted(.percent.precision(.fractionLength(0))) ?? "—")
            Text(verbatim: AIModel.price(total.cost))
        }
    }
}
