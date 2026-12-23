/// Something a caller of the command line tool may be allowed to do. Most
/// scopes are one subcommand.
///
/// The raw values are stored with every token, so they must never change.
public enum CommandScope: String, Codable, Sendable, CaseIterable {
    case capture, record, ocr, color, list
    case ui, pin, panel, settings
    case search, history, export
    /// Opens an app or runs a command from the results of a search.
    case open
    case readConfig = "config.get"
    case writeConfig = "config.set"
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
