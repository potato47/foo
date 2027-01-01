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

public struct StatusCommand: RemoteCommand, Codable {
    public static let module = APIModule.app
    public static let action = "status"
    /// Otherwise nobody could find out what is allowed.
    public static let isAlwaysAllowed = true
    /// Sent for every page of help, and it changes nothing.
    public static let isRecorded = false

    public struct Response: Codable, Sendable {
        public let version: String
        public let processID: Int32
        /// Permission name to whether it is granted.
        public let permissions: [String: Bool]
        public let recording: RecordingStatus
        /// What the caller may use.
        public let modules: [APIModule]

        public init(
            version: String, processID: Int32, permissions: [String: Bool], recording: RecordingStatus,
            modules: [APIModule],
        ) {
            self.version = version
            self.processID = processID
            self.permissions = permissions
            self.recording = recording
            self.modules = modules
        }
    }

    public init() {}
}

public struct OpenSettingsCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.app
    public static let action = "settings"
    /// The page that was open last when nil.
    public let page: String?
    public init(page: String?) {
        self.page = page
    }
}

public struct ShowPanelCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.app
    public static let action = "panel"
    public init() {}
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

public struct ConfigGetCommand: RemoteCommand, Codable {
    public typealias Response = [SettingEntry]
    public static let module = APIModule.app
    public static let action = "config.get"
    /// All settings when nil.
    public let key: String?
    public init(key: String?) {
        self.key = key
    }

    public var auditDetail: String? {
        key
    }
}

public struct ConfigSetCommand: RemoteCommand, Codable {
    public typealias Response = SettingEntry
    public static let module = APIModule.app
    public static let action = "config.set"
    public let key: String
    /// Restores the default when nil.
    public let value: String?
    public init(key: String, value: String?) {
        self.key = key
        self.value = value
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

public struct ListDisplaysCommand<Tool: APITool>: RemoteCommand, Codable {
    public typealias Response = [DisplayInfo]
    public static var module: APIModule {
        Tool.module
    }

    public static var action: String {
        "displays"
    }

    public init() {}
}

public struct ListWindowsCommand<Tool: APITool>: RemoteCommand, Codable {
    public typealias Response = [WindowInfo]
    public static var module: APIModule {
        Tool.module
    }

    public static var action: String {
        "windows"
    }

    public init() {}
}

public struct ListMicrophonesCommand: RemoteCommand, Codable {
    public typealias Response = [MicrophoneInfo]
    public static let module = APIModule.recording
    public static let action = "microphones"
    public init() {}
}

public struct HistoryEntry: Codable, Sendable, Equatable {
    public let path: String
    public let date: Date
    public let width: Int
    public let height: Int
    public let duration: Double?

    public init(path: String, date: Date, width: Int, height: Int, duration: Double?) {
        self.path = path
        self.date = date
        self.width = width
        self.height = height
        self.duration = duration
    }
}

/// The latest files of one tool.
public struct HistoryCommand<Tool: APITool>: RemoteCommand, Codable {
    public typealias Response = [HistoryEntry]
    public static var module: APIModule {
        Tool.module
    }

    public static var action: String {
        "history"
    }

    public let limit: Int
    public init(limit: Int) {
        self.limit = limit
    }

    public init(from decoder: any Decoder) throws {
        limit = try decoder.container(keyedBy: CodingKeys.self).decode(.limit, or: 20)
    }
}

// MARK: - Screenshots

public struct CaptureCommand: RemoteCommand, Codable {
    public static let module = APIModule.screenshot
    public static let action = "capture"

    public enum Target: Sendable, Equatable {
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

    private enum CodingKeys: CodingKey {
        case delay, output, format, copies, pins, recognizesText, annotates, showsCursor, includesShadow, isTransient
    }

    public init(from decoder: any Decoder) throws {
        let fields = try TargetFields(from: decoder)
        target = switch fields.kind {
        case .area: fields.rect.map(Target.area) ?? .selectArea
        case .window: fields.window.map(Target.window) ?? .selectWindow
        case .screen: .screen(fields.display)
        case .scroll: .scroll(fields.rect)
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        delay = try container.decode(.delay, or: 0)
        output = try container.decodeIfPresent(String.self, forKey: .output)
        format = try container.decodeIfPresent(ImageFormat.self, forKey: .format)
        copies = try container.decode(.copies, or: false)
        pins = try container.decode(.pins, or: false)
        recognizesText = try container.decode(.recognizesText, or: false)
        annotates = try container.decode(.annotates, or: false)
        showsCursor = try container.decodeIfPresent(Bool.self, forKey: .showsCursor)
        includesShadow = try container.decodeIfPresent(Bool.self, forKey: .includesShadow)
        isTransient = try container.decode(.isTransient, or: false)
    }

    public func encode(to encoder: any Encoder) throws {
        let fields = switch target {
        case .selectArea: TargetFields(.area)
        case let .area(rect): TargetFields(.area, rect: rect)
        case .selectWindow: TargetFields(.window)
        case let .window(id): TargetFields(.window, window: id)
        case let .screen(id): TargetFields(.screen, display: id)
        case let .scroll(rect): TargetFields(.scroll, rect: rect)
        }
        try fields.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(delay, forKey: .delay)
        try container.encodeIfPresent(output, forKey: .output)
        try container.encodeIfPresent(format, forKey: .format)
        try container.encode(copies, forKey: .copies)
        try container.encode(pins, forKey: .pins)
        try container.encode(recognizesText, forKey: .recognizesText)
        try container.encode(annotates, forKey: .annotates)
        try container.encodeIfPresent(showsCursor, forKey: .showsCursor)
        try container.encodeIfPresent(includesShadow, forKey: .includesShadow)
        try container.encode(isTransient, forKey: .isTransient)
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

public struct RecognizeTextCommand: RemoteCommand, Codable {
    public typealias Response = RecognizedText
    public static let module = APIModule.screenshot
    public static let action = "ocr"
    /// The user selects an area when nil.
    public let path: String?
    public init(path: String?) {
        self.path = path
    }

    public var auditDetail: String? {
        path
    }
}

public struct PinCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.screenshot
    public static let action = "pin"
    public let path: String
    public init(path: String) {
        self.path = path
    }

    public var auditDetail: String? {
        path
    }
}

/// Shows files or folders in a window.
public struct OpenPreviewCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.preview
    public static let action = "open"
    public let paths: [String]
    public init(paths: [String]) {
        self.paths = paths
    }

    public var auditDetail: String? {
        paths.first.map { paths.count == 1 ? $0 : "\($0) + \(paths.count - 1)" }
    }
}

/// Reads a text aloud, after the ones that came before.
public struct SpeakCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.speech
    public static let action = "say"
    public static let rates = 0.5 ... 2.0
    public static let volumes = 0.0 ... 1.0

    public var text: String
    /// An identifier from `VoicesCommand`. Without one, Foo looks for a voice that suits the text.
    public var voice: String?
    /// 1 is the normal speed of the voice. Without it, the one from the settings.
    public var rate: Double?
    public var volume = 1.0
    /// Answers when the text has been read, and not at once.
    public var waits = true

    public init(text: String) {
        self.text = text
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        voice = try container.decodeIfPresent(String.self, forKey: .voice)
        rate = try container.decode(.rate, where: Self.rates.contains)
        volume = try container.decode(.volume, where: Self.volumes.contains) ?? 1
        waits = try container.decode(.waits, or: true)
    }
}

/// Ends what is being read, and forgets what waits.
public struct StopSpeakingCommand: RemoteCommand, Codable {
    public typealias Response = Acknowledgement
    public static let module = APIModule.speech
    public static let action = "stop"
    public init() {}
}

public struct VoiceInfo: Codable, Sendable, Equatable, Identifiable {
    /// The better ones have to be downloaded in System Settings.
    public enum Quality: String, Codable, Sendable, CaseIterable { case standard, enhanced, premium }

    public let id: String
    public let name: String
    /// Like `zh-CN`.
    public let language: String
    public let quality: Quality

    public init(id: String, name: String, language: String, quality: Quality) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }
}

public struct VoicesCommand: RemoteCommand, Codable {
    public typealias Response = [VoiceInfo]
    public static let module = APIModule.speech
    public static let action = "voices"
    public init() {}
}

public struct PickColorCommand: RemoteCommand, Codable {
    public static let module = APIModule.screenshot
    public static let action = "color"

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
}

// MARK: - User interface for other programs

/// What every question shows, whatever its answer looks like. As JSON, these are
/// members of the command itself.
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

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decode(String.self, forKey: .message)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        timeout = try container.decodeTimeout(.timeout)
    }
}

public struct ConfirmCommand: RemoteCommand, Codable {
    public static let module = APIModule.ui
    public static let action = "confirm"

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

    private enum CodingKeys: CodingKey { case buttons, cancelButton, canCancel, isDestructive }

    public init(from decoder: any Decoder) throws {
        question = try Question(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        buttons = try container.decode(.buttons, or: [])
        cancelButton = try container.decodeIfPresent(String.self, forKey: .cancelButton)
        canCancel = try container.decode(.canCancel, or: true)
        isDestructive = try container.decode(.isDestructive, or: false)
    }

    public func encode(to encoder: any Encoder) throws {
        try question.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(buttons, forKey: .buttons)
        try container.encodeIfPresent(cancelButton, forKey: .cancelButton)
        try container.encode(canCancel, forKey: .canCancel)
        try container.encode(isDestructive, forKey: .isDestructive)
    }
}

public struct InputCommand: RemoteCommand, Codable {
    public static let module = APIModule.ui
    public static let action = "input"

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

    private enum CodingKeys: CodingKey { case style, text, placeholder }

    public init(from decoder: any Decoder) throws {
        question = try Question(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        style = try container.decode(.style, or: .line)
        text = try container.decode(.text, or: "")
        placeholder = try container.decode(.placeholder, or: "")
    }

    public func encode(to encoder: any Encoder) throws {
        try question.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(style, forKey: .style)
        try container.encode(text, forKey: .text)
        try container.encode(placeholder, forKey: .placeholder)
    }
}

public struct ChooseCommand: RemoteCommand, Codable {
    public static let module = APIModule.ui
    public static let action = "choose"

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

    private enum CodingKeys: CodingKey { case choices, selected, allowsMultiple }

    public init(from decoder: any Decoder) throws {
        question = try Question(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        choices = try container.decode([String].self, forKey: .choices)
        selected = try container.decode(.selected, or: [])
        allowsMultiple = try container.decode(.allowsMultiple, or: false)
    }

    public func encode(to encoder: any Encoder) throws {
        try question.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(choices, forKey: .choices)
        try container.encode(selected, forKey: .selected)
        try container.encode(allowsMultiple, forKey: .allowsMultiple)
    }
}

// MARK: - Plugins

/// A plugin that the caller may use.
public struct PluginInfo: Codable, Sendable, Equatable {
    public struct Interface: Codable, Sendable, Equatable {
        public let name: String
        public let description: String?
        public let arguments: [Argument]

        public init(name: String, description: String?, arguments: [Argument] = []) {
            self.name = name
            self.description = description
            self.arguments = arguments
        }
    }

    /// Foo checks it before the plugin gets the call.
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

    /// Something that the user can start, also in the search of Foo.
    public struct Command: Codable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let description: String?

        public init(id: String, title: String, description: String? = nil) {
            self.id = id
            self.title = title
            self.description = description
        }
    }

    public let id: String
    public let name: String
    public let version: String?
    public let description: String?
    public let interfaces: [Interface]
    public let commands: [Command]

    public init(
        id: String, name: String, version: String?, description: String? = nil,
        interfaces: [Interface] = [], commands: [Command] = [],
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.interfaces = interfaces
        self.commands = commands
    }
}

public struct PluginListCommand: RemoteCommand, Codable {
    public typealias Response = [PluginInfo]
    public static let module = APIModule.plugin
    public static let action = "list"
    /// Nil for all of them.
    public let plugin: String?
    public init(plugin: String? = nil) {
        self.plugin = plugin
    }

    public var auditDetail: String? {
        plugin
    }
}

public struct PluginCallCommand: RemoteCommand, Codable {
    /// What the plugin has answered.
    public typealias Response = JSONValue
    public static let module = APIModule.plugin
    public static let action = "call"

    public let plugin: String
    public let interface: String
    public let arguments: JSONValue
    /// Gives up after this many seconds. Waiting until the plugin runs counts.
    public let timeout: Double?

    public init(plugin: String, interface: String, arguments: JSONValue = .object([:]), timeout: Double? = nil) {
        self.plugin = plugin
        self.interface = interface
        self.arguments = arguments
        self.timeout = timeout
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plugin = try container.decode(String.self, forKey: .plugin)
        interface = try container.decode(String.self, forKey: .interface)
        arguments = try container.decode(.arguments, or: .object([:]))
        timeout = try container.decodeTimeout(.timeout)
    }

    public var auditDetail: String? {
        "\(plugin) \(interface)"
    }
}

/// Runs a command of a plugin as the user would, but returns its answer.
public struct PluginRunCommand: RemoteCommand, Codable {
    public static let module = APIModule.plugin
    public static let action = "run"

    public struct Response: Codable, Sendable, Equatable {
        public let output: String
        public init(output: String) {
            self.output = output
        }
    }

    public let plugin: String
    public let command: String
    public init(plugin: String, command: String) {
        self.plugin = plugin
        self.command = command
    }

    public var auditDetail: String? {
        "\(plugin) \(command)"
    }
}

/// A plugin in the folder of Foo, for those who write it.
public struct PluginStatus: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case off, starting, running, failed
        /// The program or its folder is not the one that the user has agreed to.
        case changed
        /// It is on, but does not work with this version of Foo, or with the
        /// other plugins that it needs.
        case incompatible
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
    /// Where Foo has copied it from. Nil for a folder of the user.
    public let source: String?
    /// A later version that works with this Foo.
    public let update: String?

    public init(
        id: String, name: String?, version: String?, state: State, problem: String?, folder: String,
        source: String? = nil, update: String? = nil,
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.state = state
        self.problem = problem
        self.folder = folder
        self.source = source
        self.update = update
    }
}

public struct PluginStatusCommand: RemoteCommand, Codable {
    public typealias Response = [PluginStatus]
    public static let module = APIModule.plugin
    public static let action = "status"
    public init() {}
}

/// Something that a source offers.
public struct PluginListing: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let description: String?
    /// The latest one that works with this Foo.
    public let version: String?
    public let installed: String?
    /// Why there is no such version.
    public let problem: String?
    public let source: String

    public init(
        id: String, name: String, description: String?, version: String?, installed: String?, problem: String?,
        source: String,
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.installed = installed
        self.problem = problem
        self.source = source
    }
}

/// Looks for plugins in the sources of the user.
public struct PluginSearchCommand: RemoteCommand, Codable {
    public typealias Response = [PluginListing]
    public static let module = APIModule.plugin
    public static let action = "search"
    /// Every word has to appear. Nil for everything.
    public let text: String?
    public init(text: String?) {
        self.text = text
    }
}

/// Adds a plugin and everything that it needs. Nothing runs before the user
/// turns it on.
///
/// Exactly one of `plugin`, `path` and `url`.
public struct PluginInstallCommand: RemoteCommand, Codable {
    /// The one that was asked for comes first.
    public typealias Response = [PluginStatus]
    public static let module = APIModule.plugin
    public static let action = "install"

    /// The id of a plugin from a source.
    public let plugin: String?
    /// The name or the address of the source, if several have it.
    public let source: String?
    /// The latest one if left out.
    public let version: String?
    /// A folder, which stays where it is, or a zip file.
    public let path: String?
    /// A zip file.
    public let url: String?

    public init(plugin: String, source: String? = nil, version: String? = nil) {
        (self.plugin, self.source, self.version, path, url) = (plugin, source, version, nil, nil)
    }

    public init(path: String) {
        (plugin, source, version, self.path, url) = (nil, nil, nil, path, nil)
    }

    public init(url: String) {
        (plugin, source, version, path, self.url) = (nil, nil, nil, nil, url)
    }

    /// An address may contain something secret.
    public var auditDetail: String? {
        plugin ?? path ?? url.flatMap { URL(string: $0)?.host() }
    }
}

/// Updates plugins that are off. The user has to update the others in the
/// settings, because a caller could otherwise change what runs.
public struct PluginUpdateCommand: RemoteCommand, Codable {
    public struct Response: Codable, Sendable, Equatable {
        public let updated: [PluginStatus]
        /// The ones that wait for the user.
        public let waiting: [PluginStatus]
        public init(updated: [PluginStatus], waiting: [PluginStatus]) {
            self.updated = updated
            self.waiting = waiting
        }
    }

    public static let module = APIModule.plugin
    public static let action = "update"
    /// Nil for all of them.
    public let plugin: String?
    public init(plugin: String?) {
        self.plugin = plugin
    }

    public var auditDetail: String? {
        plugin
    }
}

/// Removes a plugin, but never its data.
public struct PluginUninstallCommand: RemoteCommand, Codable {
    public struct Response: Codable, Sendable, Equatable {
        public init() {}
    }

    public static let module = APIModule.plugin
    public static let action = "uninstall"
    public let plugin: String
    public init(plugin: String) {
        self.plugin = plugin
    }

    public var auditDetail: String? {
        plugin
    }
}

/// Starts a plugin again that the user has turned on.
public struct PluginRestartCommand: RemoteCommand, Codable {
    public typealias Response = PluginStatus
    public static let module = APIModule.plugin
    public static let action = "restart"
    public let plugin: String
    public init(plugin: String) {
        self.plugin = plugin
    }

    public var auditDetail: String? {
        plugin
    }
}

public struct PluginLogCommand: RemoteCommand, Codable {
    public static let module = APIModule.plugin
    public static let action = "log"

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

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plugin = try container.decode(String.self, forKey: .plugin)
        lines = try container.decode(.lines) { (1 ... 100_000).contains($0) } ?? 100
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

public struct RecordStartCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "start"

    public enum Target: Sendable, Equatable {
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

    private enum CodingKeys: CodingKey {
        case output, duration, framesPerSecond, capturesMicrophone, microphoneID, capturesSystemAudio
        case showsKeystrokes, showsClicks, showsCursor
    }

    public init(from decoder: any Decoder) throws {
        let fields = try TargetFields(from: decoder)
        target = switch fields.kind {
        case .area: fields.rect.map(Target.area) ?? .selectArea
        case .window: fields.window.map(Target.window) ?? .selectWindow
        case .screen: .screen(fields.display)
        case .scroll:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath + [TargetFields.CodingKeys.kind],
                debugDescription: "Only for screenshots.",
            ))
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        output = try container.decodeIfPresent(String.self, forKey: .output)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        framesPerSecond = try container.decodeIfPresent(Int.self, forKey: .framesPerSecond)
        capturesMicrophone = try container.decodeIfPresent(Bool.self, forKey: .capturesMicrophone)
        microphoneID = try container.decodeIfPresent(String.self, forKey: .microphoneID)
        capturesSystemAudio = try container.decodeIfPresent(Bool.self, forKey: .capturesSystemAudio)
        showsKeystrokes = try container.decodeIfPresent(Bool.self, forKey: .showsKeystrokes)
        showsClicks = try container.decodeIfPresent(Bool.self, forKey: .showsClicks)
        showsCursor = try container.decodeIfPresent(Bool.self, forKey: .showsCursor)
    }

    public func encode(to encoder: any Encoder) throws {
        let fields = switch target {
        case .selectArea: TargetFields(.area)
        case let .area(rect): TargetFields(.area, rect: rect)
        case .selectWindow: TargetFields(.window)
        case let .window(id): TargetFields(.window, window: id)
        case let .screen(id): TargetFields(.screen, display: id)
        }
        try fields.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(output, forKey: .output)
        try container.encodeIfPresent(duration, forKey: .duration)
        try container.encodeIfPresent(framesPerSecond, forKey: .framesPerSecond)
        try container.encodeIfPresent(capturesMicrophone, forKey: .capturesMicrophone)
        try container.encodeIfPresent(microphoneID, forKey: .microphoneID)
        try container.encodeIfPresent(capturesSystemAudio, forKey: .capturesSystemAudio)
        try container.encodeIfPresent(showsKeystrokes, forKey: .showsKeystrokes)
        try container.encodeIfPresent(showsClicks, forKey: .showsClicks)
        try container.encodeIfPresent(showsCursor, forKey: .showsCursor)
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

public struct PauseRecordingCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "pause"
    public init() {}
}

public struct ResumeRecordingCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "resume"
    public init() {}
}

public struct StopRecordingCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "stop"
    public init() {}
}

public struct DiscardRecordingCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "discard"
    public init() {}
}

/// Changes nothing. The state is `idle` when nothing is recorded.
public struct RecordingStatusCommand: RemoteCommand, Codable {
    public typealias Response = RecordingResult
    public static let module = APIModule.recording
    public static let action = "status"
    public init() {}
}

public struct ExportCommand: RemoteCommand, Codable {
    public static let module = APIModule.recording
    public static let action = "export"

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

    public var auditDetail: String? {
        "\(input) → \(output)"
    }
}

// MARK: - AI

/// A model that can be used with the accounts of the user.
public struct AIModel: Codable, Sendable, Equatable, Identifiable {
    /// In US dollars for a million tokens.
    public struct Cost: Codable, Sendable, Equatable {
        /// Replaces the prices of a request with a longer input.
        public struct Tier: Codable, Sendable, Equatable {
            public let inputTokensAbove: Int
            public let input: Double
            public let output: Double
            public let cacheRead: Double
            public let cacheWrite: Double
        }

        public let input: Double
        public let output: Double
        public let cacheRead: Double
        public let cacheWrite: Double
        public let tiers: [Tier]?
    }

    /// How long a provider keeps what it has read, in seconds, for the values of
    /// `cacheRetention`.
    public struct CacheLifetime: Codable, Sendable, Equatable {
        public let short: Double?
        public let long: Double?
    }

    /// `<provider>/<model>`. The part after the first slash may contain more of them.
    public let id: String
    public let name: String
    /// The name of the provider.
    public let provider: String
    /// In tokens. Nil if it is not known.
    public let contextWindow: Int?
    /// The longest answer in tokens, including the thoughts. Nil if it is not known.
    public let maxTokens: Int?
    public let readsImages: Bool
    /// The values of the option `reasoning` that the model knows. A model that
    /// always thinks has no “off”, and one that never does has nothing else.
    public let reasoning: [String]
    /// Nil if it is not known.
    public let cost: Cost?
    /// Nil if it is not known.
    public let cacheLifetime: CacheLifetime?

    public init(
        id: String, name: String, provider: String, contextWindow: Int? = nil, maxTokens: Int? = nil,
        readsImages: Bool = false, reasoning: [String] = ["off"], cost: Cost? = nil,
        cacheLifetime: CacheLifetime? = nil,
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.contextWindow = contextWindow
        self.maxTokens = maxTokens
        self.readsImages = readsImages
        self.reasoning = reasoning
        self.cost = cost
        self.cacheLifetime = cacheLifetime
    }

    /// Such as 128K or 1M. Nobody needs the exact number to choose a model.
    public static func format(tokens: Int) -> String {
        switch tokens {
        case ..<1000: "\(tokens)"
        case ..<1_000_000: "\(tokens / 1000)K"
        default:
            (Double(tokens / 100_000) / 10).formatted(.number.precision(.fractionLength(0 ... 1))
                .locale(Locale(identifier: "en_US"))) + "M"
        }
    }
}

public struct AIModelsCommand: RemoteCommand, Codable {
    public static let module = APIModule.ai
    public static let action = "models"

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
}

/// Sends a conversation to a model. Each event is one JSON object of pi-ai.
public struct AIStreamCommand: StreamingCommand {
    public typealias Response = Acknowledgement
    public static let module = APIModule.ai
    public static let action = "stream"

    public let request: AIRequest

    public init(json: Data) throws {
        request = try AIRequest(json: json)
    }

    public func json() -> Data {
        request.json
    }

    public var auditDetail: String? {
        request.auditDetail
    }
}

/// The same, but waits for the end of the answer.
public struct AICompleteCommand: RemoteCommand {
    /// The message of the model, in the format of pi-ai.
    public typealias Response = JSONValue
    public static let module = APIModule.ai
    public static let action = "complete"

    public let request: AIRequest

    public init(json: Data) throws {
        request = try AIRequest(json: json)
    }

    public func json() -> Data {
        request.json
    }

    public var auditDetail: String? {
        request.auditDetail
    }
}

/// JSON with `model`, `context`, `options` and `timeout`.
///
/// It stays as it is, because the order of the members of a tool means something
/// to a model. The sidecar checks everything but the timeout.
public struct AIRequest: Sendable, Equatable {
    private struct Header: Decodable {
        enum CodingKeys: CodingKey { case model, timeout }
        let model: String?
        let timeout: Double?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try container.decodeIfPresent(String.self, forKey: .model)
            timeout = try container.decodeTimeout(.timeout)
        }
    }

    public let json: Data
    /// Gives up after this many seconds.
    public let timeout: Double?
    /// Only something that can be the name of a model, because a caller may
    /// write anything there.
    let auditDetail: String?

    public init(json: Data) throws {
        let header = try JSONDecoder().decode(Header.self, from: json)
        self.json = json
        timeout = header.timeout
        let isName = header.model?.wholeMatch(of: /[\w.\-]+\/[\w.\-\/:@]{1,100}/) != nil
        auditDetail = isName ? header.model : nil
    }
}
