import FooCore

/// The commands of the app itself.
final class ShellModule: FooModule {
    static let panelCommand = "app.panel"

    let id = "app"
    let commands: [FooCommand]

    init(togglePanel: @escaping @MainActor () -> Void) {
        commands = [
            FooCommand(
                id: Self.panelCommand, title: tr("Show Panel"), symbol: "menubar.arrow.down.rectangle",
                hotKey: HotKey(settingText: "opt+cmd+2"), action: togglePanel,
            ),
        ]
    }
}
