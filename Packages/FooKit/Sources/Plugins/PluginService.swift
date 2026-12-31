import FooCore
import FooProtocol
import Foundation
import Observation
import OSLog

/// Runs the program of one plugin, keeps what it registers, and starts it again
/// when it crashes.
@Observable
final class PluginService {
    enum State: Equatable {
        case stopped
        case starting
        case running
        /// Nothing happens until the user starts it again.
        case failed(String)
    }

    struct Timing {
        /// How long the program may take until it is ready.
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
        let sdk: URL
        /// Fails when somebody has changed the files that Foo has copied.
        let check: () async throws -> Void
        let path: () async -> String
        /// The program to use instead of looking for the first word of `command`.
        let runtime: (() async throws -> String)?
        let choosePort: () async -> UInt16?
        let didLaunch: (ProcessIdentity?) -> Void
        /// Requests of the program that need more than this service.
        let answer: SidecarConnection.Handler
        let tell: (Event) -> Void
    }

    enum Event {
        /// The program begins to register everything again.
        case began
        /// The program has registered everything.
        case ready
        case offersChanged
        case ended
    }

    let id: String
    let command: [String]
    let folder: URL
    private(set) var state = State.stopped
    /// How the program has ended since `start`, while more attempts follow.
    private(set) var crash: String?
    private(set) var offers = PluginOffers()
    /// The server of the plugin, if it has one that listens.
    private(set) var endpoint: PluginEndpoint?

    @ObservationIgnored private let host: Host
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var supervisor: Task<Void, Never>?
    @ObservationIgnored private var connection: SidecarConnection?
    /// Looks whether the server listens.
    @ObservationIgnored private var search: Task<Void, any Error>?
    /// Why the program itself does not want to go on.
    @ObservationIgnored private var refusal: String?
    @ObservationIgnored private let logger = Logger(category: "plugins")

    init(id: String, command: [String], folder: URL, host: Host, timing: Timing = Timing()) {
        self.id = id
        self.command = command
        self.folder = folder
        self.host = host
        self.timing = timing
    }

    var isReady: Bool {
        state == .running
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
        // New requests wait for the next run.
        state = .starting
        await stop()
        start()
    }

    /// Waits while the program is starting.
    func ready(until deadline: ContinuousClock.Instant? = nil) async throws -> SidecarConnection {
        while true {
            switch state {
            case .running: if let connection { return connection }
            case let .failed(message): throw FooError.failed(message)
            case .stopped: throw FooError.failed(tr("The plugin is not running."))
            case .starting: break
            }
            if let deadline, deadline <= .now { throw FooError.failed(tr("The plugin did not answer in time.")) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Waits only for the first attempt, so that a developer soon knows about a crash.
    func firstStart() async throws {
        while state == .starting {
            if let crash { throw FooError.failed(crash) }
            try await Task.sleep(for: .milliseconds(20))
        }
        _ = try await ready()
    }

    /// Asks the program. Waits until it runs.
    func request<Response: Decodable & Sendable>(
        _ method: String, _ parameters: some Encodable, until deadline: ContinuousClock.Instant? = nil,
    ) async throws -> Response {
        let connection = try await ready(until: deadline)
        let work = Task { try await connection.request(method, parameters) as Response }
        var isLate = false
        let timer = deadline.map { deadline in
            Task {
                try await Task.sleep(until: deadline)
                isLate = true
                work.cancel()
            }
        }
        defer { timer?.cancel() }
        do {
            return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch {
            if isLate { throw FooError.failed(tr("The plugin did not answer in time.")) }
            throw error
        }
    }

    // MARK: Requests of the program

    private struct Name: Decodable {
        let id: String
    }

    private func answer(
        _ method: String, _ line: Data, _ emit: @escaping SidecarConnection.Emit,
    ) async throws -> Data {
        func read<Value: Decodable>(_: Value.Type = Value.self) throws -> Value {
            try SidecarConnection.parameters(Value.self, in: line)
        }
        switch method {
        case "command.add": try offers.commands.add(read())
        case "command.remove": try offers.commands.remove(read(Name.self).id)
        case "interface.add": try offers.interfaces.add(read())
        case "interface.remove": try offers.interfaces.remove(read(Name.self).id)
        case "tray.add":
            let tray: PluginTray = try read()
            if let content = tray.view?.content { try content.check(in: folder) }
            try offers.trays.add(tray)
        case "tray.remove": try offers.trays.remove(read(Name.self).id)
        case "ready":
            offers.finish()
            state = .running
            host.tell(.ready)
            return Self.nothing
        case "fail":
            struct Reason: Decodable {
                let message: String
            }
            refusal = try read(Reason.self).message
            return Self.nothing
        case "port": return try await SidecarConnection.json(openPort())
        default: return try await host.answer(method, line, emit)
        }
        host.tell(.offersChanged)
        return Self.nothing
    }

    static let nothing = Data("null".utf8)

    private struct Port: Encodable {
        let port: UInt16
        let secret: String
    }

    /// The program is about to listen. The port and the secret stay for this run.
    private func openPort() async throws -> Port {
        if let port { return port }
        guard let number = await host.choosePort() else { throw FooError.failed(tr("There is no free port.")) }
        let port = Port(port: number, secret: Self.makeSecret())
        self.port = port
        search = Task { [timing] in
            while await !LocalPort.isListening(number) {
                try await Task.sleep(for: timing.poll)
            }
            try Task.checkCancellation()
            endpoint = PluginEndpoint(port: number, secret: port.secret)
        }
        return port
    }

    @ObservationIgnored private var port: Port?

    private static func makeSecret() -> String {
        // The system generator is suitable for secrets.
        (0 ..< 4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
    }

    // MARK: Supervision

    private func supervise() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let (exit, lifetime) = try await run()
                if Task.isCancelled { return }
                logger.error("\(self.id, privacy: .public) ended: \(String(describing: exit), privacy: .public)")
                if let refusal { return fail(refusal) }
                if lifetime >= timing.stable { failures = 0 }
                guard failures < timing.retries.count else { return fail(Self.describe(exit, isFinal: true)) }
                state = .starting
                crash = Self.describe(exit, isFinal: false)
                try await Task.sleep(for: timing.retries[failures])
                failures += 1
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
                return
            }
        }
    }

    private func fail(_ reason: String) {
        state = .failed(reason)
        offers = PluginOffers()
        host.tell(.ended)
    }

    /// Runs the program once. Throws when another attempt would not help.
    private func run() async throws -> (exit: SidecarProcess.Exit, lifetime: Duration) {
        try await host.check()
        let path = await host.path()
        guard let executable = try await runtime()
            ?? PluginEnvironment.executable(command[0], in: folder, path: path) else {
            throw FooError.failed(tr("The program “\(command[0])” was not found."))
        }
        try Task.checkCancellation()
        try host.storage.prepare()

        let process: SidecarProcess
        do {
            process = try SidecarProcess(.init(
                executable: executable, arguments: Array(command.dropFirst()),
                environment: PluginEnvironment.variables(path: path, data: host.storage.data, sdk: host.sdk),
                folder: folder, output: host.storage.log, hasChannel: true,
            ), grace: timing.grace)
        } catch {
            throw FooError.failed(Self.describe(error))
        }
        host.didLaunch(process.identity)
        refusal = nil
        offers.begin()
        host.tell(.began)
        let connection = SidecarConnection(
            process.channel!, ended: .failed(tr("The program of the plugin has ended.")),
        ) { [weak self] method, line, emit in
            guard let self else { throw CancellationError() }
            return try await answer(method, line, emit)
        }
        self.connection = connection
        defer {
            search?.cancel()
            (self.connection, port, endpoint) = (nil, nil, nil)
            connection.close()
            host.didLaunch(nil)
        }

        return try await withTaskCancellationHandler {
            let start = ContinuousClock.now
            let watcher = Task { try await watch(process) }
            let exit = await process.waitForExit()
            watcher.cancel()
            // Tells apart a crash and a program that was too slow.
            if case let .failure(error) = await watcher.result, !FooError.isCancellation(error) { throw error }
            return (exit, start.duration(to: .now))
        } onCancel: {
            Task { await process.stop() }
        }
    }

    /// The first use may download it. Tries again without a network, which may
    /// not be there yet after a login.
    private func runtime() async throws -> String? {
        guard let runtime = host.runtime else { return nil }
        for pause in timing.retries {
            do {
                let program = try await runtime()
                crash = nil
                return program
            } catch let error as URLError {
                crash = error.localizedDescription
                try await Task.sleep(for: pause)
            }
        }
        return try await runtime()
    }

    /// Notices when the program does not get ready, and keeps its log small.
    private func watch(_ process: SidecarProcess) async throws {
        try await Task.sleep(for: timing.ready)
        guard state == .running else {
            await process.stop()
            throw FooError.failed(tr("The program has not called “\("foo.ready()")” in time."))
        }
        while true {
            try await Task.sleep(for: .seconds(60))
            host.storage.trimLog()
        }
    }

    static func describe(_ exit: SidecarProcess.Exit, isFinal: Bool) -> String {
        switch exit {
        case let .status(status):
            isFinal ? tr("The program keeps ending with status \(Int(status)).")
                : tr("The program ended with status \(Int(status)).")
        case let .signal(signal):
            isFinal ? tr("The program keeps ending with signal \(Int(signal)).")
                : tr("The program ended with signal \(Int(signal)).")
        }
    }

    static func describe(_ failure: SidecarProcess.Failure) -> String {
        switch failure {
        case .cannotDisclaim: tr("This version of macOS cannot run plugins without the permissions of Foo.")
        case let .system(code): String(cString: strerror(code))
        }
    }
}

extension PluginContent {
    /// The author gets to know at once what would only be an empty window.
    func check(in folder: URL) throws {
        guard case let .file(name) = self else { return }
        let path = folder.appending(path: name).path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            throw FooError.invalid(tr("“\(name)” does not exist."))
        }
    }
}

// MARK: - What others ask for

extension PluginService {
    /// An answer has to fit into one message to the command line tool.
    static let maximumLength = 4_000_000

    private struct Call: Encodable {
        let name: String
        let arguments: JSONValue
    }

    /// Runs an interface, for `foo plugin call`.
    func call(
        _ name: String, _ arguments: JSONValue, until deadline: ContinuousClock.Instant? = nil,
    ) async throws -> JSONValue {
        // It may still be missing while the program starts.
        _ = try await ready(until: deadline)
        guard let interface = offers.interfaces[name] else {
            throw FooError.invalid(tr("The plugin “\(id)” has no interface “\(name)”."))
        }
        let call = try Call(name: name, arguments: interface.complete(arguments))
        let answer: JSONValue = try await request("interface.run", call, until: deadline)
        guard try WireFormat.encoder().encode(answer).count <= Self.maximumLength else {
            throw FooError.failed(tr("The answer of the plugin is too long."))
        }
        return answer
    }

    /// Runs what a page of the plugin asks for.
    func invoke(_ name: String, _ arguments: JSONValue) async throws -> JSONValue {
        _ = try await ready()
        if offers.interfaces[name] != nil { return try await call(name, arguments) }
        return try await request("page.invoke", Call(name: name, arguments: arguments))
    }

    nonisolated struct Answer: Decodable, Equatable {
        /// What the user gets to see of it.
        enum Output: String, Decodable {
            case copy, toast
        }

        var text: String?
        var output: Output?
    }

    /// Runs a command, for the user or for `foo plugin run`.
    func run(_ command: String) async throws -> Answer {
        _ = try await ready()
        guard offers.commands[command] != nil else {
            throw FooError.invalid(tr("The plugin “\(id)” has no command “\(command)”."))
        }
        return try await request("command.run", ["id": command])
    }
}
