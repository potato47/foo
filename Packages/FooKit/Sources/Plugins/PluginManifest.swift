import AppKit
import FooCore
import FooProtocol

/// What a plugin says about itself in `plugin.json`.
///
/// Only what Foo has to know before the program runs. Everything else is up to
/// the program, see `PluginOffers`.
struct PluginManifest: Equatable {
    static let fileName = "plugin.json"

    /// Part of file names and settings.
    let id: String
    let name: String
    let version: PluginVersion?
    /// One sentence for those who do not know it yet.
    let description: String?
    let symbol: String
    /// The program and its arguments.
    let command: [String]
    /// What the program may use of Foo, once the user has agreed. It cannot ask
    /// for more while it runs.
    let permissions: Set<APIModule>
    /// The version of Foo that it was made for, see `PluginCompatibility`.
    let foo: PluginVersion?
    /// The other plugins that it needs, with the versions that it was made for.
    let dependencies: [String: PluginVersion]

    /// It has mistakes that a later version of Foo may not find.
    nonisolated struct NeedsFoo: LocalizedError {
        let version: PluginVersion
        let errorDescription: String?
    }

    /// `foo` is the version of Foo that reads it.
    init(folder: URL, foo: PluginVersion = .foo) throws {
        let data: Data
        do {
            data = try Data(contentsOf: folder.appending(path: Self.fileName))
        } catch CocoaError.fileReadNoSuchFile {
            throw FooError.invalid(tr("There is no plugin.json."))
        }
        try self.init(data: data, foo: foo)
    }

    init(data: Data, foo: PluginVersion = .foo) throws {
        do {
            try self.init(checking: data)
        } catch {
            struct Requirement: Decodable {
                let requires: [String: String]
            }
            // It says more than the name of a member that only a later version has.
            let requirement = try? JSONDecoder().decode(Requirement.self, from: data).requires[Self.fooKey]
            if let version = requirement.flatMap(PluginVersion.init), version > foo {
                throw NeedsFoo(version: version, errorDescription: PluginObstacle.needsFoo(version).explanation)
            }
            throw error
        }
    }

    /// Stands for Foo among the requirements.
    private static let fooKey = "foo"

    private static func isID(_ text: String) -> Bool {
        text.count <= 64 && text.wholeMatch(of: /[a-z0-9]+([.\-][a-z0-9]+)*/) != nil
    }

    private static func version(_ text: String, _ place: String) throws -> PluginVersion {
        guard let version = PluginVersion(text) else {
            throw FooError.invalid(tr("“\(place)” must be a version like 1.2.0, not “\(text)”."))
        }
        return version
    }

    private init(checking data: Data) throws {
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

        guard Self.isID(file.id) else {
            throw FooError.invalid(tr("“id” may contain only lowercase letters, digits, dots and hyphens."))
        }
        guard file.id != Self.fooKey else { throw FooError.invalid(tr("“\(file.id)” stands for Foo itself.")) }
        id = file.id
        name = try file.name.notEmpty("name")
        version = try file.version.map { try Self.version($0, "version") }
        description = try file.description?.notEmpty("description")
        symbol = NSImage.existingSymbol(file.symbol) ?? "puzzlepiece.extension"
        guard file.command.first?.isEmpty == false else {
            throw FooError.invalid(tr("“\("command")” is empty."))
        }
        // The arguments of a program end at the first null character.
        guard !file.command.contains(where: { $0.contains("\0") }) else {
            throw FooError.invalid(tr("“\("command")” has the wrong type."))
        }
        command = file.command
        permissions = try Set((file.permissions ?? []).map { name in
            guard let module = APIModule(rawValue: name) else {
                let known = APIModule.allCases.map(\.rawValue).joined(separator: ", ")
                throw FooError.invalid(tr("“\(name)” is not a permission for plugins. Possible: \(known)."))
            }
            return module
        })
        var requires = try (file.requires ?? [:]).reduce(into: [String: PluginVersion]()) { result, entry in
            guard Self.isID(entry.key), entry.key != file.id else {
                throw FooError.invalid(tr("“\(entry.key)” in “requires” is not another plugin."))
            }
            result[entry.key] = try Self.version(entry.value, "requires.\(entry.key)")
        }
        foo = requires.removeValue(forKey: Self.fooKey)
        dependencies = requires
    }

    /// `bun` is the Bun of Foo, so that a plugin runs with the same version
    /// everywhere and nobody has to install it. A path names another one.
    var usesBun: Bool {
        command[0] == "bun"
    }

    /// The title where nothing else names the plugin.
    func fullTitle(_ title: String) -> String {
        title == name ? title : "\(name) › \(title)"
    }

    /// The file as it is written.
    private struct File: Decodable {
        enum CodingKeys: String, CodingKey, CaseIterable {
            case id, name, command, version, description, symbol, permissions, requires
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
        let command: [String]
        let version: String?
        let description: String?
        let symbol: String?
        let permissions: [String]?
        let requires: [String: String]?
        let unknown: [String]

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            command = try container.decode([String].self, forKey: .command)
            version = try container.decodeIfPresent(String.self, forKey: .version)
            description = try container.decodeIfPresent(String.self, forKey: .description)
            symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
            permissions = try container.decodeIfPresent([String].self, forKey: .permissions)
            requires = try container.decodeIfPresent([String: String].self, forKey: .requires)
            // An editor uses it to check the file.
            unknown = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
                .filter { CodingKeys(rawValue: $0) == nil && $0 != "$schema" }.sorted()
        }
    }
}

extension String {
    /// `place` names the member.
    func notEmpty(_ place: String) throws -> String {
        guard contains(where: { !$0.isWhitespace }) else { throw FooError.invalid(tr("“\(place)” is empty.")) }
        return self
    }
}

extension NSImage {
    /// Nil if this version of macOS does not have the symbol.
    static func existingSymbol(_ name: String?) -> String? {
        name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
    }
}
