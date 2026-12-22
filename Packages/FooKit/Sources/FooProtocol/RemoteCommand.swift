import Foundation

/// A request the command line tool can send to the app.
///
/// Each tool declares its own commands. The transport knows only the name and
/// never needs to change when a tool is added.
public protocol RemoteCommand: Codable, Sendable {
    associatedtype Response: Codable & Sendable
    static var name: String { get }
}

public enum WireFormat {
    /// Raised only when an old client and a new app could misunderstand each other.
    public static let version = 1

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

/// The part of a request that can be read before its command is known.
public struct RequestHeader: Codable, Sendable {
    public let version: Int
    public let command: String
}

public struct RequestEnvelope<Command: RemoteCommand>: Codable, Sendable {
    public let version: Int
    public let command: String
    public let payload: Command

    public init(_ payload: Command) {
        self.version = WireFormat.version
        self.command = Command.name
        self.payload = payload
    }
}

public struct ResponseEnvelope<Response: Codable & Sendable>: Codable, Sendable {
    public let result: Response?
    public let error: RemoteError?

    public init(result: Response) {
        self.result = result
        self.error = nil
    }

    public init(error: RemoteError) {
        self.result = nil
        self.error = error
    }

    public func get() throws -> Response {
        if let error { throw error }
        guard let result else { throw RemoteError(.failed, "Empty response") }
        return result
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
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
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
        case .invalidRequest: 64
        }
    }
}

/// The response of a command that returns nothing.
public struct Acknowledgement: Codable, Sendable {
    public init() {}
}
