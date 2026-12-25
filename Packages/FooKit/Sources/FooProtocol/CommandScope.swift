/// Something a caller of the command line tool may be allowed to do. Most
/// scopes are one subcommand.
///
/// The raw values are stored with every token, so they must never change.
public enum CommandScope: Sendable, Hashable {
    case capture, record, ocr, color, list
    case ui, pin, panel, settings
    case search, history, export
    /// Opens an app or runs a command from the results of a search.
    case open
    case readConfig, writeConfig
    /// Sends requests to AI models with the accounts of the user.
    case ai
    /// Installs plugins and looks after them. Only the user can turn one on.
    case plugins
    /// Calls the plugin with this identifier and opens its page. Each plugin has
    /// its own scope, so that a new one does not extend the tokens that exist.
    case plugin(String)

    /// Everything that does not depend on the plugins of the user.
    public static let builtIn: [CommandScope] = [
        .capture, .record, .ocr, .color, .list, .ui, .pin, .panel, .settings, .search, .history, .export, .open,
        .readConfig, .writeConfig, .ai, .plugins,
    ]

    /// The identifier, if this belongs to a plugin.
    public var pluginID: String? {
        if case let .plugin(id) = self { id } else { nil }
    }
}

extension CommandScope: RawRepresentable, Codable {
    private static let pluginPrefix = "plugin:"

    public init?(rawValue: String) {
        if rawValue.hasPrefix(Self.pluginPrefix) {
            self = .plugin(String(rawValue.dropFirst(Self.pluginPrefix.count)))
        } else if let scope = Self.builtIn.first(where: { $0.rawValue == rawValue }) {
            self = scope
        } else {
            return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .capture: "capture"
        case .record: "record"
        case .ocr: "ocr"
        case .color: "color"
        case .list: "list"
        case .ui: "ui"
        case .pin: "pin"
        case .panel: "panel"
        case .settings: "settings"
        case .search: "search"
        case .history: "history"
        case .export: "export"
        case .open: "open"
        case .readConfig: "config.get"
        case .writeConfig: "config.set"
        case .ai: "ai"
        case .plugins: "plugins"
        case let .plugin(id): Self.pluginPrefix + id
        }
    }
}

public extension Set<CommandScope> {
    /// Plugins last, by name.
    func sorted() -> [CommandScope] {
        CommandScope.builtIn.filter(contains)
            + compactMap(\.pluginID).sorted().map(CommandScope.plugin)
    }
}

/// The program that runs the command line tool.
///
/// A program can choose its own name, so this is only a hint for the user.
public struct CallerInfo: Codable, Sendable, Equatable {
    public let name: String?
    public let executable: String?
    public let processID: Int32

    public init(name: String?, executable: String?, processID: Int32) {
        self.name = name
        self.executable = executable
        self.processID = processID
    }
}
