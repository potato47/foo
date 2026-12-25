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

    var id: String {
        folder.lastPathComponent
    }
}

/// The plugins in the folder of Foo, and the services of those that are turned on.
@Observable
final class PluginStore {
    /// What Foo remembers about a plugin.
    private struct Record: Codable {
        /// Set while the plugin is turned on.
        var approval: Approval?
        /// Kept, because the page loses its data when the address changes.
        var port: UInt16?
        /// Set while the program runs, in case Foo crashes.
        var process: ProcessIdentity?
    }

    /// What the user has agreed to run. Anything else needs a new question, also
    /// when it uses the same id.
    private struct Approval: Codable, Equatable {
        let command: [String]
        let folder: String
        /// Nil when there are none.
        let permissions: [String]?

        init(_ manifest: PluginManifest, _ folder: URL) {
            command = manifest.command
            permissions = manifest.permissions.isEmpty ? nil : manifest.permissions.map(\.rawValue).sorted()
            self.folder = PluginStore.realPath(folder)
        }
    }

    let folder: URL
    private(set) var installed: [InstalledPlugin] = []
    private(set) var services: [String: PluginService] = [:]
    /// The plugins that wait for a new question.
    private(set) var changed: Set<String> = []
    static var changeNote: String {
        tr("Its program, folder or permissions have changed. Turn it on again to allow this.")
    }

    /// Runs after plugins have come or gone.
    @ObservationIgnored var didChange: () -> Void = {}

    @ObservationIgnored private let support: URL
    @ObservationIgnored private let timing: PluginService.Timing
    @ObservationIgnored private let access: AccessControl
    @ObservationIgnored private let findPath: () async -> String
    @ObservationIgnored private var path: Task<String, Never>?
    @ObservationIgnored private var records: [String: Record] = [:]
    @ObservationIgnored private let logger = Logger(category: "plugins")

    private var file: URL {
        support.appending(path: "plugins.json")
    }

    init(
        support: URL = AppIdentity.current.supportDirectory, timing: PluginService.Timing = .init(),
        access: AccessControl = .shared,
        path: @escaping () async -> String = { await PluginEnvironment.shellPath() },
    ) {
        self.support = support
        self.timing = timing
        self.access = access
        self.findPath = path
        folder = support.appending(path: "Plugins", directoryHint: .isDirectory)
        if let data = try? Data(contentsOf: file) {
            do {
                records = try WireFormat.decoder().decode([String: Record].self, from: data)
            } catch {
                logger.error("The state is unreadable: \(error.localizedDescription, privacy: .public)")
            }
        }
        let leftovers = records.compactMapValues(\.process)
        reload()
        // The others end when their service starts again.
        for (id, process) in leftovers where services[id] == nil {
            change(id) { $0.process = nil }
            Task { await SidecarProcess.endLeftover(process) }
        }
    }

    // MARK: Plugins

    /// The plugins that are turned on, in the order of the list.
    var enabled: [PluginManifest] {
        installed.compactMap(\.manifest).filter { services[$0.id] != nil }
    }

    /// Reads the folder again. Services whose files have changed start again.
    func reload() {
        installed = scan()
        let known = installed.compactMap { plugin in plugin.manifest.map { ($0, plugin.folder) } }
        let ids = Set(known.map(\.0.id))
        for id in services.keys where !ids.contains(id) {
            remove(id)
        }
        // A plugin that comes back later is off. A manifest that cannot be read is
        // only being edited.
        if !installed.contains(where: { $0.manifest == nil }) {
            for id in records.keys where !ids.contains(id) && records[id]?.approval != nil {
                change(id) { $0.approval = nil }
            }
        }
        changed = []
        for (manifest, folder) in known {
            guard let approval = records[manifest.id]?.approval else { continue }
            guard approval == Approval(manifest, folder) else {
                changed.insert(manifest.id)
                remove(manifest.id)
                continue
            }
            if let service = services[manifest.id] {
                if service.manifest == manifest, service.folder == folder { continue }
                add(manifest, folder, after: service)
            } else {
                add(manifest, folder)
            }
        }
        didChange()
    }

    func setEnabled(_ isEnabled: Bool, _ plugin: InstalledPlugin) {
        guard let manifest = plugin.manifest, isEnabled != (services[manifest.id] != nil) else { return }
        change(manifest.id) { $0.approval = isEnabled ? Approval(manifest, plugin.folder) : nil }
        changed.remove(manifest.id)
        if isEnabled { add(manifest, plugin.folder) } else { remove(manifest.id) }
        didChange()
    }

    /// Puts a link to a folder next to the other plugins, so that its files can
    /// still be edited in their place. Nothing runs until the user turns it on.
    func install(_ source: URL) throws -> InstalledPlugin {
        let manifest = try PluginManifest(folder: source), path = Self.realPath(source)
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

    /// Ends all programs, before Foo quits.
    func stop() async {
        let stopping = services.values.map { service in Task { await service.stop() } }
        for task in stopping + Array(ending.values) {
            await task.value
        }
    }

    // MARK: Services

    /// The one that uses the port has to end first.
    @ObservationIgnored private var ending: [String: Task<Void, Never>] = [:]

    private func add(_ manifest: PluginManifest, _ folder: URL, after previous: PluginService? = nil) {
        let id = manifest.id
        if let previous { end(previous) }
        let service = PluginService(manifest: manifest, folder: folder, host: PluginService.Host(
            data: support.appending(path: "PluginData").appending(path: id, directoryHint: .isDirectory),
            log: support.appending(path: "PluginLogs").appending(path: "\(id).log"),
            path: { [unowned self] in await shellPath() },
            choosePort: { [unowned self] in await choosePort(for: id) },
            grant: { [access] in
                manifest.permissions.isEmpty ? nil : access.grant(manifest.permissions, toPlugin: manifest.name)
            },
            withdraw: { [access] in access.withdraw($0) },
            didLaunch: { [unowned self] process in change(id) { $0.process = process } },
        ), timing: timing)
        services[id] = service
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
        guard let service = services.removeValue(forKey: id) else { return }
        end(service)
    }

    private func end(_ service: PluginService) {
        let id = service.manifest.id, previous = ending[id]
        ending[id] = Task {
            await previous?.value
            await service.stop()
        }
    }

    private func shellPath() async -> String {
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
                return try InstalledPlugin(folder: folder, manifest: PluginManifest(folder: folder), problem: nil)
            } catch {
                return InstalledPlugin(folder: folder, manifest: nil, problem: error.localizedDescription)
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
