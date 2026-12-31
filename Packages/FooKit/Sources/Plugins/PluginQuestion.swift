import Bun
import FooCore
import FooProtocol
import SwiftUI

/// What the user agrees to before a program starts, or other files run.
struct PluginQuestion: Identifiable {
    enum Kind {
        case turnOn, update, reinstall
    }

    struct Entry: Identifiable {
        let manifest: PluginManifest
        /// Where it comes from, for the user.
        let place: String
        /// The version that goes.
        let replaced: PluginVersion?
        /// Whether it runs afterwards.
        let isOn: Bool
        /// Whether the user has not agreed to its program and permissions yet.
        let isNew: Bool

        var id: String {
            manifest.id
        }
    }

    let id = UUID()
    let kind: Kind
    let entries: [Entry]
    /// What does not work afterwards, and why.
    let warnings: [String]
    fileprivate let plan: MarketPlan?
}

extension PluginMarket {
    /// Together with everything that it needs and that is off.
    func turningOn(_ id: String) -> PluginQuestion {
        let planner = planner, manifests = planner.missing(toRun: id)
        let obstacles = PluginCompatibility.obstacles(
            among: planner.installed, on: planner.on.union(manifests.map(\.id)), foo: store.foo,
        )
        return PluginQuestion(
            kind: .turnOn,
            entries: manifests.map {
                .init(manifest: $0, place: place(of: $0.id), replaced: nil, isOn: true, isNew: true)
            },
            warnings: warnings(obstacles.filter { obstacle in manifests.contains { $0.id == obstacle.key } }),
            plan: nil,
        )
    }

    func updating(_ ids: [String]) throws -> PluginQuestion {
        try question(.update, planner.update(ids))
    }

    func updatingAll() throws -> PluginQuestion {
        try question(.update, planner.updateAll())
    }

    func reinstalling(_ id: String) throws -> PluginQuestion {
        try question(.reinstall, planner.reinstall(id))
    }

    private func question(_ kind: PluginQuestion.Kind, _ plan: MarketPlan) -> PluginQuestion {
        let steps = plan.steps.map { step in
            let isNeeded = plan.needed.contains(step.id)
            return PluginQuestion.Entry(
                manifest: step.manifest, place: sources[step.source].map(sources.name) ?? step.source,
                replaced: store.origin(of: step.id)?.version, isOn: isNeeded || store.on.contains(step.id),
                isNew: isNeeded || !store.hasAgreed(to: step.manifest),
            )
        }
        // They are here already, but off.
        let others = store.installed.compactMap(\.manifest).filter { manifest in
            plan.needed.contains(manifest.id) && !plan.steps.contains { $0.id == manifest.id }
        }.map {
            PluginQuestion.Entry(manifest: $0, place: place(of: $0.id), replaced: nil, isOn: true, isNew: true)
        }
        return PluginQuestion(kind: kind, entries: steps + others, warnings: warnings(plan.stopped), plan: plan)
    }

    private func warnings(_ obstacles: [String: PluginObstacle]) -> [String] {
        obstacles.sorted { $0.key < $1.key }.map { id, obstacle in
            tr("“\(store.manifest(id)?.name ?? id)” will not run. \(obstacle.explanation)")
        }
    }

    /// A folder shows its path.
    private func place(of id: String) -> String {
        if let origin = store.origin(of: id) { return place(of: origin) }
        let folder = store.installed.first { $0.manifest?.id == id }?.folder.resolvingSymlinksInPath().path ?? ""
        return (folder as NSString).abbreviatingWithTildeInPath
    }

    /// The user has said yes.
    func perform(_ question: PluginQuestion) async throws {
        let agreed = question.entries.filter(\.isOn).map(\.manifest)
        if let plan = question.plan {
            try await installer.perform(plan, approving: agreed)
        } else {
            try store.enable(agreed)
        }
    }
}

// MARK: - Sheet

struct PluginQuestionView: View {
    let question: PluginQuestion
    let bun: BunRuntime
    let agree: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach(question.entries, content: row)
                } header: {
                    Text(verbatim: title).font(.headline)
                } footer: {
                    if question.entries.contains(where: { $0.isOn && $0.isNew }) {
                        Text(tr("Turn on only plugins that you trust.")).foregroundStyle(.secondary)
                    }
                }
                if !question.warnings.isEmpty {
                    Section {
                        ForEach(question.warnings, id: \.self) { warning in
                            Label { Text(verbatim: warning) } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(button) {
                    dismiss()
                    agree()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480)
        .frame(minHeight: 260, maxHeight: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var title: String {
        let first = question.entries.first
        let name = first?.manifest.name ?? ""
        return switch question.kind {
        case .turnOn: tr("Turn on “\(name)”?")
        case .reinstall: tr("Install “\(name)” again?")
        case .update:
            question.entries.count == 1 ? tr("Update “\(name)” to \(first?.manifest.version?.description ?? "")?")
                : tr("Update \(question.entries.count) plugins?")
        }
    }

    private var button: String {
        switch question.kind {
        case .turnOn: tr("Turn On")
        case .update: tr("Update")
        case .reinstall: tr("Install Again")
        }
    }

    private func row(_ entry: PluginQuestion.Entry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PluginSymbol(manifest: entry.manifest)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: entry.manifest.name)
                    Text(verbatim: versions(entry)).font(.callout).foregroundStyle(.secondary)
                }
                Text(tr("From \(entry.place)")).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                if entry.isOn, entry.isNew {
                    ForEach(effects(entry.manifest), id: \.self) { effect in
                        Text(verbatim: "• \(effect)").font(.callout)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func versions(_ entry: PluginQuestion.Entry) -> String {
        let new = entry.manifest.version?.description
        let old = entry.replaced.flatMap { $0 == entry.manifest.version ? nil : $0.description }
        return [old, new].compactMap(\.self).joined(separator: " → ")
    }

    /// Everything that the user agrees to.
    private func effects(_ manifest: PluginManifest) -> [String] {
        var effects = [tr("It runs “\(manifest.command.joined(separator: " "))” in the background, as you.")]
        if manifest.usesBun, bun.state != .ready {
            effects.append(tr("It needs Bun, which Foo downloads from GitHub (\(bun.size))."))
        }
        return effects + manifest.permissions.sorted().map(\.permissionEffect)
    }
}

struct PluginSymbol: View {
    let manifest: PluginManifest?

    var body: some View {
        Image(systemName: manifest?.symbol ?? "puzzlepiece.extension")
            .font(.title2)
            .foregroundStyle(.tint)
            .frame(width: 30)
            .accessibilityHidden(true)
    }
}
