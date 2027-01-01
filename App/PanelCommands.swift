import FooCore
import FooUI
import Launcher
import Plugins
import SwiftUI

/// The commands that the user has chosen, from tools and plugins alike.
struct PanelCommands: View {
    private static let columns = 4
    private nonisolated static let space = "commands"
    /// They have a place of their own in the panel, or only open it.
    private static let excluded: Set = [
        LauncherModule.showCommand, PluginsModule.manageCommand, ShellModule.panelCommand,
    ]

    /// A command that follows the pointer.
    private struct Drag {
        let id: String
        /// From the pointer to the center of the command.
        let offset: CGSize
        /// The places in the grid, which stay while the commands change theirs.
        let places: [CGRect]
        var center: CGPoint
        var isDropped = false
    }

    @Environment(CommandRegistry.self) private var registry
    @State private var settings = SettingsStore.shared
    @State private var isEditing = false
    /// The command whose options replace the grid.
    @State private var chosen: String?
    @State private var drag: Drag?
    /// Also ends when the system cancels the gesture.
    @GestureState private var isDragging = false
    @State private var frames: [String: CGRect] = [:]

    var body: some View {
        // Something else may have run the command in the meantime.
        if let chosen, let command = registry.command(chosen), let options = options(for: chosen) {
            PanelCard {
                Button { self.chosen = nil } label: {
                    Label(command.panelTitle, systemImage: "chevron.backward")
                        .font(.headline)
                        .contentShape(.rect)
                }
                .buttonStyle(PanelButtonStyle())
                .accessibilityHint(tr("Back"))
                options.content
            }
        } else {
            PanelCard {
                header
                grid
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(tr("Favorites"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Group {
                if isEditing, settings[.panelCommands] != PanelLayout() {
                    Button(tr("Restore Defaults")) { settings[.panelCommands] = PanelLayout() }
                }
                Button(isEditing ? tr("Done") : tr("Edit")) { isEditing.toggle() }
            }
            .font(.caption)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Commands

    private var grid: some View {
        let commands = commands
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: Self.columns),
            spacing: 12,
        ) {
            ForEach(commands) { command in
                if isEditing { editable(command) } else { button(command) }
            }
            // Only to edit if it would need a row for itself.
            if isEditing || commands.isEmpty || commands.count % Self.columns != 0 { addButton(commands) }
        }
        .animation(.snappy(duration: 0.2), value: commands.map(\.id))
        .overlay(alignment: .topLeading) { lifted }
        .coordinateSpace(.named(Self.space))
        // On the grid, because the command under the pointer changes its place.
        .gesture(reordering, isEnabled: isEditing)
        .onChange(of: isDragging) { if !isDragging { drop() } }
    }

    private func button(_ command: FooCommand) -> some View {
        Button {
            if options(for: command.id)?.opensFirst == true { chosen = command.id } else { registry.run(command.id) }
        } label: {
            PanelButtonLabel(command.panelTitle, symbol: command.symbol)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(!command.isAvailable)
        .opacity(command.isAvailable ? 1 : 0.4)
        .help([command.fullTitle, registry.hotKey(for: command)?.displayText].compactMap(\.self)
            .joined(separator: "  "))
        .accessibilityLabel(command.fullTitle)
        .contextMenu {
            if options(for: command.id) != nil {
                Button(tr("Options…"), systemImage: "slider.horizontal.3") { chosen = command.id }
                Divider()
            }
            arrangement(of: command)
        }
    }

    private func editable(_ command: FooCommand) -> some View {
        PanelButtonLabel(command.panelTitle, symbol: command.symbol)
            .overlay(alignment: .top) {
                Button { change { $0.remove(command.id, defaults: $1) } } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .gray)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .offset(x: 19, y: -4)
                .accessibilityLabel(tr("Remove “\(command.fullTitle)”"))
            }
            // Its place stays free while it follows the pointer.
            .opacity(drag?.id == command.id ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[command.id] = $0 }
            .contextMenu { arrangement(of: command) }
            .help(command.fullTitle)
    }

    /// Not with drag and drop of the system: that carries an image, which loses the
    /// look of the glass.
    private var reordering: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let commands = commands
                if drag == nil || drag?.isDropped == true {
                    let places = commands.compactMap { frames[$0.id] }
                    guard places.count == commands.count,
                          let index = places.firstIndex(where: { $0.contains(value.startLocation) }) else { return }
                    let offset = CGSize(
                        width: places[index].midX - value.startLocation.x,
                        height: places[index].midY - value.startLocation.y,
                    )
                    drag = Drag(id: commands[index].id, offset: offset, places: places, center: .zero)
                }
                guard let drag else { return }
                self.drag?.center = CGPoint(
                    x: value.location.x + drag.offset.width, y: value.location.y + drag.offset.height,
                )
                if let index = drag.places.firstIndex(where: { $0.contains(value.location) }), index < commands.count {
                    change { $0.move(drag.id, to: commands[index].id, defaults: $1) }
                }
            }
    }

    private func drop() {
        guard let drag else { return }
        self.drag?.isDropped = true
        withAnimation(.snappy(duration: 0.2)) {
            if let index = commands.firstIndex(where: { $0.id == drag.id }), index < drag.places.count {
                self.drag?.center = CGPoint(x: drag.places[index].midX, y: drag.places[index].midY)
            }
        } completion: {
            // The next one may already be on its way.
            if self.drag?.isDropped == true { self.drag = nil }
        }
    }

    @ViewBuilder private var lifted: some View {
        if let drag, let command = registry.command(drag.id), let size = drag.places.first?.size {
            PanelButtonLabel(command.panelTitle, symbol: command.symbol)
                .frame(width: size.width, height: size.height)
                .scaleEffect(drag.isDropped ? 1 : 1.1)
                .position(drag.center)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The same without dragging.
    @ViewBuilder private func arrangement(of command: FooCommand) -> some View {
        let ids = commands.map(\.id), index = ids.firstIndex(of: command.id) ?? 0
        if index > 0 {
            Button(tr("Move Forward"), systemImage: "arrow.left") {
                change { $0.move(command.id, to: ids[index - 1], defaults: $1) }
            }
        }
        if index + 1 < ids.count {
            Button(tr("Move Back"), systemImage: "arrow.right") {
                change { $0.move(command.id, to: ids[index + 1], defaults: $1) }
            }
        }
        Button(tr("Remove from Panel"), systemImage: "minus.circle") {
            change { $0.remove(command.id, defaults: $1) }
        }
    }

    private func addButton(_ shown: [FooCommand]) -> some View {
        let shown = Set(shown.map(\.id))
        return Menu {
            ForEach(registry.modules.indices, id: \.self) { index in
                let module = registry.modules[index]
                let commands = module.commands.filter { isOffered($0) && !shown.contains($0.id) }
                if !commands.isEmpty {
                    Section(module.settingsPane?.title ?? tr("General")) {
                        ForEach(commands) { command in
                            Button(command.fullTitle, systemImage: command.symbol) {
                                change { $0.add(command.id, defaults: $1) }
                            }
                        }
                    }
                }
            }
        } label: {
            PanelButtonLabel(tr("Add"), symbol: "plus")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .accessibilityLabel(tr("Add a Command"))
    }

    // MARK: Layout

    private var commands: [FooCommand] {
        let offered = registry.commands.filter(isOffered)
        return settings[.panelCommands].ids(defaults: defaults(in: offered)).compactMap { id in
            offered.first { $0.id == id }
        }
    }

    private func isOffered(_ command: FooCommand) -> Bool {
        command.isLasting && !Self.excluded.contains(command.id)
    }

    private func defaults(in commands: [FooCommand]) -> [String] {
        commands.filter(\.isInPanel).map(\.id)
    }

    private func change(_ body: (inout PanelLayout, _ defaults: [String]) -> Void) {
        var layout = settings[.panelCommands]
        body(&layout, defaults(in: registry.commands))
        settings[.panelCommands] = layout
    }

    private func options(for command: String) -> PanelOptions? {
        registry.modules.lazy.compactMap { $0.panelOptions(for: command) }.first
    }
}
