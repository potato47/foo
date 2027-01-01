/// A part of Foo that other programs can use, and what they have to be allowed.
///
/// The names begin every command and every address of the API, so each command
/// belongs to exactly one module. The user turns modules on for the command line,
/// and plugins ask for them in `permissions`. Both store the names, so they must
/// never change. A new tool is another `tool.<name>`.
public enum APIModule: String, Codable, Sendable, CaseIterable {
    case screenshot = "tool.screenshot"
    case recording = "tool.recording"
    case preview = "tool.preview"
    case speech = "tool.speech"
    case ui, ai, plugin, app

    /// Open to the command line until the user decides otherwise. The others show
    /// the screen, record sound or cost money.
    public static let defaults: Set<APIModule> = [.preview, .speech, .ui, .plugin, .app]

    /// The command that contains the ones of this module.
    public var commandLine: String {
        "foo \(rawValue.replacing(".", with: " "))"
    }
}

public extension Set<APIModule> {
    func sorted() -> [APIModule] {
        APIModule.allCases.filter(contains)
    }
}

/// A tool whose module contains the commands that several tools share.
public protocol APITool: Sendable {
    static var module: APIModule { get }
}

public enum ScreenshotAPI: APITool {
    public static let module = APIModule.screenshot
}

public enum RecordingAPI: APITool {
    public static let module = APIModule.recording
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
