import AppKit
import Bun
import FooCore
import FooProtocol
import FooUI
import SwiftUI

struct PluginsSettings: View {
    let store: PluginStore
    @State private var isConfirming = false
    /// The plugin that the user is about to turn on. Kept until the next one,
    /// because the question shows its name while it fades out.
    @State private var candidate: InstalledPlugin?

    var body: some View {
        Form {
            Section {
                ForEach(store.installed) { plugin in
                    PluginRow(plugin: plugin, store: store) {
                        candidate = plugin
                        isConfirming = true
                    }
                }
                if store.installed.isEmpty {
                    Text(tr("There are no plugins in the folder.")).foregroundStyle(.secondary)
                }
            } footer: {
                Text(tr(
                    "A plugin is a folder with a plugin.json. Its program does not get the permissions of Foo.",
                ))
                .foregroundStyle(.secondary)
            }
            // Plugins wait for it. A problem is shown with each of them.
            if case .downloading = store.bun.state, store.enabled.contains(where: \.manifest.usesBun) {
                Section { BunStatus(bun: store.bun) }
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
            Text(verbatim: question(plugin.manifest))
        }
    }

    /// Everything that the user agrees to.
    private func question(_ manifest: PluginManifest?) -> String {
        guard let manifest else { return "" }
        var effects = [tr("It runs “\(manifest.command.joined(separator: " "))” in the background, as you.")]
        if manifest.usesBun, store.bun.state != .ready {
            effects.append(tr("It needs Bun, which Foo downloads from GitHub (\(store.bun.size))."))
        }
        effects += manifest.permissions.sorted().map(\.permissionEffect)
        return (effects.map { "• \($0)" } + ["", tr("Turn on only plugins that you trust.")]).joined(separator: "\n")
    }
}

extension PluginStore {
    /// What a plugin waits for before it can start.
    func download(for manifest: PluginManifest) -> String? {
        guard manifest.usesBun, case .downloading = bun.state else { return nil }
        return tr("Foo is downloading Bun.")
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
                        Text(verbatim: version.description).font(.callout).foregroundStyle(.secondary)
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

    private var isEnabled: Binding<Bool> {
        Binding { plugin.manifest.map { store.on.contains($0.id) } ?? false } set: { isOn in
            if isOn { turnOn() } else { store.change(plugin, isEnabled: false) }
        }
    }

    @ViewBuilder private var status: some View {
        if let problem = plugin.problem {
            Text(verbatim: problem).foregroundStyle(plugin.needsNewerFoo ? .orange : .red)
        } else if let obstacle = plugin.manifest.flatMap({ store.obstacles[$0.id] }) {
            Text(verbatim: obstacle.explanation).foregroundStyle(.orange)
        } else {
            switch active?.service.state {
            case .running: Text(tr("Running")).foregroundStyle(.green)
            case .starting: Text(verbatim: active?.service.crash ?? plugin.manifest
                    .flatMap(store.download) ?? tr("Starting…")).foregroundStyle(.secondary)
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
            Button(tr("Restart"), systemImage: "arrow.clockwise") { Task { await active.service.restart() } }
            Button(tr("Show Log"), systemImage: "doc.text", action: active.storage.showLog)
            Divider()
        }
        Button(tr("Show in Finder"), systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([plugin.folder])
        }
    }
}
