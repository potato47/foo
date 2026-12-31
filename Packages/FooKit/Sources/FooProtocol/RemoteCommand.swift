import Foundation

/// A request that another program can send to the app.
///
/// Each tool declares its own commands. The transport knows only the name and
/// never needs to change when a tool is added.
public protocol RemoteCommand: Sendable {
    associatedtype Response: Codable & Sendable
    /// What the caller must be allowed to use.
    static var module: APIModule { get }
    /// The rest of the name, after the module.
    static var action: String { get }
    /// Only for commands that tell nothing about the user.
    static var isAlwaysAllowed: Bool { get }
    /// Whether the list of calls contains it. Failures always appear there.
    static var isRecorded: Bool { get }
    /// The plugin that the command uses. A plugin may always use itself, so only
    /// commands that need no more trust than that name one.
    var targetPlugin: String? { get }
    /// What the list of calls shows besides the name. It is stored on disk, so
    /// it must not contain anything private, like text the user has entered.
    var auditDetail: String? { get }

    /// The public format. Members with a default can be left out.
    init(json: Data) throws
    func json() throws -> Data
}

public extension RemoteCommand where Self: Codable {
    init(json: Data) throws {
        self = try WireFormat.decoder().decode(Self.self, from: json)
    }

    func json() throws -> Data {
        try WireFormat.encoder().encode(self)
    }
}

public extension RemoteCommand {
    /// Also the address in the API, with slashes instead of dots.
    static var name: String {
        "\(module.rawValue).\(action)"
    }

    static var isAlwaysAllowed: Bool {
        false
    }

    static var isRecorded: Bool {
        true
    }

    var targetPlugin: String? {
        nil
    }

    var auditDetail: String? {
        nil
    }
}

/// A command that sends events before its response, for example text while it is
/// being written. Each event is one JSON object, which Foo only passes on.
public protocol StreamingCommand: RemoteCommand {}

public enum WireFormat {
    /// Raised only when an old client and a new app could misunderstand each other.
    public static let version = 2

    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// The first line of a request from the command line tool. The command follows as
/// JSON on the next line, so that it can be read once its type is known.
public struct RequestHeader: Codable, Sendable {
    public let version: Int
    public let command: String
    public let caller: CallerInfo?

    static func request(_ command: some RemoteCommand, caller: CallerInfo?) throws -> Data {
        let header = Self(version: WireFormat.version, command: type(of: command).name, caller: caller)
        return try WireFormat.encoder().encode(header) + Data("\n".utf8) + command.json()
    }

    /// Also reads the header of a version with another format.
    public static func split(_ request: Data) throws -> (header: Self, command: Data) {
        let lines = request.split(separator: UInt8(ascii: "\n"), maxSplits: 1)
        let header = try WireFormat.decoder().decode(Self.self, from: lines.first ?? Data())
        return (header, lines.count > 1 ? lines[1] : Data())
    }
}

/// One message of an answer. Any number of events come first, and exactly one of
/// the others at the end. Events and results are JSON.
public enum Reply: Sendable, Equatable {
    case event(Data)
    case result(Data)
    case failure(RemoteError)

    /// Written by hand, so that nothing has to read the JSON inside again.
    public var frame: Data {
        switch self {
        case let .event(json): Self.wrap("event", json)
        case let .result(json): Self.wrap("result", json)
        case let .failure(error): ErrorBody(error).data
        }
    }

    public init(frame: Data) throws {
        if let json = Self.unwrap("event", frame) {
            self = .event(json)
        } else if let json = Self.unwrap("result", frame) {
            self = .result(json)
        } else {
            self = try .failure(WireFormat.decoder().decode(ErrorBody.self, from: frame).error)
        }
    }

    private static func wrap(_ key: String, _ json: Data) -> Data {
        Data("{\"\(key)\":".utf8) + json + Data("}".utf8)
    }

    private static func unwrap(_ key: String, _ frame: Data) -> Data? {
        let start = Data("{\"\(key)\":".utf8)
        return frame.starts(with: start) ? Data(frame.dropFirst(start.count).dropLast()) : nil
    }
}

/// How a failure looks as JSON.
public struct ErrorBody: Codable, Sendable {
    public let error: RemoteError

    public init(_ error: RemoteError) {
        self.error = error
    }

    public var data: Data {
        // It contains only texts, so encoding cannot fail.
        try! WireFormat.encoder().encode(self)
    }
}

/// A failure with a stable code, so that scripts can react to it.
public struct RemoteError: Error, Codable, Sendable, Equatable, LocalizedError {
    public enum Code: String, Codable, Sendable {
        case failed
        case cancelled
        case permissionDenied
        case unavailable
        case invalidRequest
        /// The user has not opened this module to the caller.
        case notAllowed
    }

    /// What a caller can do about a failure of an AI model. Without one, the same
    /// request would most likely fail again.
    public enum Reason: String, Codable, Sendable {
        /// The conversation is too long for the model.
        case contextOverflow
        /// Too many requests, or a problem of the provider. It may work a little later.
        case temporary
    }

    public let code: Code
    public let message: String
    public let reason: Reason?

    public init(_ code: Code, _ message: String, reason: Reason? = nil) {
        self.code = code
        self.message = message
        self.reason = reason
    }

    public var errorDescription: String? {
        message
    }

    /// Process exit status of the command line tool.
    public var exitStatus: Int32 {
        switch code {
        case .failed: 1
        case .cancelled: 3
        case .permissionDenied: 4
        case .unavailable: 5
        case .notAllowed: 6
        case .invalidRequest: 64
        }
    }
}

/// The response of a command that returns nothing.
public struct Acknowledgement: Codable, Sendable {
    public init() {}
}
