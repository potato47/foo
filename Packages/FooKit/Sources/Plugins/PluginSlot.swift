import FooCore

/// A place in Foo that plugins can fill, such as windows.
///
/// The store decides which plugins are on. A slot only shows what they declare,
/// so adding one changes neither the store nor the other slots.
protocol PluginSlot: AnyObject {
    /// Runs after plugins have come or gone, or have changed what they offer.
    /// Everything of a plugin that is not in the list has to end.
    func update(_ plugins: [ActivePlugin])
    /// Reads the files of the plugin again, because its author has changed them.
    func reload(_ plugin: ActivePlugin)
    /// What the user can open or run.
    func commands(of plugin: ActivePlugin) -> [FooCommand]
    /// Before Foo quits.
    func stop() async
}

extension PluginSlot {
    func reload(_: ActivePlugin) {}
    func stop() async {}
}

/// A slot that shows views.
protocol PluginViewSlot: PluginSlot {
    func hosts(_ view: PluginManifest.View) -> Bool
    func isOpen(_ id: PluginViewID) -> Bool
    /// Opens the view, or brings it to the front.
    func show(_ view: PluginManifest.View, of plugin: ActivePlugin)
}

extension PluginViewSlot {
    func commands(of plugin: ActivePlugin) -> [FooCommand] {
        plugin.manifest.views.filter(hosts).map { view in
            let id = PluginViewID(plugin: plugin.id, view: view.id)
            return FooCommand(
                id: id.name, title: view.title, fullTitle: { plugin.manifest.fullTitle(view.title) },
                symbol: view.symbol, hasOpenWindow: { [weak self] in self?.isOpen(id) == true },
            ) { [weak self] in self?.show(view, of: plugin) }
        }
    }
}

/// Names one view of one plugin, also in settings.
struct PluginViewID: Hashable {
    let plugin: String
    let view: String

    /// Both parts can contain dots, but no slash.
    var name: String {
        "plugin.\(plugin)/view/\(view)"
    }
}

extension PluginManifest {
    /// The title where nothing else names the plugin.
    func fullTitle(_ title: String) -> String {
        title == name ? title : "\(name) › \(title)"
    }
}
