import CoreGraphics
import Foundation

// MARK: - Shared values

/// A rectangle in points, in the global display space: the origin is the
/// top-left corner of the main display.
public struct ScreenRect: Codable, Sendable, Equatable {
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

        public init(version: String, processID: Int32, permissions: [String: Bool], recording: RecordingStatus) {
            self.version = version
            self.processID = processID
            self.permissions = permissions
            self.recording = recording
        }
    }

    public init() {}
}

public struct OpenSettingsCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "settings.open"
    /// The page that was open last when nil.
    public let page: String?
    public init(page: String?) {
        self.page = page
    }
}

public struct ShowPanelCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "panel.show"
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

public struct ConfigGetCommand: RemoteCommand {
    public typealias Response = [SettingEntry]
    public static let name = "config.get"
    /// All settings when nil.
    public let key: String?
    public init(key: String?) {
        self.key = key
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
}

public struct ListWindowsCommand: RemoteCommand {
    public typealias Response = [WindowInfo]
    public static let name = "list.windows"
    public init() {}
}

public struct ListMicrophonesCommand: RemoteCommand {
    public typealias Response = [MicrophoneInfo]
    public static let name = "list.microphones"
    public init() {}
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
}

public struct PinCommand: RemoteCommand {
    public typealias Response = Acknowledgement
    public static let name = "pin"
    public let path: String
    public init(path: String) {
        self.path = path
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
}
