import CFNetwork
import FooCore
import FooProtocol
import Foundation
import Observation
import OSLog

/// A provider that the user can add an account for.
struct AIProvider: Codable, Identifiable, Equatable {
    /// Something that the provider asks for, such as a key.
    struct Field: Codable, Equatable {
        let label: String
        let isSecret: Bool
    }

    let id: String
    let name: String
    let fields: [Field]
}

/// Runs the sidecar while somebody needs it.
@Observable
final class AIService {
    /// How to start the sidecar.
    struct Program {
        let executable: () async throws -> String
        let arguments: [String]
        let log: URL
    }

    private struct Running {
        let process: SidecarProcess
        let connection: SidecarConnection
        let environment: [String: String]
    }

    private struct Nothing: Codable {}

    nonisolated static let logLimit = 5_000_000

    let accounts: AIAccounts
    var log: URL {
        program.log
    }

    @ObservationIgnored private let program: Program
    @ObservationIgnored private let version: String
    @ObservationIgnored private let idleTime: Duration
    @ObservationIgnored private var running: Running?
    @ObservationIgnored private var starting: Task<Running, any Error>?
    @ObservationIgnored private var activeCount = 0
    @ObservationIgnored private var idleTimer: Task<Void, any Error>?
    @ObservationIgnored private let logger = Logger(category: "ai")

    init(accounts: AIAccounts, program: Program, version: String, idleTime: Duration = .seconds(300)) {
        self.accounts = accounts
        self.program = program
        self.version = version
        self.idleTime = idleTime
    }

    var isRunning: Bool {
        running != nil
    }

    // MARK: Requests

    func providers() async throws -> [AIProvider] {
        try await request("providers", Nothing())
    }

    func models() async throws -> [AIModel] {
        try await request("models", Nothing())
    }

    /// `values` belong to the fields of the provider.
    func signIn(to provider: String, with values: [String]) async throws {
        struct Parameters: Encodable {
            let provider: String
            let values: [String]
        }
        let _: Nothing? = try await request("login", Parameters(provider: provider, values: values))
    }

    /// The running sidecar has to know about a change of the servers.
    func endpointsDidChange() async throws {
        guard let running else { return }
        try await configure(running.connection)
    }

    func stream(
        _ request: String, defaultModel: String?, onEvent: (String) async throws -> Void,
    ) async throws {
        struct Parameters: Encodable {
            let request: String
            let defaultModel: String?
        }
        let _: Nothing? = try await self.request(
            "stream", Parameters(request: request, defaultModel: defaultModel), onEvent: onEvent,
        )
    }

    private func request<Response: Decodable>(
        _ method: String, _ parameters: some Encodable, onEvent: (String) async throws -> Void = { _ in },
    ) async throws -> Response {
        activeCount += 1
        idleTimer?.cancel()
        defer {
            activeCount -= 1
            if activeCount == 0 { stopWhenIdle() }
        }
        let connection = try await start().connection
        try Task.checkCancellation()
        return try await connection.request(method, parameters, onEvent: onEvent)
    }

    // MARK: Process

    func stop() async {
        idleTimer?.cancel()
        starting?.cancel()
        guard let running else { return }
        self.running = nil
        running.connection.close()
        await running.process.stop()
    }

    private func stopWhenIdle() {
        idleTimer = Task { [idleTime] in
            try await Task.sleep(for: idleTime)
            // A request may have come in just as the time was up.
            if activeCount == 0 { await stop() }
        }
    }

    private func start() async throws -> Running {
        if let running {
            // A new proxy counts only for a new process. Others may still use the old one.
            if activeCount > 1 || running.environment == Self.environment() { return running }
            await stop()
        }
        let task = starting ?? Task { try await launch() }
        starting = task
        defer { starting = nil }
        return try await task.value
    }

    private func launch() async throws -> Running {
        let executable = try await program.executable()
        try Task.checkCancellation()
        try prepareLog()
        let environment = Self.environment()
        let process: SidecarProcess
        do {
            process = try SidecarProcess(.init(
                executable: executable, arguments: program.arguments, environment: environment,
                folder: program.log.deletingLastPathComponent(), output: program.log, hasChannel: true,
            ))
        } catch {
            throw FooError.failed(tr("The program for AI models cannot be started."))
        }
        let ended = FooError.failed(tr("The program for AI models has ended. See its log in Foo › Settings › AI."))
        let connection = SidecarConnection(process.channel!, ended: ended) { [accounts] method, line, _ in
            try SidecarConnection.json(Self.answer(method, line, accounts))
        }
        let running = Running(process: process, connection: connection, environment: environment)
        Task {
            let exit = await process.waitForExit()
            connection.close()
            // Somebody else may have started it again in the meantime.
            guard self.running?.process === process else { return }
            self.running = nil
            logger.error("The sidecar ended: \(String(describing: exit), privacy: .public)")
        }
        do {
            try await configure(connection)
            try Task.checkCancellation()
        } catch {
            connection.close()
            await process.stop()
            throw error
        }
        self.running = running
        return running
    }

    private func configure(_ connection: SidecarConnection) async throws {
        struct Parameters: Encodable {
            struct Endpoint: Encodable {
                let id: String
                let name: String
                let baseURL: String
                let models: [AIEndpoint.Model]
            }

            let version: String
            let isChinese: Bool
            let endpoints: [Endpoint]
        }
        let _: Nothing? = try await connection.request("configure", Parameters(
            version: version, isChinese: Localization.shared.locale.language.languageCode == .chinese,
            endpoints: accounts.endpoints.map {
                .init(id: $0.id, name: $0.name, baseURL: $0.baseURL, models: $0.models)
            },
        ))
    }

    /// The sidecar keeps no credentials. It asks for them with every request.
    private static func answer(_ method: String, _ line: Data, _ accounts: AIAccounts) throws -> any Encodable {
        struct Parameters: Decodable {
            let provider: String
            let credential: JSONValue?
        }
        if accounts.problem != nil { accounts.load() }
        if let problem = accounts.problem { throw FooError.failed(problem) }
        switch method {
        case "credentials.list": return accounts.infos
        case "credentials.read":
            return try accounts.credential(for: SidecarConnection.parameters(Parameters.self, in: line).provider)
        case "credentials.write":
            let parameters = try SidecarConnection.parameters(Parameters.self, in: line)
            try accounts.setCredential(parameters.credential, for: parameters.provider)
            return JSONValue.null
        default: throw FooError.invalid(method)
        }
    }

    // MARK: Environment

    /// A fixed list, so that no key from the environment of Foo gets through.
    static func environment(proxies: [String: Any]? = nil) -> [String: String] {
        let base = [
            "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8",
            "PATH": "/usr/bin:/bin", "DO_NOT_TRACK": "1",
        ]
        let system = proxies ?? CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:]
        return base.merging(proxyVariables(system)) { $1 }
    }

    /// Bun does not read the proxies in System Settings.
    private static func proxyVariables(_ settings: [String: Any]) -> [String: String] {
        var variables: [String: String] = [:]
        for kind in ["HTTP", "HTTPS"] {
            guard settings["\(kind)Enable"] as? Int == 1, let host = settings["\(kind)Proxy"] as? String,
                  let port = settings["\(kind)Port"] as? Int else { continue }
            // The connection to the proxy itself is never encrypted.
            variables["\(kind)_PROXY"] = "http://\(host.contains(":") ? "[\(host)]" : host):\(port)"
        }
        guard !variables.isEmpty else { return [:] }
        let exceptions = (settings["ExceptionsList"] as? [String] ?? []).map { $0.trimmingPrefix("*") }
        // Otherwise the proxy would get the requests to servers on this Mac.
        variables["NO_PROXY"] = (["localhost", "127.0.0.1", "::1"] + exceptions.map(String.init))
            .joined(separator: ",")
        return variables
    }

    private func prepareLog() throws {
        try FileManager.default.createDirectory(
            at: program.log.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700],
        )
        let path = program.log.path(percentEncoded: false)
        let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int
        if let size, size > Self.logLimit { truncate(path, 0) }
    }
}
