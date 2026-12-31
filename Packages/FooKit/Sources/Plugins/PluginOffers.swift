import FooCore
import FooProtocol
import Foundation

/// What the program of a plugin has registered.
///
/// It stays while the program starts again after a crash, so that no icon
/// disappears in the meantime. What it does not register again then goes.
struct PluginOffers: Equatable {
    var commands = PluginRegister<PluginCommand>()
    var interfaces = PluginRegister<PluginInterface>()
    var trays = PluginRegister<PluginTray>()

    /// The program has started again.
    mutating func begin() {
        commands.begin()
        interfaces.begin()
        trays.begin()
    }

    /// The program has registered everything that it wants to have at first.
    mutating func finish() {
        commands.finish()
        interfaces.finish()
        trays.finish()
    }
}

/// Things with a name, in the order in which they were added.
struct PluginRegister<Item: Identifiable & Equatable>: Equatable where Item.ID == String {
    /// More are a mistake, such as one for each file of the user.
    static var limit: Int {
        200
    }

    private(set) var items: [Item] = []
    /// Those that the program has added since it was started.
    private var current: Set<String> = []

    subscript(id: String) -> Item? {
        items.first { $0.id == id }
    }

    /// Replaces the one with the same name.
    mutating func add(_ item: Item) throws {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            guard items.count < Self.limit else {
                throw FooError.invalid(tr("A plugin can have at most \(Self.limit) of them."))
            }
            items.append(item)
        }
        current.insert(item.id)
    }

    mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
        current.remove(id)
    }

    mutating func begin() {
        current = []
    }

    mutating func finish() {
        items.removeAll { !current.contains($0.id) }
    }
}

// MARK: Declarations

/// Something that the user starts.
struct PluginCommand: Equatable, Identifiable {
    let id: String
    let title: String
    let symbol: String?
    let description: String?
    let isInPanel: Bool
}

/// Something that other programs start with `foo plugin call`.
struct PluginInterface: Equatable, Identifiable {
    let id: String
    let description: String?
    let arguments: [PluginInfo.Argument]
}

/// An icon in the menu bar.
struct PluginTray: Equatable, Identifiable {
    /// The page that a click shows.
    struct View: Equatable {
        let content: PluginContent
        let size: CGSize
        /// In a window instead of a panel, unless the user has chosen.
        let isDetached: Bool
    }

    /// Longer ones would hide the icons of other apps.
    static let maximumTitleLength = 40

    let id: String
    let symbol: String?
    let title: String?
    let view: View?
    /// The program has the menu, and Foo asks for it each time.
    let hasMenu: Bool
    /// The program decides what a click does.
    let hasClick: Bool
}

/// What the program answers when a menu is about to open.
nonisolated struct PluginMenu: Decodable {
    struct Item: Decodable {
        enum Kind: String, Decodable {
            case item, header, separator
        }

        let kind: Kind
        let label: String?
        let detail: String?
        let symbol: String?
        let checked: Bool?
        let enabled: Bool?
        /// The number of its function in the program.
        let click: Int?
        let submenu: [Item]?
    }

    let items: [Item]
}

/// How the program creates a window.
struct PluginWindowOptions: Equatable {
    let id: String
    let title: String?
    let content: PluginContent
    let size: CGSize
    let isResizable: Bool
    let hasFrame: Bool
    let hidesOnBlur: Bool
    /// Whether Foo becomes the active app with it.
    let isInDock: Bool
    let isShown: Bool
    /// The program wants to know when the user closes it.
    let hasClose: Bool
}

/// Where a page of the plugin is.
enum PluginContent: Equatable {
    /// The server of the plugin answers at this address.
    case path(String)
    /// Foo reads it from the folder of the plugin.
    case file(String)
}

// MARK: Reading

/// The declarations come from the program as JSON. The names of the members are
/// those of `sdk/foo.d.ts`.
extension PluginCommand: Decodable {
    private enum CodingKeys: CodingKey {
        case id, title, symbol, description, inPanel
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try PluginName(container.decode(String.self, forKey: .id)).text
        title = try container.decode(String.self, forKey: .title).notEmpty("title")
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        isInPanel = try container.decodeIfPresent(Bool.self, forKey: .inPanel) ?? false
    }
}

extension PluginInterface: Decodable {
    private enum CodingKeys: CodingKey {
        case name, description, arguments
    }

    private struct Argument: Decodable {
        let name: String
        let type: String
        let required: Bool?
        let description: String?
        let values: [JSONValue]?
        let `default`: JSONValue?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try PluginName(container.decode(String.self, forKey: .name)).text
        description = try container.decodeIfPresent(String.self, forKey: .description)
        arguments = try (container.decodeIfPresent([Argument].self, forKey: .arguments) ?? []).map(Self.read)
    }

    private static func read(_ argument: Argument) throws -> PluginInfo.Argument {
        let name = argument.name
        guard name.wholeMatch(of: /\S+/) != nil else {
            throw FooError.invalid(tr("“\(name)” is not a valid name for an argument."))
        }
        guard let type = PluginInfo.Argument.Kind(rawValue: argument.type) else {
            throw FooError.invalid(tr(
                "“\(argument.type)” is not a type. Use string, integer, number, boolean, array, object or any.",
            ))
        }
        guard argument.values?.isEmpty != true else {
            throw FooError.invalid(tr("“\("\(name).values")” is empty."))
        }
        guard argument.values?.allSatisfy(type.includes) != false else {
            throw FooError.invalid(tr("“\("\(name).values")” has the wrong type."))
        }
        guard argument.default.map(type.includes) != false else {
            throw FooError.invalid(tr("“\("\(name).default")” has the wrong type."))
        }
        return PluginInfo.Argument(
            name: name, type: type, required: argument.required ?? false,
            description: argument.description, values: argument.values, default: argument.default,
        )
    }

    /// Checks what a caller has sent, and fills in the rest.
    func complete(_ given: JSONValue) throws -> JSONValue {
        guard case var .object(values) = given else {
            throw FooError.invalid(tr("The arguments have to be a JSON object."))
        }
        if let name = values.keys.sorted().first(where: { name in !arguments.contains { $0.name == name } }) {
            let known = arguments.map(\.name).joined(separator: ", ")
            throw FooError.invalid(known.isEmpty ? tr("“\(id)” takes no arguments.")
                : tr("“\(id)” has no argument “\(name)”. Possible: \(known)."))
        }
        for argument in arguments {
            let name = argument.name
            // Many languages write it for something that is left out.
            if values[name] == .null, argument.type != .any { values[name] = nil }
            guard let value = values[name] ?? argument.default else {
                if argument.required { throw FooError.invalid(tr("“\(name)” is missing.")) }
                continue
            }
            guard argument.type.includes(value) else {
                throw FooError.invalid(tr("“\(name)” must have the type \(argument.type.rawValue)."))
            }
            if let allowed = argument.values, !allowed.contains(value) {
                let known = allowed.map(\.description).joined(separator: ", ")
                throw FooError.invalid(tr("“\(name)” must be one of \(known)."))
            }
            values[name] = value
        }
        return .object(values)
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

extension PluginTray: Decodable {
    private enum CodingKeys: CodingKey {
        case id, symbol, title, view, hasMenu, hasClick
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try PluginName(container.decode(String.self, forKey: .id)).text
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        view = try container.decodeIfPresent(View.self, forKey: .view)
        hasMenu = try container.decodeIfPresent(Bool.self, forKey: .hasMenu) ?? false
        hasClick = try container.decodeIfPresent(Bool.self, forKey: .hasClick) ?? false
        if let title, title.count > Self.maximumTitleLength || title.contains(where: \.isNewline) {
            throw FooError.invalid(
                tr("The title of an icon is a single line with at most \(Self.maximumTitleLength) characters."),
            )
        }
    }
}

extension PluginTray.View: Decodable {
    private enum CodingKeys: CodingKey {
        case detached
    }

    init(from decoder: any Decoder) throws {
        content = try PluginContent(from: decoder)
        size = try PluginSize(from: decoder).orStandard(CGSize(width: 360, height: 480))
        isDetached = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .detached)
            ?? false
    }
}

extension PluginWindowOptions: Decodable {
    private enum CodingKeys: CodingKey {
        case id, title, resizable, frame, hideOnBlur, dock, show, hasClose
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, _ standard: Bool) throws -> Bool {
            try container.decodeIfPresent(Bool.self, forKey: key) ?? standard
        }
        id = try PluginName(container.decode(String.self, forKey: .id)).text
        title = try container.decodeIfPresent(String.self, forKey: .title)
        content = try PluginContent(from: decoder)
        size = try PluginSize(from: decoder).orStandard(CGSize(width: 900, height: 640))
        isResizable = try flag(.resizable, true)
        hasFrame = try flag(.frame, true)
        hidesOnBlur = try flag(.hideOnBlur, false)
        // A window that disappears with the next click must not take the place of the active app.
        isInDock = try flag(.dock, true) && !hidesOnBlur
        isShown = try flag(.show, true)
        hasClose = try flag(.hasClose, false)
    }
}

extension PluginContent: Decodable {
    private enum CodingKeys: CodingKey {
        case path, file
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let path = try container.decodeIfPresent(String.self, forKey: .path)
        switch try (path, container.decodeIfPresent(String.self, forKey: .file)) {
        case let (path?, nil):
            // It is appended to the address of the server, so it must not change the host.
            guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
                  PluginEndpoint(port: 1, secret: "").url(path) != nil
            else {
                throw FooError.invalid(tr("“\(path)” is not a valid path. It has to start with a single slash."))
            }
            self = .path(path)
        case let (nil, name?):
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.contains(where: { ["", ".", ".."].contains($0) }), !name.contains("\0") else {
                throw FooError.invalid(tr("“\(name)” must be a path inside of the plugin."))
            }
            self = .file(name)
        default:
            throw FooError.invalid(tr("A page needs either “\("file")” or “\("path")”."))
        }
    }
}

/// Part of settings and of names in the command line.
private struct PluginName {
    let text: String

    init(_ text: String) throws {
        guard text.count <= 64, text.wholeMatch(of: /[A-Za-z0-9]+([._\-][A-Za-z0-9]+)*/) != nil else {
            throw FooError.invalid(tr(
                "“\(text)” is not a valid name. It may contain letters, digits, dots, hyphens and underscores.",
            ))
        }
        self.text = text
    }
}

struct PluginSize: Decodable {
    let width: Double?
    let height: Double?

    func orStandard(_ size: CGSize) -> CGSize {
        CGSize(
            width: min(max(width ?? size.width, 160), 4000), height: min(max(height ?? size.height, 80), 4000),
        )
    }
}
