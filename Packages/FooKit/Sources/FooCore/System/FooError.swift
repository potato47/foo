import FooProtocol
import Foundation
import OSLog

/// An error that can be shown to the user and sent to the command line tool.
public nonisolated struct FooError: LocalizedError {
    public let code: RemoteError.Code
    public let errorDescription: String?
    /// The permission that is missing, to offer a way to System Settings.
    public let permission: Permission?

    private init(_ code: RemoteError.Code, _ message: String, permission: Permission? = nil) {
        self.code = code
        self.errorDescription = message
        self.permission = permission
    }

    @MainActor public static var cancelled: FooError {
        FooError(.cancelled, tr("Cancelled"))
    }

    @MainActor public static func permissionDenied(_ permission: Permission) -> FooError {
        let title = permission.title
        return FooError(
            .permissionDenied,
            tr("Foo needs the “\(title)” permission. Turn it on in System Settings › Privacy & Security."),
            permission: permission,
        )
    }

    public static func invalid(_ message: String) -> FooError {
        FooError(.invalidRequest, message)
    }

    public static func failed(_ message: String) -> FooError {
        FooError(.failed, message)
    }

    public static func notAllowed(_ message: String) -> FooError {
        FooError(.notAllowed, message)
    }

    public static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? FooError)?.code == .cancelled
    }
}

extension RemoteError {
    @MainActor init(_ error: any Error) {
        switch error {
        case let error as RemoteError: self = error
        case let error as FooError: self.init(error.code, error.localizedDescription)
        case is CancellationError: self.init(.cancelled, FooError.cancelled.localizedDescription)
        default: self.init(.failed, error.localizedDescription)
        }
    }

    /// For what somebody else has asked for. JSON of the wrong form is their mistake.
    @MainActor init(answering error: any Error) {
        if let error = error as? DecodingError {
            self.init(.invalidRequest, error.explanation(notJSON: tr("The request is not valid JSON.")))
        } else {
            self.init(error)
        }
    }
}

public extension Logger {
    nonisolated init(category: String) {
        self.init(subsystem: "dev.semicoder.foo", category: category)
    }
}
