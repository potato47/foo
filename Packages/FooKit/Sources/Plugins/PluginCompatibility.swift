import FooCore

/// Why a plugin that the user has turned on cannot run at the moment.
nonisolated enum PluginObstacle: Equatable {
    /// It was made for a version of Foo that comes after this one.
    case needsFoo(PluginVersion)
    /// Foo has changed too much since the version that it was made for.
    case madeForFoo(PluginVersion, current: PluginVersion)
    case missing(String)
    case off(String)
    case version(String, needed: PluginVersion, found: PluginVersion?)
    /// The other plugin has an obstacle itself.
    case blocked(String)

    @MainActor var explanation: String {
        switch self {
        case let .needsFoo(version): tr("It needs Foo \(version.description) or later.")
        case let .madeForFoo(version, current):
            tr("It was made for Foo \(version.description) and does not work with Foo \(current.description).")
        case let .missing(name): tr("It needs the plugin “\(name)”, which is not installed.")
        case let .off(name): tr("It needs the plugin “\(name)”, which is off.")
        case let .version(name, needed, found?):
            tr("It needs “\(name)” \(needed.description), but \(found.description) is installed.")
        case let .version(name, needed, nil):
            tr("It needs “\(name)” \(needed.description), but the installed one has no version.")
        case let .blocked(name): tr("It needs the plugin “\(name)”, which cannot run.")
        }
    }
}

nonisolated enum PluginCompatibility {
    /// Plugins made for an earlier version of Foo no longer work. Raise this when
    /// `plugin.json`, the module `foo`, the channel or the pages change in a way
    /// that breaks plugins, and only then: their authors cannot know in advance
    /// which version of Foo will do it.
    static let oldest = PluginVersion("0.6.0")!

    /// What is wrong with Foo itself. Nil also when the plugin does not say what it was made for.
    static func obstacle(
        requiring version: PluginVersion?, foo: PluginVersion, oldest: PluginVersion = oldest,
    ) -> PluginObstacle? {
        guard let version else { return nil }
        if version > foo { return .needsFoo(version) }
        if version < oldest { return .madeForFoo(version, current: foo) }
        return nil
    }

    /// The obstacles of the plugins that are on, by id. A dependency that only
    /// crashes is none: it starts again, and requests wait for it.
    static func obstacles(
        among installed: [PluginManifest], on: Set<String>, foo: PluginVersion, oldest: PluginVersion = oldest,
    ) -> [String: PluginObstacle] {
        let plugins = Dictionary(installed.map { ($0.id, $0) }) { first, _ in first }
        var found: [String: PluginObstacle] = [:]
        for (id, plugin) in plugins where on.contains(id) {
            found[id] = obstacle(requiring: plugin.foo, foo: foo, oldest: oldest)
                ?? plugin.dependencies.sorted { $0.key < $1.key }.lazy.compactMap { id, needed in
                    guard let other = plugins[id] else { return .missing(id) }
                    guard other.version?.satisfies(needed) == true else {
                        return .version(other.name, needed: needed, found: other.version)
                    }
                    return on.contains(id) ? nil : .off(other.name)
                }.first
        }
        // Passes each obstacle on. Plugins that need each other are fine.
        var isDone = false
        while !isDone {
            isDone = true
            for (id, plugin) in plugins where on.contains(id) && found[id] == nil {
                guard let other = plugin.dependencies.keys.sorted().first(where: { found[$0] != nil }) else { continue }
                found[id] = .blocked(plugins[other]?.name ?? other)
                isDone = false
            }
        }
        return found
    }
}
