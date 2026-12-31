import Bun
import FooCore
import FooProtocol
import Foundation
import Observation
import OSLog

/// A folder that contains a plugin, or something that should be one.
struct InstalledPlugin: Identifiable {
    let folder: URL
    let manifest: PluginManifest?
    /// Why it cannot be used.
    let problem: String?
    /// The problem is only the version of Foo.
    var needsNewerFoo = false

    var id: String {
        folder.lastPathComponent
    }
}

/// A plugin that is turned on and has nothing in its way.
struct ActivePlugin: Identifiable {
    let manifest: PluginManifest
    let folder: URL
    let storage: PluginStorage
    let service: PluginService

    var id: String {
        manifest.id
    }
}

/// The plugins in the folder of Foo, and those that are turned on.
@Observable
final class PluginStore {
    /// What Foo remembers about a plugin.
    private struct Record: Codable {
        /// Kept, because the page loses its data when the address changes.
        var port: UInt16?
        /// Set while the program runs, in case Foo crashes.
        var process: ProcessIdentity?
    }

    let folder: URL
    private(set) var installed: [InstalledPlugin] = []
    /// The plugins that the user has turned on. Not all of them can run.
    private(set) var on: Set<String> = []
    /// Why some of them do not run at the moment. They start by themselves once
    /// nothing is in the way, because the user has already agreed.
    private(set) var obstacles: [String: PluginObstacle] = [:]
    private(set) var active: [String: ActivePlugin] = [:]
    /// The plugins that wait for a new question.
    private(set) var changed: Set<String> = []
    static var changeNote: String {
        tr("Its program, folder or permissions have changed. Turn it on again to allow this.")
    }

    /// Runs after plugins have come or gone.
    @ObservationIgnored var didChange: () -> Void = {}
    /// Follows the program of one plugin.
    @ObservationIgnored var didHappen: (ActivePlugin, PluginService.Event) -> Void = { _, _ in }
    /// Answers the requests of a program that need the rest of Foo.
    @ObservationIgnored var answer: (
        ActivePlugin, _ method: String, _ line: Data, _ emit: @escaping SidecarConnection.Emit,
    ) async throws -> Data = { _, method, _, _ in throw FooError.invalid(method) }

    /// The version of Foo that the plugins have to work with.
    @ObservationIgnored let foo: PluginVersion
    @ObservationIgnored let support: URL
    @ObservationIgnored private let timing: PluginService.Timing
    @ObservationIgnored private let approvals: PluginApprovals
    @ObservationIgnored private let origins: PluginOrigins
    /// Do not run because their files are being replaced.
    @ObservationIgnored private var paused: Set<String> = []
    @ObservationIgnored let api: PluginAPI
    /// What the programs and the pages use to talk to Foo.
    @ObservationIgnored let sdk: URL
    @ObservationIgnored let bun: BunRuntime
    @ObservationIgnored private let findPath: () async -> String
    @ObservationIgnored private var path: Task<String, Never>?
    @ObservationIgnored private var records: [String: Record] = [:]
    @ObservationIgnored private let logger = Logger(category: "plugins")

    private var file: URL {
        support.appending(path: "plugins.json")
    }

    init(
        support: URL = AppIdentity.current.supportDirectory, timing: PluginService.Timing = .init(),
        approvals: any SecretStorage, origins: any SecretStorage, api: PluginAPI, bun: BunRuntime,
        sdk: URL = PluginSDK.folder,
        foo: PluginVersion = .foo,
        path: @escaping () async -> String = { await PluginEnvironment.shellPath() },
    ) {
        self.foo = foo
        self.support = support
        self.timing = timing
        self.approvals = PluginApprovals(storage: approvals)
        self.origins = PluginOrigins(storage: origins)
        self.api = api
        self.bun = bun
        self.sdk = sdk
        self.findPath = path
        folder = support.appending(path: "Plugins", directoryHint: .isDirectory)
        if let data = try? Data(contentsOf: file) {
            do {
                records = try WireFormat.decoder().decode([String: Record].self, from: data)
            } catch {
                logger.error("The state is unreadable: \(error.localizedDescription, privacy: .public)")
            }
        }
        bun.addUser { [weak self] in self?.enabled.map(\.manifest).filter(\.usesBun).map(\.name) ?? [] }
        let leftovers = records.compactMapValues(\.process)
        reload()
        // The others end when their service starts again.
        for (id, process) in leftovers where active[id] == nil {
            change(id) { $0.process = nil }
            Task { await SidecarProcess.endLeftover(process) }
        }
    }

    // MARK: Plugins

    /// The plugins that run, or try to, in the order of the list.
    var enabled: [ActivePlugin] {
        installed.compactMap { $0.manifest.flatMap { active[$0.id] } }
    }

    /// Reads the folder again. Services whose files have changed start again.
    func reload() {
        installed = scan()
        approvals.load()
        origins.load()
        let ids = Set(installed.compactMap(\.manifest?.id))
        // A plugin that comes back later is off. A manifest that cannot be read is
        // only being edited.
        if !installed.contains(where: { $0.manifest == nil }) {
            for id in Set(approvals.ids + origins.ids).subtracting(ids) {
                do {
                    try setTrust(.init(), for: id)
                } catch {
                    logger.error("Cannot save the approvals: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        update()
    }

    func setEnabled(_ isEnabled: Bool, _ plugin: InstalledPlugin) throws {
        guard let manifest = plugin.manifest, isEnabled != on.contains(manifest.id) else { return }
        try approvals.set(isEnabled ? approval(for: manifest, plugin.folder) : nil, for: manifest.id)
        update()
    }

    /// Turns on a plugin together with everything that it needs. The user has
    /// agreed to all of them.
    func enable(_ agreed: [PluginManifest]) throws {
        // Something may have changed while the user was reading. Then nothing is turned on.
        let plugins = try agreed.map { manifest in
            guard let plugin = installed.first(where: { $0.manifest == manifest }) else {
                throw FooError.failed(tr("“\(manifest.name)” has changed. Turn it on again."))
            }
            return (manifest, plugin.folder)
        }
        defer { update() }
        for (manifest, folder) in plugins {
            try approvals.set(approval(for: manifest, folder), for: manifest.id)
        }
    }

    /// Whether the user has read the same before.
    func hasAgreed(to manifest: PluginManifest) -> Bool {
        approvals[manifest.id]?.asksTheSame(as: .init(manifest, folder: "", digest: nil)) == true
    }

    private func approval(for manifest: PluginManifest, _ folder: URL) -> PluginApprovals.Approval {
        .init(manifest, folder: Self.realPath(folder), digest: isLink(folder) ? nil : origins[manifest.id]?.digest)
    }

    /// Starts and ends services until they are what the user has agreed to, as
    /// far as nothing is in their way.
    private func update() {
        let known = installed.compactMap { plugin in plugin.manifest.map { ($0, plugin.folder) } }
        (on, changed) = ([], [])
        for (manifest, folder) in known {
            guard let approval = approvals[manifest.id] else { continue }
            if approval == self.approval(for: manifest, folder) {
                on.insert(manifest.id)
            } else {
                changed.insert(manifest.id)
            }
        }
        obstacles = PluginCompatibility.obstacles(among: known.map(\.0), on: on, foo: foo)
        let running = on.subtracting(obstacles.keys).subtracting(paused)
        for id in active.keys where !running.contains(id) {
            remove(id)
        }
        for (manifest, folder) in known where running.contains(manifest.id) {
            add(manifest, folder)
        }
        didChange()
    }

    // MARK: Files of Foo

    /// What the keychain knows about a plugin.
    struct Trust {
        var approval: PluginApprovals.Approval?
        var origin: PluginOrigins.Origin?
    }

    func trust(in id: String) -> Trust {
        Trust(approval: approvals[id], origin: origins[id])
    }

    func setTrust(_ trust: Trust, for id: String) throws {
        if approvals[id] != trust.approval { try approvals.set(trust.approval, for: id) }
        if origins[id] != trust.origin { try origins.set(trust.origin, for: id) }
    }

    /// Nil for folders of the user.
    func origin(of id: String) -> PluginOrigins.Origin? {
        origins[id]
    }

    /// Everything that is in the folder, also what cannot be read. A folder of
    /// the user may have another name than its plugin.
    var taken: Set<String> {
        Set(installed.flatMap { [$0.id, $0.manifest?.id ?? $0.id] })
    }

    func manifest(_ id: String) -> PluginManifest? {
        installed.first { $0.manifest?.id == id }?.manifest
    }

    func place(of id: String) -> URL {
        folder.appending(path: id, directoryHint: .isDirectory)
    }

    /// Runs `body` while none of these plugins does, and then starts them again.
    /// `approving` are those that the user has agreed to as they are afterwards.
    func exchange(_ ids: Set<String>, approving: [PluginManifest] = [], _ body: () throws -> Void) async throws {
        paused.formUnion(ids)
        update()
        for id in ids {
            await ending[id]?.value
        }
        defer {
            paused.subtract(ids)
            reload()
        }
        try body()
        installed = scan()
        try enable(approving)
    }

    /// Only the link goes when the files belong to the user.
    func uninstall(_ plugin: InstalledPlugin, deletingData: Bool) async throws {
        let id = plugin.manifest?.id ?? plugin.id, manager = FileManager.default
        try await exchange([id]) {
            switch owner(of: plugin) {
            case .foo: try PluginPackage.remove(plugin.folder)
            case .link: try manager.removeItem(at: plugin.folder)
            // Maybe the only copy that the author has.
            case .user: try manager.trashItem(at: plugin.folder, resultingItemURL: nil)
            }
            try setTrust(.init(), for: id)
        }
        let storage = PluginStorage(of: id, in: support)
        try? manager.removeItem(at: storage.log)
        if deletingData, manager.fileExists(atPath: storage.data.path(percentEncoded: false)) {
            try manager.trashItem(at: storage.data, resultingItemURL: nil)
        }
    }

    enum Owner {
        /// Foo has copied the files.
        case foo
        /// The files are somewhere else.
        case link
        /// Somebody has put them into the folder of Foo.
        case user
    }

    func owner(of plugin: InstalledPlugin) -> Owner {
        if isLink(plugin.folder) { return .link }
        return origins[plugin.manifest?.id ?? plugin.id] == nil ? .user : .foo
    }

    func hasData(_ plugin: InstalledPlugin) -> Bool {
        let data = PluginStorage(of: plugin.manifest?.id ?? plugin.id, in: support).data
        return (try? FileManager.default.contentsOfDirectory(atPath: data.path(percentEncoded: false)))?
            .isEmpty == false
    }

    private func isLink(_ folder: URL) -> Bool {
        // With a slash at the end, this would be what it leads to.
        let path = folder.deletingLastPathComponent().path(percentEncoded: false) + "/" + folder.lastPathComponent
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }

    /// Puts a link to a folder next to the other plugins, so that its files can
    /// still be edited in their place. Nothing runs until the user turns it on.
    func install(_ source: URL) throws -> InstalledPlugin {
        let manifest = try PluginManifest(folder: source, foo: foo), path = Self.realPath(source)
        reload()
        if let plugin = installed.first(where: { Self.realPath($0.folder) == path }) { return plugin }
        guard !installed.contains(where: { $0.manifest?.id == manifest.id }) else {
            throw FooError.invalid(tr("Another plugin also has the id “\(manifest.id)”."))
        }
        let link = folder.appending(path: manifest.id)
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: path))
        } catch CocoaError.fileWriteFileExists {
            throw FooError.invalid(tr("The folder of the plugins already contains “\(manifest.id)”."))
        }
        reload()
        guard let plugin = installed.first(where: { $0.id == manifest.id }) else {
            throw FooError.failed(tr("There is no plugin.json."))
        }
        return plugin
    }

    /// Ends all services, before Foo quits.
    func stop() async {
        let stopping = active.values.map(\.service).map { service in Task { await service.stop() } }
        for task in stopping + Array(ending.values) {
            await task.value
        }
    }

    // MARK: Services

    /// The one that uses the port has to end first.
    @ObservationIgnored private var ending: [String: Task<Void, Never>] = [:]

    /// Also replaces an earlier version of the same plugin.
    private func add(_ manifest: PluginManifest, _ folder: URL) {
        let id = manifest.id, storage = PluginStorage(of: id, in: support), previous = active[id]
        // Its version and its symbol are nothing that the program knows about.
        let isSame = previous.map { previous in
            previous.folder == folder && previous.manifest.name == manifest.name
                && previous.manifest.permissions == manifest.permissions
                && previous.manifest.command == manifest.command
        } ?? false
        if let service = previous?.service, isSame {
            active[id] = ActivePlugin(manifest: manifest, folder: folder, storage: storage, service: service)
            return
        }
        (previous?.service).map(end)
        let service = makeService(of: manifest, in: folder, storage)
        active[id] = ActivePlugin(manifest: manifest, folder: folder, storage: storage, service: service)
        start(service)
    }

    private func makeService(
        of manifest: PluginManifest, in folder: URL, _ storage: PluginStorage,
    ) -> PluginService {
        let id = manifest.id
        weak var current: PluginService?
        /// Nil once the plugin is off, or runs from another folder.
        func plugin() -> ActivePlugin? {
            active[id].flatMap { $0.service === current ? $0 : nil }
        }
        let digest = approvals[id]?.digest
        let runtime: (() async throws -> String)? = manifest.usesBun ? { [bun] in try await bun.executable() } : nil
        let service = PluginService(id: id, command: manifest.command, folder: folder, host: PluginService.Host(
            storage: storage,
            sdk: sdk,
            check: {
                guard let digest, try await PluginPackage.digest(of: folder) != digest else { return }
                throw FooError.failed(tr("Its files are no longer those that Foo has installed. Install it again."))
            },
            path: { [unowned self] in await shellPath() },
            runtime: runtime,
            choosePort: { [unowned self] in await choosePort(for: id) },
            didLaunch: { [unowned self] process in change(id) { $0.process = process } },
            answer: { [unowned self] method, line, emit in
                guard let plugin = plugin() else { throw CancellationError() }
                return try await answer(plugin, method, line, emit)
            },
            tell: { [unowned self] event in
                if let plugin = plugin() { didHappen(plugin, event) }
            },
        ), timing: timing)
        current = service
        return service
    }

    private func start(_ service: PluginService) {
        let id = service.id
        let ending = ending[id], leftover = records[id]?.process
        service.start { [timing] in
            if let ending {
                await ending.value
            } else if let leftover {
                await SidecarProcess.endLeftover(leftover, grace: timing.grace)
            }
        }
    }

    private func remove(_ id: String) {
        (active.removeValue(forKey: id)?.service).map(end)
    }

    private func end(_ service: PluginService) {
        let id = service.id, previous = ending[id]
        ending[id] = Task {
            await previous?.value
            await service.stop()
        }
    }

    func shellPath() async -> String {
        let task = path ?? Task { await findPath() }
        path = task
        return await task.value
    }

    private func choosePort(for id: String) async -> UInt16? {
        let others = Set(records.filter { $0.key != id }.compactMap(\.value.port))
        let port = await LocalPort.choose(preferred: records[id]?.port, avoiding: others)
        if port != records[id]?.port { change(id) { $0.port = port } }
        return port
    }

    // MARK: Files

    private static func realPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    private func scan() -> [InstalledPlugin] {
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700],
        )
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let found = names.filter { !$0.hasPrefix(".") }.sorted().compactMap { name -> InstalledPlugin? in
            // A link to the folder of a project works as well.
            let folder = folder.appending(path: name, directoryHint: .isDirectory)
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isFolder)
            guard isFolder.boolValue else { return nil }
            do {
                return try InstalledPlugin(
                    folder: folder,
                    manifest: PluginManifest(folder: folder, foo: foo),
                    problem: nil,
                )
            } catch {
                return InstalledPlugin(
                    folder: folder, manifest: nil, problem: error.localizedDescription,
                    needsNewerFoo: error is PluginManifest.NeedsFoo,
                )
            }
        }
        let counts = Dictionary(grouping: found.compactMap(\.manifest?.id), by: \.self).mapValues(\.count)
        return found.map { plugin in
            guard let id = plugin.manifest?.id, counts[id, default: 0] > 1 else { return plugin }
            return InstalledPlugin(
                folder: plugin.folder, manifest: nil, problem: tr("Another plugin also has the id “\(id)”."),
            )
        }
    }

    private func change(_ id: String, _ body: (inout Record) -> Void) {
        body(&records[id, default: Record()])
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try WireFormat.encoder().encode(records).write(to: file, options: .atomic)
        } catch {
            logger.error("Cannot save the state: \(error.localizedDescription, privacy: .public)")
        }
    }
}
