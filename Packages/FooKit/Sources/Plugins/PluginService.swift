import FooCore
import Foundation
import Observation
import OSLog

/// Runs the program of one plugin and starts it again when it crashes.
@Observable
final class PluginService {
    enum State: Equatable {
        case stopped
        case starting
        case running(PluginEndpoint)
        /// Nothing happens until the user starts it again.
        case failed(String)
    }

    struct Timing {
        /// How long the program may take until it listens.
        var ready = Duration.seconds(30)
        var poll = Duration.milliseconds(100)
        var grace = Duration.seconds(5)
        /// The pauses before each new attempt.
        var retries: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16)]
        /// After this time, a crash has nothing to do with the ones before.
        var stable = Duration.seconds(60)
    }

    /// What the store decides and remembers.
    struct Host {
        let storage: PluginStorage
        let path: () async -> String
        let choosePort: () async -> UInt16?
        /// Access to Foo for one run, if the plugin has asked for something.
        let grant: () async throws -> PluginAPI.Access?
        let withdraw: (PluginAPI.Access) -> Void
        let didLaunch: (ProcessIdentity?) -> Void
    }

    let id: String
    let command: [String]
    let folder: URL
    private(set) var state = State.stopped
    /// How the program has ended since `start`, while more attempts follow.
    private(set) var crash: String?

    @ObservationIgnored private let host: Host
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var supervisor: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(category: "plugins")

    init(id: String, command: [String], folder: URL, host: Host, timing: Timing = Timing()) {
        self.id = id
        self.command = command
        self.folder = folder
        self.host = host
        self.timing = timing
    }

    // MARK: Control

    /// `prepare` runs first, for example to end what still uses the port.
    func start(after prepare: @escaping () async -> Void = {}) {
        guard supervisor == nil else { return }
        state = .starting
        crash = nil
        supervisor = Task {
            await prepare()
            await supervise()
        }
    }

    func stop() async {
        guard let supervisor else { return }
        supervisor.cancel()
        await supervisor.value
        // Someone else may have started it again in the meantime.
        guard self.supervisor == supervisor else { return }
        self.supervisor = nil
        state = .stopped
    }

    func restart() async {
        await stop()
        start()
    }

    /// Waits while the program is starting.
    func endpoint(until deadline: ContinuousClock.Instant?) async throws -> PluginEndpoint {
        while true {
            switch state {
            case let .running(endpoint): return endpoint
            case let .failed(message): throw FooError.failed(message)
            case .stopped: throw FooError.failed(tr("The plugin is not running."))
            case .starting: break
            }
            if let deadline, deadline <= .now { throw FooError.failed(tr("The plugin did not answer in time.")) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Waits only for the first attempt, so that a developer soon knows about a crash.
    func firstStart() async throws {
        while state == .starting {
            if let crash { throw FooError.failed(crash) }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await endpoint(until: nil)
    }

    // MARK: Supervision

    private func supervise() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let (exit, lifetime) = try await run()
                if Task.isCancelled { return }
                logger.error("\(self.id, privacy: .public) ended: \(String(describing: exit), privacy: .public)")
                if lifetime >= timing.stable { failures = 0 }
                guard failures < timing.retries.count else {
                    state = .failed(Self.describe(exit, isFinal: true))
                    return
                }
                state = .starting
                crash = Self.describe(exit, isFinal: false)
                try await Task.sleep(for: timing.retries[failures])
                failures += 1
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
                return
            }
        }
    }

    /// Runs the program once. Throws when another attempt would not help.
    private func run() async throws -> (exit: SidecarProcess.Exit, lifetime: Duration) {
        let path = await host.path()
        guard let executable = PluginEnvironment.executable(command[0], in: folder, path: path) else {
            throw FooError.failed(tr("The program “\(command[0])” was not found."))
        }
        guard let port = await host.choosePort() else { throw FooError.failed(tr("There is no free port.")) }
        try Task.checkCancellation()
        try host.storage.prepare()

        let endpoint = PluginEndpoint(port: port, secret: Self.makeSecret())
        let access = try await host.grant()
        defer { access.map(host.withdraw) }
        try Task.checkCancellation()
        let process: SidecarProcess
        do {
            process = try SidecarProcess(.init(
                executable: executable, arguments: Array(command.dropFirst()),
                environment: PluginEnvironment.variables(
                    path: path, port: port, secret: endpoint.secret, data: host.storage.data, access: access,
                ),
                folder: folder, output: host.storage.log,
            ), grace: timing.grace)
        } catch {
            throw FooError.failed(Self.describe(error))
        }
        host.didLaunch(process.identity)
        defer { host.didLaunch(nil) }

        return try await withTaskCancellationHandler {
            let start = ContinuousClock.now
            let watcher = Task { try await watch(process, endpoint) }
            let exit = await process.waitForExit()
            watcher.cancel()
            // Tells apart a crash and a program that was too slow.
            if case let .failure(error) = await watcher.result, !FooError.isCancellation(error) { throw error }
            return (exit, start.duration(to: .now))
        } onCancel: {
            Task { await process.stop() }
        }
    }

    /// Notices when the program listens, and keeps its log small.
    private func watch(_ process: SidecarProcess, _ endpoint: PluginEndpoint) async throws {
        let deadline = ContinuousClock.now + timing.ready
        while await !LocalPort.isListening(endpoint.port) {
            guard ContinuousClock.now < deadline else {
                await process.stop()
                throw FooError.failed(tr("The program does not listen on the port in PORT."))
            }
            try await Task.sleep(for: timing.poll)
        }
        try Task.checkCancellation()
        state = .running(endpoint)
        while true {
            try await Task.sleep(for: .seconds(60))
            host.storage.trimLog()
        }
    }

    private static func makeSecret() -> String {
        // The system generator is suitable for secrets.
        (0 ..< 4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
    }

    private static func describe(_ exit: SidecarProcess.Exit, isFinal: Bool) -> String {
        switch exit {
        case let .status(status):
            isFinal ? tr("The program keeps ending with status \(Int(status)).")
                : tr("The program ended with status \(Int(status)).")
        case let .signal(signal):
            isFinal ? tr("The program keeps ending with signal \(Int(signal)).")
                : tr("The program ended with signal \(Int(signal)).")
        }
    }

    private static func describe(_ failure: SidecarProcess.Failure) -> String {
        switch failure {
        case .cannotDisclaim: tr("This version of macOS cannot run plugins without the permissions of Foo.")
        case let .system(code): String(cString: strerror(code))
        }
    }
}
