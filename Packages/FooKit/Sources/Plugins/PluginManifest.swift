import AppKit
import FooCore
import FooProtocol

/// What a plugin says about itself in `plugin.json`.
struct PluginManifest: Equatable {
    /// The page that Foo shows in a window.
    struct Page: Equatable {
        let path: String
        let size: CGSize
    }

    /// Something other programs can call with `foo plugin call`.
    struct Interface: Equatable {
        let name: String
        let path: String
        let description: String?
        let arguments: [PluginInfo.Argument]?
    }

    static let fileName = "plugin.json"

    /// Part of file names, settings and the rights of tokens.
    let id: String
    let name: String
    let version: String?
    let symbol: String
    /// The program of the service and its arguments.
    let command: [String]
    let page: Page?
    let interfaces: [Interface]
    /// What the program may do with `foo`, without a token of the user.
    let permissions: Set<CommandScope>

    /// The others are worth more than they seem, for example the ones for the
    /// screen, and nobody has asked for them yet.
    private static let possiblePermissions: [CommandScope] = [.ai]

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
            throw FooError.invalid(Self.describe(error))
        }

        guard file.id.count <= 64, file.id.wholeMatch(of: /[a-z0-9]+([.\-][a-z0-9]+)*/) != nil else {
            throw FooError.invalid(tr("“id” may contain only lowercase letters, digits, dots and hyphens."))
        }
        guard file.name.contains(where: { !$0.isWhitespace }) else {
            throw FooError.invalid(tr("“\("name")” is empty."))
        }
        guard file.command.first?.isEmpty == false else {
            throw FooError.invalid(tr("“\("command")” is empty."))
        }
        // The arguments of a program end at the first null character.
        guard !file.command.contains(where: { $0.contains("\0") }) else {
            throw FooError.invalid(tr("“\("command")” has the wrong type."))
        }
        id = file.id
        name = file.name
        version = file.version
        command = file.command
        symbol = file.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
            ?? "puzzlepiece.extension"
        page = try file.page.map { page in
            try Page(path: Self.checked(page.path ?? "/"), size: CGSize(
                width: min(max(page.width ?? 900, 240), 4000), height: min(max(page.height ?? 640, 160), 4000),
            ))
        }
        permissions = try Set((file.permissions ?? []).map { name in
            guard let scope = Self.possiblePermissions.first(where: { $0.rawValue == name }) else {
                let known = Self.possiblePermissions.map(\.rawValue).joined(separator: ", ")
                throw FooError.invalid(tr("“\(name)” is not a permission for plugins. Possible: \(known)."))
            }
            return scope
        })
        interfaces = try (file.interfaces ?? []).map { interface in
            guard interface.name.wholeMatch(of: /[a-z0-9]+([._\-][a-z0-9]+)*/) != nil else {
                throw FooError.invalid(tr("“\(interface.name)” is not a valid name for an interface."))
            }
            return try Interface(
                name: interface.name, path: Self.checked(interface.path), description: interface.description,
                arguments: interface.arguments.map { try Self.checked($0, of: interface.name) },
            )
        }
        if let name = Dictionary(grouping: interfaces, by: \.name).first(where: { $1.count > 1 })?.key {
            throw FooError.invalid(tr("There is more than one interface named “\(name)”."))
        }
    }

    /// A path is appended to the address of the service, so it must not change
    /// the host.
    private static func checked(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
              PluginEndpoint(port: 1, secret: "").url(path) != nil
        else {
            throw FooError.invalid(tr("“\(path)” is not a valid path. It has to start with a single slash."))
        }
        return path
    }

    private static func checked(_ arguments: [File.Argument], of interface: String) throws -> [PluginInfo.Argument] {
        if let name = Dictionary(grouping: arguments, by: \.name).first(where: { $1.count > 1 })?.key {
            throw FooError.invalid(tr("There is more than one argument named “\(name)”."))
        }
        return try arguments.map { argument in
            guard argument.name.wholeMatch(of: /\S+/) != nil else {
                throw FooError.invalid(tr("“\(argument.name)” is not a valid name for an argument."))
            }
            guard let type = PluginInfo.Argument.Kind(rawValue: argument.type) else {
                throw FooError.invalid(tr(
                    "“\(argument.type)” is not a type. Use string, integer, number, boolean, array, object or any.",
                ))
            }
            let place = "\(interface).\(argument.name)"
            guard argument.values?.isEmpty != true else {
                throw FooError.invalid(tr("“\("\(place).values")” is empty."))
            }
            guard argument.values?.allSatisfy(type.includes) != false else {
                throw FooError.invalid(tr("“\("\(place).values")” has the wrong type."))
            }
            guard argument.default.map(type.includes) != false else {
                throw FooError.invalid(tr("“\("\(place).default")” has the wrong type."))
            }
            return PluginInfo.Argument(
                name: argument.name, type: type, required: argument.required ?? false,
                description: argument.description, values: argument.values, default: argument.default,
            )
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func name(_ path: [any CodingKey]) -> String {
            path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        return switch error {
        case let .keyNotFound(key, context): tr("“\(name(context.codingPath + [key]))” is missing.")
        case let .valueNotFound(_, context), let .typeMismatch(_, context):
            tr("“\(name(context.codingPath))” has the wrong type.")
        default: tr("plugin.json is not valid JSON.")
        }
    }

    /// The file as it is written.
    private struct File: Decodable {
        struct Page: Decodable {
            let path: String?
            let width: Double?
            let height: Double?
        }

        struct Interface: Decodable {
            let name: String
            let path: String
            let description: String?
            let arguments: [Argument]?
        }

        struct Argument: Decodable {
            let name: String
            let type: String
            let required: Bool?
            let description: String?
            let values: [JSONValue]?
            let `default`: JSONValue?
        }

        let id: String
        let name: String
        let version: String?
        let symbol: String?
        let command: [String]
        let page: Page?
        let interfaces: [Interface]?
        let permissions: [String]?
    }
}

private extension PluginInfo.Argument.Kind {
    func includes(_ value: JSONValue) -> Bool {
        switch (self, value) {
        case (.string, .string), (.integer, .integer), (.number, .integer), (.number, .number),
             (.boolean, .boolean), (.array, .array), (.object, .object), (.any, _): true
        default: false
        }
    }
}

/// Where a running service can be reached.
struct PluginEndpoint: Equatable {
    static let cookieName = "foo_secret"

    let port: UInt16
    /// Every request of Foo carries it in a cookie, so that the service can
    /// refuse other programs and websites.
    let secret: String

    /// The service may listen on either loopback address, so this is a name.
    func url(_ path: String) -> URL? {
        URL(string: "http://localhost:\(port)\(path)")
    }

    func contains(_ url: URL) -> Bool {
        url.scheme == "http" && url.host() == "localhost" && url.port == Int(port)
    }
}
