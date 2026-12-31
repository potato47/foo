import AppKit
import FooCore
import FooProtocol

/// What a plugin says about itself in `plugin.json`.
///
/// Everything it adds to Foo is a member of its own, which it can leave out. A
/// new kind needs a declaration here and a `PluginSlot` that shows it.
struct PluginManifest: Equatable {
    static let fileName = "plugin.json"

    /// Part of file names and settings.
    let id: String
    let name: String
    let version: String?
    let symbol: String
    /// What its programs may use of Foo, once the user has agreed.
    let permissions: Set<APIModule>
    let service: Service?
    let views: [View]
    let commands: [Command]

    /// Its programs need the address of Foo. They may always use what belongs to
    /// the plugin itself, such as its views.
    var usesFoo: Bool {
        !permissions.isEmpty || !views.isEmpty
    }

    init(folder: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: folder.appending(path: Self.fileName))
        } catch CocoaError.fileReadNoSuchFile {
            throw FooError.invalid(tr("There is no plugin.json."))
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch let error as DecodingError {
            throw FooError.invalid(error.explanation(notJSON: tr("plugin.json is not valid JSON.")))
        }
        // It may be a mistake, or something that only a newer version of Foo has.
        // Ignoring it would leave the author without a hint.
        if let name = file.unknown.first {
            let known = File.CodingKeys.allCases.map(\.rawValue).joined(separator: ", ")
            throw FooError.invalid(tr("“\(name)” is not a member of plugin.json. Possible: \(known)."))
        }

        guard file.id.count <= 64, file.id.wholeMatch(of: /[a-z0-9]+([.\-][a-z0-9]+)*/) != nil else {
            throw FooError.invalid(tr("“id” may contain only lowercase letters, digits, dots and hyphens."))
        }
        id = file.id
        name = try Self.text(file.name, "name")
        version = file.version
        let symbol = Self.symbol(file.symbol) ?? "puzzlepiece.extension"
        self.symbol = symbol
        permissions = try Set((file.permissions ?? []).map { name in
            guard let module = APIModule(rawValue: name) else {
                let known = APIModule.allCases.map(\.rawValue).joined(separator: ", ")
                throw FooError.invalid(tr("“\(name)” is not a permission for plugins. Possible: \(known)."))
            }
            return module
        })

        let service = try file.service.map(Service.init)
        self.service = service
        views = try (file.views ?? []).map {
            try View($0, title: file.name, symbol: symbol, hasService: service != nil)
        }
        try Self.refuseTwice(views.map(\.id), in: "views")
        commands = try (file.commands ?? []).map { try Command($0, symbol: symbol, service: service) }
        try Self.refuseTwice(commands.map(\.id), in: "commands")
        guard service != nil || !views.isEmpty || !commands.isEmpty else {
            throw FooError.invalid(tr("The plugin offers nothing. It needs “service”, “views” or “commands”."))
        }
    }

    /// Everything that Foo runs for the plugin. The user agrees to exactly this.
    var programs: [[String]] {
        let scripts = commands.compactMap { command -> [String]? in
            if case let .run(script) = command.action { ["/bin/sh", "-c", script] } else { nil }
        }
        return (service.map { [$0.command] } ?? []) + scripts.sorted { $0[2] < $1[2] }
    }

    /// The file as it is written.
    private struct File: Decodable {
        enum CodingKeys: String, CodingKey, CaseIterable {
            case id, name, version, symbol, permissions, service, views, commands
        }

        private struct AnyKey: CodingKey {
            let stringValue: String
            var intValue: Int? {
                nil
            }

            init(stringValue: String) {
                self.stringValue = stringValue
            }

            init?(intValue _: Int) {
                nil
            }
        }

        let id: String
        let name: String
        let version: String?
        let symbol: String?
        let permissions: [String]?
        let service: Service.File?
        let views: [View.File]?
        let commands: [Command.File]?
        let unknown: [String]

        init(from decoder: any Decoder) throws {
            let names = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
            // An editor uses it to check the file.
            unknown = names.filter { CodingKeys(rawValue: $0) == nil && $0 != "$schema" }.sorted()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            version = try container.decodeIfPresent(String.self, forKey: .version)
            symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
            permissions = try container.decodeIfPresent([String].self, forKey: .permissions)
            // The older format has none of these, and a better explanation.
            service = unknown.isEmpty ? try container.decodeIfPresent(Service.File.self, forKey: .service) : nil
            views = unknown.isEmpty ? try container.decodeIfPresent([View.File].self, forKey: .views) : nil
            commands = unknown.isEmpty ? try container.decodeIfPresent([Command.File].self, forKey: .commands) : nil
        }
    }
}

/// Checks that several declarations share.
extension PluginManifest {
    static func text(_ text: String, _ place: String) throws -> String {
        guard text.contains(where: { !$0.isWhitespace }) else { throw FooError.invalid(tr("“\(place)” is empty.")) }
        return text
    }

    /// The names of views and the like. They are part of settings and commands.
    static func identifier(_ id: String, _ place: String) throws -> String {
        guard id.count <= 64, id.wholeMatch(of: /[a-z0-9]+([._\-][a-z0-9]+)*/) != nil else {
            throw FooError.invalid(tr("“\(id)” is not a valid name in “\(place)”."))
        }
        return id
    }

    static func refuseTwice(_ ids: [String], in place: String) throws {
        if let id = Dictionary(grouping: ids, by: \.self).first(where: { $1.count > 1 })?.key {
            throw FooError.invalid(tr("“\(place)” contains “\(id)” more than once."))
        }
    }

    /// Nil if this version of macOS does not have it.
    static func symbol(_ name: String?) -> String? {
        name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
    }

    /// A path is appended to the address of the service, so it must not change
    /// the host.
    static func path(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
              PluginEndpoint(port: 1, secret: "").url(path) != nil
        else {
            throw FooError.invalid(tr("“\(path)” is not a valid path. It has to start with a single slash."))
        }
        return path
    }
}
