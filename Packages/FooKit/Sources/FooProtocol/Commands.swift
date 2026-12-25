import CoreGraphics
import Foundation

// MARK: - Shared values

/// A rectangle in points, in the global display space: the origin is the
/// top-left corner of the main display.
public struct ScreenRect: Codable, Sendable, Equatable, CustomStringConvertible {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// Parses `x,y,width,height`.
    public init?(text: String) {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, let x = parts[0], let y = parts[1], let width = parts[2], let height = parts[3],
              width > 0, height > 0 else { return nil }
        self.init(x: x, y: y, width: width, height: height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    /// Whole numbers, in the form that `init(text:)` reads.
    public var description: String {
        // `Int` would crash for very large numbers. Adding zero avoids "-0".
        [x, y, width, height].map { String(format: "%.0f", $0.rounded(.towardZero) + 0) }.joined(separator: ",")
    }
}

public enum ImageFormat: String, Codable, Sendable, CaseIterable {
    case png, jpeg, heic

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        default: return nil
        }
    }

    public var fileExtension: String {
        self == .jpeg ? "jpg" : rawValue
    }
}

// MARK: - App

public struct StatusCommand: RemoteCommand {
    public static let name = "status"

    public struct Response: Codable, Sendable {
        public let version: String
        public let processID: Int32
        /// Permission name to whether it is granted.
        public let permissions: [String: Bool]
        public let recording: RecordingStatus
        /// The name of the caller's token. Nil without one.
        public let token: String?
        /// What the caller may do.
        public let access: [CommandScope]

        public init(
            version: String, processID: Int32, permissions: [String: Bool], recording: RecordingStatus,
            token: String?, access: [CommandScope],
        ) {
            self.version = version
            self.processID = processID
            self.permissions = permissions
            self.recording = recording
            self.token = token
            self.access = access
        }
    }

    public init() {}

    public var scope: CommandScope? {
        nil
    }
}

public struct OpenSettingsCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "settings.open"
    /// The page that was open last when nil.
    public let page: String?
    public init(page: String?) {
        self.page = page
    }

    public var scope: CommandScope? {
        .settings
    }
}

public struct ShowPanelCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "panel.show"
    public init() {}

    public var scope: CommandScope? {
        .panel
    }
}

public struct SettingEntry: Codable, Sendable, Equatable {
    public let key: String
    public let value: String
    public let defaultValue: String
    /// The accepted values, if there is a fixed set.
    public let allowed: [String]?

    public init(key: String, value: String, defaultValue: String, allowed: [String]?) {
        self.key = key
        self.value = value
        self.defaultValue = defaultValue
        self.allowed = allowed
    }
}

public struct ConfigGetCommand: RemoteCommand {
    public typealias Response = [SettingEntry]
    public static let name = "config.get"
    /// All settings when nil.
    public let key: String?
    public init(key: String?) {
        self.key = key
    }

    public var scope: CommandScope? {
        .readConfig
    }

    public var auditDetail: String? {
        key
    }
}

public struct ConfigSetCommand: RemoteCommand {
    public typealias Response = SettingEntry
    public static let name = "config.set"
    public let key: String
    /// Restores the default when nil.
    public let value: String?
    public init(key: String, value: String?) {
        self.key = key
        self.value = value
    }

    public var scope: CommandScope? {
        .writeConfig
    }

    public var auditDetail: String? {
        key
    }
}

// MARK: - Lists

public struct DisplayInfo: Codable, Sendable, Equatable {
    public let id: UInt32
    public let name: String
    public let frame: ScreenRect
    public let scale: Double
    public let isMain: Bool

    public init(id: UInt32, name: String, frame: ScreenRect, scale: Double, isMain: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.scale = scale
        self.isMain = isMain
    }
}

public struct WindowInfo: Codable, Sendable, Equatable {
    public let id: UInt32
    public let app: String
    public let title: String
    public let frame: ScreenRect

    public init(id: UInt32, app: String, title: String, frame: ScreenRect) {
        self.id = id
        self.app = app
        self.title = title
        self.frame = frame
    }
}

public struct MicrophoneInfo: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let isDefault: Bool

    public init(id: String, name: String, isDefault: Bool) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}

public struct ListDisplaysCommand: RemoteCommand {
    public typealias Response = [DisplayInfo]
    public static let name = "list.displays"
    public init() {}

    public var scope: CommandScope? {
        .list
    }
}

public struct ListWindowsCommand: RemoteCommand {
    public typealias Response = [WindowInfo]
    public static let name = "list.windows"
    public init() {}

    public var scope: CommandScope? {
        .list
    }
}

public struct ListMicrophonesCommand: RemoteCommand {
    public typealias Response = [MicrophoneInfo]
    public static let name = "list.microphones"
    public init() {}

    public var scope: CommandScope? {
        .list
    }
}

public struct HistoryEntry: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case screenshot, recording }

    public let kind: Kind
    public let path: String
    public let date: Date
    public let width: Int
    public let height: Int
    public let duration: Double?

    public init(kind: Kind, path: String, date: Date, width: Int, height: Int, duration: Double?) {
        self.kind = kind
        self.path = path
        self.date = date
        self.width = width
        self.height = height
        self.duration = duration
    }
}

public struct HistoryCommand: RemoteCommand {
    public typealias Response = [HistoryEntry]
    public static let name = "history"
    public let limit: Int
    public init(limit: Int) {
        self.limit = limit
    }

    public var scope: CommandScope? {
        .history
    }
}

// MARK: - Screenshots

public struct CaptureCommand: RemoteCommand {
    public static let name = "capture"

    public enum Target: Codable, Sendable, Equatable {
        /// The user selects an area.
        case selectArea
        case area(ScreenRect)
        /// The user clicks a window.
        case selectWindow
        case window(UInt32)
        /// The display with the pointer when nil.
        case screen(UInt32?)
        /// The user scrolls the content of this area, or selects one first when nil.
        case scroll(ScreenRect?)
    }

    public struct Response: Codable, Sendable {
        /// Nil when the image was only copied, pinned or read.
        public let path: String?
        public let width: Int
        public let height: Int
        public let text: String?

        public init(path: String?, width: Int, height: Int, text: String?) {
            self.path = path
            self.width = width
            self.height = height
            self.text = text
        }
    }

    public var target: Target
    public var delay: Double = 0
    /// An absolute path. The default folder is used when nil.
    public var output: String?
    public var format: ImageFormat?
    public var copies = false
    public var pins = false
    public var recognizesText = false
    public var annotates = false
    /// The user's settings apply when nil.
    public var showsCursor: Bool?
    public var includesShadow: Bool?
    /// The caller deletes the file, so it does not belong in the history.
    public var isTransient = false

    public init(target: Target) {
        self.target = target
    }

    public var scope: CommandScope? {
        .capture
    }

    public var auditDetail: String? {
        let area = switch target {
        case .selectArea: "area"
        case let .area(rect): "area \(rect)"
        case .selectWindow: "window"
        case let .window(id): "window \(id)"
        case let .screen(id): id.map { "screen \($0)" } ?? "screen"
        case let .scroll(rect): rect.map { "scroll \($0)" } ?? "scroll"
        }
        // A file that the caller deletes says nothing.
        return isTransient ? area : ([area] + [output].compactMap(\.self)).joined(separator: " → ")
    }
}

public struct RecognizedText: Codable, Sendable, Equatable {
    public let text: String
    /// The contents of QR codes and barcodes.
    public let codes: [String]

    public init(text: String, codes: [String]) {
        self.text = text
        self.codes = codes
    }

    /// Text first, then codes, one per line.
    public var combined: String {
        ([text] + codes).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public struct RecognizeTextCommand: RemoteCommand {
    public typealias Response = RecognizedText
    public static let name = "ocr"
    /// The user selects an area when nil.
    public let path: String?
    public init(path: String?) {
        self.path = path
    }

    public var scope: CommandScope? {
        .ocr
    }

    public var auditDetail: String? {
        path
    }
}

public struct PinCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "pin"
    public let path: String
    public init(path: String) {
        self.path = path
    }

    public var scope: CommandScope? {
        .pin
    }

    public var auditDetail: String? {
        path
    }
}

/// An app or a command that matches a search.
public struct SearchMatch: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case app, command }

    /// The path of an app, or the identifier of a command.
    public let id: String
    public let kind: Kind
    public let title: String

    public init(id: String, kind: Kind, title: String) {
        self.id = id
        self.kind = kind
        self.title = title
    }
}

public struct SearchCommand: RemoteCommand {
    public typealias Response = [SearchMatch]
    public static let name = "search"
    /// Shows the search field when nil.
    public let query: String?
    public let limit: Int
    /// Opens the best match.
    public let opens: Bool

    public init(query: String?, limit: Int, opens: Bool) {
        self.query = query
        self.limit = limit
        self.opens = opens
    }

    public var scope: CommandScope? {
        opens ? .open : .search
    }
}

public struct PickColorCommand: RemoteCommand {
    public static let name = "color"

    public struct Response: Codable, Sendable, Equatable {
        /// The color in the user's preferred format.
        public let value: String
        /// Every supported format by name.
        public let formats: [String: String]

        public init(value: String, formats: [String: String]) {
            self.value = value
            self.formats = formats
        }
    }

    public init() {}

    public var scope: CommandScope? {
        .color
    }
}

// MARK: - User interface for other programs

/// What every question shows, whatever its answer looks like.
public struct Question: Codable, Sendable, Equatable {
    public var message: String
    public var detail: String?
    /// The program that asks, as far as the command line tool can tell.
    public var source: String?
    /// Gives up after this many seconds. Waiting for other questions counts.
    public var timeout: Double?

    public init(_ message: String, detail: String? = nil, source: String? = nil, timeout: Double? = nil) {
        self.message = message
        self.detail = detail
        self.source = source
        self.timeout = timeout
    }
}

public struct ConfirmCommand: RemoteCommand {
    public static let name = "ui.confirm"

    public struct Response: Codable, Sendable, Equatable {
        /// The title of the button.
        public let button: String
        public init(button: String) {
            self.button = button
        }
    }

    public var question: Question
    /// The main button first. A single OK button when empty.
    public var buttons: [String] = []
    public var cancelButton: String?
    /// Without a way to cancel, this is a message that the user closes.
    public var canCancel = true
    /// The main button does something that cannot be undone.
    public var isDestructive = false

    public init(question: Question) {
        self.question = question
    }

    public var scope: CommandScope? {
        .ui
    }
}

public struct InputCommand: RemoteCommand {
    public static let name = "ui.input"

    public enum Style: String, Codable, Sendable { case line, multiline, secure }

    public struct Response: Codable, Sendable, Equatable {
        public let text: String
        public init(text: String) {
            self.text = text
        }
    }

    public var question: Question
    public var style = Style.line
    public var text = ""
    public var placeholder = ""

    public init(question: Question) {
        self.question = question
    }

    public var scope: CommandScope? {
        .ui
    }
}

public struct ChooseCommand: RemoteCommand {
    public static let name = "ui.choose"

    public struct Response: Codable, Sendable, Equatable {
        /// In the order of the choices.
        public let values: [String]
        public init(values: [String]) {
            self.values = values
        }
    }

    public var question: Question
    public var choices: [String]
    public var selected: [String] = []
    public var allowsMultiple = false

    public init(question: Question, choices: [String]) {
        self.question = question
        self.choices = choices
    }

    public var scope: CommandScope? {
        .ui
    }
}

// MARK: - Plugins

/// A plugin that the caller may use.
public struct PluginInfo: Codable, Sendable, Equatable {
    public struct Interface: Codable, Sendable, Equatable {
        public let name: String
        public let description: String?
        /// Nil if the plugin does not say what it takes.
        public let arguments: [Argument]?

        public init(name: String, description: String?, arguments: [Argument]?) {
            self.name = name
            self.description = description
            self.arguments = arguments
        }
    }

    /// Only tells the caller what to send. The plugin checks what it gets.
    public struct Argument: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            case string, integer, number, boolean, array, object, any
        }

        public let name: String
        public let type: Kind
        public let required: Bool
        public let description: String?
        /// The only values that the plugin accepts.
        public let values: [JSONValue]?
        public let `default`: JSONValue?

        public init(
            name: String, type: Kind, required: Bool = false, description: String? = nil,
            values: [JSONValue]? = nil, default: JSONValue? = nil,
        ) {
            self.name = name
            self.type = type
            self.required = required
            self.description = description
            self.values = values
            self.default = `default`
        }
    }

    public let id: String
    public let name: String
    public let version: String?
    public let hasPage: Bool
    public let interfaces: [Interface]

    public init(id: String, name: String, version: String?, hasPage: Bool, interfaces: [Interface]) {
        self.id = id
        self.name = name
        self.version = version
        self.hasPage = hasPage
        self.interfaces = interfaces
    }
}

public struct PluginListCommand: RemoteCommand {
    public typealias Response = [PluginInfo]
    public static let name = "plugin.list"
    public init() {}

    /// The answer contains only what the caller may use anyway.
    public var scope: CommandScope? {
        nil
    }
}

public struct PluginCallCommand: RemoteCommand {
    public static let name = "plugin.call"

    public struct Response: Codable, Sendable, Equatable {
        /// What the plugin has answered, usually JSON.
        public let text: String
        public init(text: String) {
            self.text = text
        }
    }

    public let plugin: String
    public let interface: String
    /// JSON that the plugin receives unchanged.
    public let arguments: String
    /// Gives up after this many seconds. Waiting until the plugin runs counts.
    public let timeout: Double?

    public init(plugin: String, interface: String, arguments: String, timeout: Double?) {
        self.plugin = plugin
        self.interface = interface
        self.arguments = arguments
        self.timeout = timeout
    }

    public var scope: CommandScope? {
        .plugin(plugin)
    }

    public var auditDetail: String? {
        "\(plugin) \(interface)"
    }
}

/// Shows the window with the page of a plugin.
public struct PluginOpenCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "plugin.open"
    public let plugin: String
    public init(plugin: String) {
        self.plugin = plugin
    }

    public var scope: CommandScope? {
        .plugin(plugin)
    }

    public var auditDetail: String? {
        plugin
    }
}

/// A plugin in the folder of Foo, for those who write it.
public struct PluginStatus: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case off, starting, running, failed
        /// The program or its folder is not the one that the user has agreed to.
        case changed
        /// `plugin.json` has a mistake.
        case invalid
    }

    /// The name of the folder while `plugin.json` has a mistake.
    public let id: String
    public let name: String?
    public let version: String?
    public let state: State
    /// Why it does not run.
    public let problem: String?
    public let folder: String

    public init(id: String, name: String?, version: String?, state: State, problem: String?, folder: String) {
        self.id = id
        self.name = name
        self.version = version
        self.state = state
        self.problem = problem
        self.folder = folder
    }
}

public struct PluginStatusCommand: RemoteCommand {
    public typealias Response = [PluginStatus]
    public static let name = "plugin.status"
    public init() {}

    public var scope: CommandScope? {
        .plugins
    }
}

/// Adds a folder to the plugins. It does not run before the user turns it on.
public struct PluginInstallCommand: RemoteCommand {
    public typealias Response = PluginStatus
    public static let name = "plugin.install"
    public let path: String
    public init(path: String) {
        self.path = path
    }

    public var scope: CommandScope? {
        .plugins
    }

    public var auditDetail: String? {
        path
    }
}

/// Starts a plugin again that the user has turned on.
public struct PluginRestartCommand: RemoteCommand {
    public typealias Response = PluginStatus
    public static let name = "plugin.restart"
    public let plugin: String
    public init(plugin: String) {
        self.plugin = plugin
    }

    public var scope: CommandScope? {
        .plugins
    }

    public var auditDetail: String? {
        plugin
    }
}

public struct PluginLogCommand: RemoteCommand {
    public static let name = "plugin.log"

    public struct Response: Codable, Sendable, Equatable {
        public let text: String
        public init(text: String) {
            self.text = text
        }
    }

    public let plugin: String
    /// How many lines from the end.
    public let lines: Int
    public init(plugin: String, lines: Int) {
        self.plugin = plugin
        self.lines = lines
    }

    public var scope: CommandScope? {
        .plugins
    }

    public var auditDetail: String? {
        plugin
    }
}

// MARK: - Recordings

public enum RecordingState: String, Codable, Sendable {
    case idle, preparing, recording, paused, finishing
}

public struct RecordingStatus: Codable, Sendable, Equatable {
    public let state: RecordingState
    public let duration: Double

    public init(state: RecordingState, duration: Double) {
        self.state = state
        self.duration = duration
    }
}

public struct RecordStartCommand: RemoteCommand {
    public typealias Response = RecordingResult
    public static let name = "record.start"

    public enum Target: Codable, Sendable, Equatable {
        case selectArea
        case area(ScreenRect)
        case selectWindow
        case window(UInt32)
        case screen(UInt32?)
    }

    public var target: Target
    public var output: String?
    /// Stops by itself after this many seconds.
    public var duration: Double?
    // The user's settings apply to every option that is nil.
    public var framesPerSecond: Int?
    public var capturesMicrophone: Bool?
    public var microphoneID: String?
    public var capturesSystemAudio: Bool?
    public var showsKeystrokes: Bool?
    public var showsClicks: Bool?
    public var showsCursor: Bool?

    public init(target: Target) {
        self.target = target
    }

    public var scope: CommandScope? {
        .record
    }

    public var auditDetail: String? {
        let area = switch target {
        case .selectArea: "area"
        case let .area(rect): "area \(rect)"
        case .selectWindow: "window"
        case let .window(id): "window \(id)"
        case let .screen(id): id.map { "screen \($0)" } ?? "screen"
        }
        return ([area] + [output].compactMap(\.self)).joined(separator: " → ")
    }
}

public struct RecordingResult: Codable, Sendable, Equatable {
    /// Nil while the recording is still running.
    public let path: String?
    public let state: RecordingState
    public let duration: Double

    public init(path: String?, state: RecordingState, duration: Double) {
        self.path = path
        self.state = state
        self.duration = duration
    }
}

public struct RecordControlCommand: RemoteCommand {
    public typealias Response = RecordingResult
    public static let name = "record.control"

    public enum Action: String, Codable, Sendable { case pause, resume, stop, discard, status }

    public let action: Action
    public init(action: Action) {
        self.action = action
    }

    public var scope: CommandScope? {
        .record
    }

    public var auditDetail: String? {
        action.rawValue
    }
}

public struct ExportCommand: RemoteCommand {
    public static let name = "export"

    public struct Response: Codable, Sendable, Equatable {
        public let path: String
        public let byteCount: Int64
        public let duration: Double

        public init(path: String, byteCount: Int64, duration: Double) {
            self.path = path
            self.byteCount = byteCount
            self.duration = duration
        }
    }

    public var input: String
    /// The extension selects the format: `mp4`, `mov` or `gif`.
    public var output: String
    public var start: Double?
    public var end: Double?
    public var framesPerSecond: Int?
    public var width: Int?

    public init(input: String, output: String) {
        self.input = input
        self.output = output
    }

    public var scope: CommandScope? {
        .export
    }

    public var auditDetail: String? {
        "\(input) → \(output)"
    }
}

// MARK: - AI

/// A model that can be used with the accounts of the user.
public struct AIModel: Codable, Sendable, Equatable, Identifiable {
    /// `<provider>/<model>`. The part after the first slash may contain more of them.
    public let id: String
    public let name: String
    /// The name of the provider.
    public let provider: String
    /// In tokens. Nil if it is not known.
    public let contextWindow: Int?
    public let readsImages: Bool
    /// Whether `reasoning` has an effect.
    public let reasons: Bool

    public init(
        id: String, name: String, provider: String, contextWindow: Int?, readsImages: Bool, reasons: Bool,
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.contextWindow = contextWindow
        self.readsImages = readsImages
        self.reasons = reasons
    }
}

public struct AIModelsCommand: RemoteCommand {
    public static let name = "ai.models"

    public struct Response: Codable, Sendable, Equatable {
        public let models: [AIModel]
        /// Used by requests that do not name a model.
        public let defaultModel: String?

        public init(models: [AIModel], defaultModel: String?) {
            self.models = models
            self.defaultModel = defaultModel
        }
    }

    public init() {}

    public var scope: CommandScope? {
        .ai
    }
}

/// Sends a conversation to a model. Each event is one JSON object of pi-ai.
public struct AIStreamCommand: StreamingCommand {
    public typealias Event = String
    public typealias Response = Acknowledgement
    public static let name = "ai.stream"

    /// JSON with `model`, `context` and `options`. The sidecar checks it.
    public let request: String
    /// Gives up after this many seconds.
    public let timeout: Double?

    public init(request: String, timeout: Double?) {
        self.request = request
        self.timeout = timeout
    }

    public var scope: CommandScope? {
        .ai
    }

    /// Only something that can be the name of a model, because a caller may
    /// write anything there.
    public var auditDetail: String? {
        struct Header: Decodable { let model: String? }
        let model = try? JSONDecoder().decode(Header.self, from: Data(request.utf8)).model
        return model?.wholeMatch(of: /[\w.\-]+\/[\w.\-\/:@]{1,100}/) == nil ? nil : model
    }
}
