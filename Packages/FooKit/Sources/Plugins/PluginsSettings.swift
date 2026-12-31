import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI

struct PluginsSettings: View {
    let store: PluginStore
    let show: (PluginManifest.View, ActivePlugin) -> Void
    @State private var isConfirming = false
    /// The plugin that the user is about to turn on. Kept until the next one,
    /// because the question shows its name while it fades out.
    @State private var candidate: InstalledPlugin?

    var body: some View {
        Form {
            Section {
                ForEach(store.installed) { plugin in
                    PluginRow(plugin: plugin, store: store, show: show) {
                        candidate = plugin
                        isConfirming = true
                    }
                }
                if store.installed.isEmpty {
                    Text(tr("There are no plugins in the folder.")).foregroundStyle(.secondary)
                }
            } footer: {
                Text(tr(
                    "A plugin is a folder with a plugin.json. What it runs does not get the permissions of Foo.",
                ))
                .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent(tr("Folder")) {
                    Button(tr("Show in Finder")) { NSWorkspace.shared.open(store.folder) }
                    Button(tr("Reload"), action: store.reload)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: store.reload)
        .confirmationDialog(
            tr("Turn on “\(candidate?.manifest?.name ?? "")”?"), isPresented: $isConfirming, presenting: candidate,
        ) { plugin in
            Button(tr("Turn On")) { store.change(plugin, isEnabled: true) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: { plugin in
            Text(verbatim: Self.question(plugin.manifest))
        }
    }

    /// Everything that the user agrees to.
    private static func question(_ manifest: PluginManifest?) -> String {
        guard let manifest else { return "" }
        var effects: [String] = []
        if let service = manifest.service {
            effects.append(tr("It runs “\(service.command.joined(separator: " "))” in the background, as you."))
        }
        for command in manifest.commands {
            if case let .run(script) = command.action {
                effects.append(tr("The command “\(command.title)” runs “\(script)”, as you."))
            }
        }
        effects += manifest.permissions.sorted().map(\.permissionEffect)
        return (effects.map { "• \($0)" } + ["", tr("Turn on only plugins that you trust.")]).joined(separator: "\n")
    }
}

private extension PluginStore {
    func change(_ plugin: InstalledPlugin, isEnabled: Bool) {
        do { try setEnabled(isEnabled, plugin) } catch { Toast.showError(error.localizedDescription) }
    }
}

private struct PluginRow: View {
    let plugin: InstalledPlugin
    let store: PluginStore
    let show: (PluginManifest.View, ActivePlugin) -> Void
    let turnOn: () -> Void

    private var active: ActivePlugin? {
        plugin.manifest.flatMap { store.active[$0.id] }
    }

    var body: some View {
        if plugin.manifest == nil {
            row
        } else {
            // The label contains the whole row. Assistive apps cannot press a switch
            // that is placed next to it.
            Toggle(isOn: isEnabled) { row }
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            Image(systemName: plugin.manifest?.symbol ?? "puzzlepiece.extension")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: plugin.manifest?.name ?? plugin.id)
                    if let version = plugin.manifest?.version {
                        Text(verbatim: version).font(.callout).foregroundStyle(.secondary)
                    }
                }
                status.font(.callout)
                if let permissions = plugin.manifest?.permissions, !permissions.isEmpty {
                    let titles = permissions.sorted().map(\.permissionTitle)
                        .formatted(.list(type: .and, width: .narrow).locale(Localization.shared.locale))
                    Text(tr("Permissions: \(titles)")).font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let active { openButton(active) }
            Menu(tr("More"), systemImage: "ellipsis", content: { actions })
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .fixedSize()
        }
        // Centers the switch, which follows the first line otherwise.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }

    @ViewBuilder private func openButton(_ plugin: ActivePlugin) -> some View {
        let views = plugin.manifest.views
        if views.count > 1 {
            Menu(tr("Open")) {
                ForEach(views) { view in
                    Button(view.title, systemImage: view.symbol) { show(view, plugin) }
                }
            }
            .fixedSize()
        } else if let view = views.first {
            Button(tr("Open")) { show(view, plugin) }
        }
    }

    private var isEnabled: Binding<Bool> {
        Binding { active != nil } set: { isOn in
            if isOn { turnOn() } else { store.change(plugin, isEnabled: false) }
        }
    }

    @ViewBuilder private var status: some View {
        if let problem = plugin.problem {
            Text(verbatim: problem).foregroundStyle(.red)
        } else {
            switch active?.service?.state {
            case nil where active != nil: Text(tr("On")).foregroundStyle(.green)
            case .running: Text(tr("Running")).foregroundStyle(.green)
            case .starting: Text(verbatim: active?.service?.crash ?? tr("Starting…")).foregroundStyle(.secondary)
            case let .failed(problem): Text(verbatim: problem).foregroundStyle(.red)
            case .stopped, nil:
                if let id = plugin.manifest?.id, store.changed.contains(id) {
                    Text(verbatim: PluginStore.changeNote).foregroundStyle(.orange)
                } else {
                    Text(tr("Off")).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let active {
            if let service = active.service {
                Button(tr("Restart"), systemImage: "arrow.clockwise") { Task { await service.restart() } }
            }
            Button(tr("Show Log"), systemImage: "doc.text", action: active.storage.showLog)
            Divider()
        }
        Button(tr("Show in Finder"), systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([plugin.folder])
        }
    }
}
