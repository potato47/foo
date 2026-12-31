import FooCore

/// What has to be copied, so that a plugin and everything that it needs is there.
struct MarketPlan {
    struct Step: Identifiable {
        let id: String
        let release: MarketCatalog.Release
        /// The manifest is one that this Foo understands.
        let manifest: PluginManifest
        let source: String
        let isUpdate: Bool
    }

    /// What the user has asked for comes first.
    let steps: [Step]
    /// The plugins that the user has to agree to again, or for the first time,
    /// because something that is on needs them.
    let needed: Set<String>
    /// The plugins that run now and would no longer do so, by their id.
    let stopped: [String: PluginObstacle]
}

/// Finds out what to install. Changes nothing.
struct MarketPlanner {
    var installed: [PluginManifest]
    /// The names in the folder of the plugins, also of those that cannot be read.
    var taken: Set<String>
    var on: Set<String>
    /// The source of each plugin that has one.
    var origins: [String: PluginOrigins.Origin]
    var catalogs: [String: MarketCatalog]
    var foo: PluginVersion

    private func manifest(_ id: String) -> PluginManifest? {
        installed.first { $0.id == id }
    }

    /// The version that would replace an installed one. Only later ones: data
    /// that a plugin has written may be too new for an earlier version.
    func update(for id: String) -> MarketCatalog.Release? {
        guard let origin = origins[id], let version = origin.version,
              let plugin = origin.source.flatMap({ catalogs[$0]?[id] }) else { return nil }
        return plugin.best(for: foo, allowsPreviews: version.isPreview) { $0 > version }
    }

    /// Nothing to do if it is there already.
    func install(_ id: String, _ version: PluginVersion? = nil, from source: String) throws -> MarketPlan {
        if taken.contains(id) {
            guard let origin = origins[id], origin.source == source else {
                throw FooError.invalid(tr("“\(id)” is already installed from another place. Uninstall it first."))
            }
            guard let version else { return MarketPlan(steps: [], needed: [], stopped: [:]) }
            guard let current = origin.version, version >= current else {
                throw FooError.invalid(tr("A later version of “\(id)” is installed. Uninstall it first."))
            }
        }
        return try plan([(id, version, source)])
    }

    /// Copies the version again that is installed.
    func reinstall(_ id: String) throws -> MarketPlan {
        guard let origin = origins[id], let source = origin.source, let version = origin.version else {
            throw FooError.invalid(tr("“\(id)” does not come from a source."))
        }
        return try plan([(id, version, source)])
    }

    /// Also updates other plugins if they would otherwise stop.
    func update(_ ids: [String]) throws -> MarketPlan {
        func request(_ id: String) throws -> Request {
            guard let source = origins[id]?.source, let release = update(for: id) else {
                throw FooError.invalid(tr("There is no update for “\(id)”."))
            }
            return (id, release.version, source)
        }
        var requests = try ids.map(request), plan = try plan(requests)
        for id in plan.stopped.keys.sorted() where plan.stopped[id] != nil {
            guard let more = try? request(id), let larger = try? self.plan(requests + [more]),
                  larger.stopped.count < plan.stopped.count else { continue }
            requests.append(more)
            plan = larger
        }
        return plan
    }

    /// Leaves out what would stop another plugin. The user decides about those
    /// one by one.
    func updateAll() throws -> MarketPlan {
        var ids: [String] = [], best: MarketPlan?
        for id in taken.sorted() where update(for: id) != nil {
            guard let plan = try? update(ids + [id]), plan.stopped.isEmpty else { continue }
            (ids, best) = (ids + [id], plan)
        }
        guard let best else {
            throw FooError.failed(tr("Each of these updates would stop another plugin. Update them one by one."))
        }
        return best
    }

    private typealias Request = (id: String, version: PluginVersion?, source: String)

    private func plan(_ requests: [Request]) throws -> MarketPlan {
        var steps: [MarketPlan.Step] = []

        func add(
            _ id: String,
            from source: String,
            _ pick: (MarketCatalog.Plugin) throws -> MarketCatalog.Release,
        ) throws {
            guard !steps.contains(where: { $0.id == id }) else { return }
            guard let catalog = catalogs[source] else { throw FooError.failed(tr("The source is not available.")) }
            guard let plugin = catalog[id] else {
                throw FooError.invalid(tr("“\(catalog.name)” has no plugin “\(id)”."))
            }
            let release = try pick(plugin)
            if let obstacle = release.obstacle(in: foo) {
                throw FooError.failed("\(plugin.name) \(release.version): \(obstacle.explanation)")
            }
            guard let manifest = release.manifest else { throw FooError.failed(tr("The source is not available.")) }
            steps.append(.init(
                id: id, release: release, manifest: manifest, source: source, isUpdate: taken.contains(id),
            ))
            for (other, needed) in manifest.dependencies.sorted(by: { $0.key < $1.key }) {
                if self.manifest(other)?.version?.satisfies(needed) == true { continue }
                // Never from somewhere else, where the same name may be another plugin.
                guard !taken.contains(other) || origins[other]?.source == source else {
                    throw FooError.failed("\(manifest.name): " + PluginObstacle.version(
                        self.manifest(other)?.name ?? other, needed: needed, found: self.manifest(other)?.version,
                    ).explanation)
                }
                try add(other, from: source) { plugin in
                    let current = origins[other]?.version
                    guard let release = plugin.best(for: foo, allowsPreviews: needed.isPreview, where: { version in
                        version.satisfies(needed) && current.map { version > $0 } != false
                    }) else {
                        throw FooError.failed(
                            tr(
                                "“\(manifest.name)” needs “\(other)” \(needed.description), which “\(catalog.name)” does not have.",
                            ),
                        )
                    }
                    return release
                }
            }
        }

        for (id, version, source) in requests {
            // It may have come along with another one, in a version that fits there.
            steps.removeAll { $0.id == id }
            try add(id, from: source) { plugin in
                if let version {
                    guard let release = plugin[version] else {
                        throw FooError.invalid(tr("There is no version \(version.description) of “\(id)”."))
                    }
                    return release
                }
                // The latest one then says why it does not work.
                return plugin.best(for: foo) ?? plugin.releases.first { !$0.version.isPreview } ?? plugin.releases[0]
            }
        }
        return try check(steps)
    }

    /// Looks at everything as it would be afterwards.
    private func check(_ steps: [MarketPlan.Step]) throws -> MarketPlan {
        let changed = Set(steps.map(\.id))
        let after = installed.filter { !changed.contains($0.id) } + steps.map(\.manifest)
        let manifests = Dictionary(after.map { ($0.id, $0) }) { first, _ in first }
        // Two of them may need different versions of a third one.
        let conflicts = PluginCompatibility.obstacles(among: after, on: Set(after.map(\.id)), foo: foo)
        for step in steps {
            if let conflict = conflicts[step.id] {
                throw FooError.failed("\(step.manifest.name): \(conflict.explanation)")
            }
        }
        // What is on should stay on, together with everything new that it needs.
        var needed: Set<String> = [], open = steps.map(\.id).filter(on.contains)
        while let id = open.popLast() {
            for other in manifests[id]?.dependencies.keys.sorted() ?? [] where !on.contains(other) {
                if needed.insert(other).inserted { open.append(other) }
            }
        }
        let before = PluginCompatibility.obstacles(among: installed, on: on, foo: foo)
        let stopped = PluginCompatibility.obstacles(among: after, on: on.union(needed), foo: foo)
            .filter { before[$0.key] == nil && !changed.contains($0.key) }
        return MarketPlan(steps: steps, needed: needed, stopped: stopped)
    }

    /// Everything that a plugin needs and that is not on, the plugin itself included.
    func missing(toRun id: String) -> [PluginManifest] {
        var found: [PluginManifest] = [], open = [id]
        while let id = open.popLast() {
            guard !on.contains(id), !found.contains(where: { $0.id == id }),
                  let manifest = manifest(id) else { continue }
            found.append(manifest)
            open += manifest.dependencies.keys.sorted()
        }
        return found
    }

    /// The names of the plugins that are on and need this one, also indirectly.
    func dependents(of id: String) -> [String] {
        var found: Set<String> = [], open = [id]
        while let id = open.popLast() {
            for plugin in installed where on.contains(plugin.id) && plugin.dependencies[id] != nil {
                if found.insert(plugin.id).inserted { open.append(plugin.id) }
            }
        }
        found.remove(id)
        return installed.filter { found.contains($0.id) }.map(\.name)
    }
}
