import FooCore
import FooProtocol
import Foundation
import Observation

/// Copies plugins into the folder of Foo, replaces them and removes them. One
/// thing at a time, and either everything of it happens or nothing.
@Observable
final class PluginInstaller {
    struct Work: Equatable {
        let id: String
        /// From 0 to 1.
        var progress: Double
    }

    /// What is downloading at the moment.
    private(set) var work: Work?
    private(set) var isBusy = false

    @ObservationIgnored private let store: PluginStore
    @ObservationIgnored private let downloads: URL

    init(store: PluginStore) {
        self.store = store
        downloads = store.support.appending(path: "PluginDownloads", directoryHint: .isDirectory)
        // Of a Foo that has crashed.
        try? PluginPackage.remove(downloads)
    }

    /// Files that wait beside the place where they belong.
    private struct Package {
        let id: String
        let folder: URL
        let origin: PluginOrigins.Origin
    }

    // MARK: Install

    /// `approving` are the plugins that the user has just agreed to. All others
    /// stay off, or have to be turned on again.
    func perform(_ plan: MarketPlan, approving: [PluginManifest] = []) async throws {
        try await exclusively { folder in
            var packages: [Package] = []
            for step in plan.steps {
                let work = folder.appending(path: step.id, directoryHint: .isDirectory)
                try await packages.append(prepare(step, in: work))
            }
            try await exchange(packages, approving: approving, in: folder)
        }
    }

    /// A zip file with a plugin, from the disk or from the network. It has no
    /// source, so there are no updates.
    func install(archive: URL) async throws -> String {
        try await exclusively { folder in
            work = Work(id: archive.lastPathComponent, progress: 0)
            let unpacked = try await FileDownload(
                url: archive, sha256: nil, maximumSize: MarketCatalog.maximumPackageSize,
            ).unpack(in: folder) { [weak self] in self?.work?.progress = $0 }
            let root = try PluginPackage.root(in: unpacked), manifest = try PluginManifest(folder: root, foo: store.foo)
            guard !store.taken.contains(manifest.id) else {
                throw FooError.invalid(tr("“\(manifest.id)” is already installed. Uninstall it first."))
            }
            // The rest of an address may contain something secret.
            let place = archive.isFileURL ? archive.path(percentEncoded: false)
                : "https://" + (archive.host() ?? "") + archive.path()
            let origin = try await PluginOrigins.Origin(
                source: nil, place: place,
                version: manifest.version, digest: PluginPackage.digest(of: root),
            )
            try await exchange([Package(id: manifest.id, folder: root, origin: origin)], approving: [], in: folder)
            return manifest.id
        }
    }

    private func prepare(_ step: MarketPlan.Step, in work: URL) async throws -> Package {
        self.work = Work(id: step.id, progress: 0)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let root: URL, place: String
        switch step.release.package {
        case let .archive(url, sha256, size):
            let unpacked = try await FileDownload(url: url, sha256: sha256, maximumSize: size)
                .unpack(in: work) { [weak self] in self?.work?.progress = $0 }
            (root, place) = try (PluginPackage.root(in: unpacked), url.absoluteString)
        case let .folder(folder):
            root = work.appending(path: "copy", directoryHint: .isDirectory)
            place = folder.path(percentEncoded: false)
            try await PluginPackage.copy(folder, to: root)
        }
        // The user has read this one.
        guard try PluginManifest(folder: root, foo: store.foo) == step.manifest else {
            throw FooError
                .failed(tr("The plugin.json of “\(step.manifest.name)” is not the one that its source shows."))
        }
        return try await Package(id: step.id, folder: root, origin: .init(
            source: step.source, place: place, version: step.release.version, digest: PluginPackage.digest(of: root),
        ))
    }

    /// What was there before, to go back to it.
    private struct Previous {
        let id: String
        /// Nil if there was nothing.
        let folder: URL?
        let record: PluginStore.Trust
    }

    private func exchange(_ packages: [Package], approving: [PluginManifest], in work: URL) async throws {
        let ids = Set(packages.map(\.id))
        // Nothing gets worse for a plugin that has not worked before either.
        let running = ids.filter { store.active[$0]?.service.state == .running }
        for package in packages {
            try PluginPackage.setLocked(true, package.folder)
        }
        var previous: [Previous] = []
        func putBack() {
            for entry in previous.reversed() {
                let place = store.place(of: entry.id)
                try? PluginPackage.move(place, to: work.appending(path: "failed-\(entry.id)"))
                if let folder = entry.folder { try? PluginPackage.move(folder, to: place) }
                try? store.setTrust(entry.record, for: entry.id)
            }
            previous = []
        }
        try Task.checkCancellation()
        try await store.exchange(ids, approving: approving) {
            do {
                for package in packages {
                    let place = store.place(of: package.id)
                    let old = work.appending(path: "old-\(package.id)"), record = store.trust(in: package.id)
                    let exists = FileManager.default.fileExists(atPath: place.path(percentEncoded: false))
                    // Somebody may have put something there during the download.
                    guard !exists || record.origin != nil else {
                        throw FooError.invalid(tr("“\(package.id)” is already installed. Uninstall it first."))
                    }
                    if exists { try PluginPackage.move(place, to: old) }
                    previous.append(Previous(id: package.id, folder: exists ? old : nil, record: record))
                    try PluginPackage.move(package.folder, to: place)
                    try store.setTrust(.init(approval: record.approval, origin: package.origin), for: package.id)
                }
            } catch {
                putBack()
                throw error
            }
        }
        for id in running.sorted() {
            guard let plugin = store.active[id] else { continue }
            do {
                try await plugin.service.firstStart()
            } catch {
                try await store.exchange(ids) { putBack() }
                throw FooError.failed(tr(
                    "The new version of “\(plugin.manifest.name)” does not start, so the old one is back. \(error.localizedDescription)",
                ))
            }
        }
    }

    // MARK: Uninstall

    /// The data stays unless the user says otherwise, and can be found in the Trash then.
    func uninstall(_ plugin: InstalledPlugin, deletingData: Bool = false) async throws {
        try await exclusively { _ in try await store.uninstall(plugin, deletingData: deletingData) }
    }

    // MARK: Order

    private func exclusively<Result>(_ body: (_ work: URL) async throws -> Result) async throws -> Result {
        guard !isBusy else { throw FooError.failed(tr("Foo is still busy with another plugin.")) }
        isBusy = true
        // On the volume of the plugins, so that moving is a single step.
        let folder = downloads.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer {
            (work, isBusy) = (nil, false)
            try? PluginPackage.remove(folder)
        }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700],
        )
        return try await body(folder)
    }
}
