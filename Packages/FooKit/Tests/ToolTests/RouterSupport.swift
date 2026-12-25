@testable import FooCore
import FooProtocol
import Foundation

/// Stands in for the keychain.
final class MemoryStorage: SecretStorage {
    var data: Data?
    var failure: FooError?

    func load() throws -> Data? {
        if let failure { throw failure }
        return data
    }

    func save(_ data: Data) throws {
        self.data = data
        failure = nil
    }
}

extension RemoteRouter {
    /// What a caller gets that sends this command.
    func send<Command: RemoteCommand>(
        _ command: Command, from caller: RemoteCaller = .commandLine(nil), emit: @escaping Emit = { _ in },
    ) async throws -> Command.Response {
        let json = try WireFormat.encoder().encode(command)
        switch await respond(to: Command.name, json, from: caller, emit: emit) {
        case let .result(json): return try WireFormat.decoder().decode(Command.Response.self, from: json)
        case let .failure(error): throw error
        case .event: throw RemoteError(.failed, "An event is not an answer.")
        }
    }
}
