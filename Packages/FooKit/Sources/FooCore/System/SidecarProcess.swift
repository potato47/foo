import Darwin
import Foundation
import Synchronization

/// Tells a process apart from a later one with the same number.
public nonisolated struct ProcessIdentity: Codable, Equatable, Sendable {
    public let pid: Int32
    /// In microseconds since 1970.
    public let start: UInt64

    public init?(pid: Int32) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        self.pid = pid
        self.start = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
}

/// A program that Foo runs in the background.
///
/// It has a process group of its own, so that it ends together with everything
/// it has started. `Process` offers neither this nor `disclaim`.
public final nonisolated class SidecarProcess: Sendable {
    public struct Command: Sendable {
        /// An absolute path.
        public var executable: String
        public var arguments: [String]
        public var environment: [String: String]
        public var folder: URL
        /// Receives everything that the program prints.
        public var output: URL
        /// Foo talks to the program over two descriptors of their own, so that
        /// nothing it prints gets in between.
        public var hasChannel: Bool

        public init(
            executable: String, arguments: [String] = [], environment: [String: String] = [:], folder: URL,
            output: URL, hasChannel: Bool = false,
        ) {
            self.executable = executable
            self.arguments = arguments
            self.environment = environment
            self.folder = folder
            self.output = output
            self.hasChannel = hasChannel
        }
    }

    /// The ends of the pipes that belong to Foo. Closing `input` tells the
    /// program that Foo is gone, which also happens when Foo crashes.
    public struct Channel: Sendable {
        /// The numbers of the ends that belong to the program.
        static let descriptors: (input: Int32, output: Int32) = (3, 4)

        /// What the program reads.
        public let input: FileHandle
        /// What the program writes.
        public let output: FileHandle
    }

    public enum Exit: Equatable, Sendable {
        case status(Int32)
        case signal(Int32)
    }

    public enum Failure: Error, Equatable {
        /// macOS no longer lets the program ask for permissions of its own.
        case cannotDisclaim
        case system(Int32)
    }

    /// Nil when the process ended at once.
    public let identity: ProcessIdentity?
    /// Nil unless the command asks for one.
    public let channel: Channel?
    private let pid: pid_t
    /// Once the process is reaped, its number may belong to another one.
    private let isReaped: Mutex<Bool>
    private let grace: Duration
    private let ending: Task<Exit, Never>

    /// After `grace`, whatever ignores the request to stop is killed.
    public init(_ command: Command, grace: Duration = .seconds(5)) throws(Failure) {
        (pid, channel) = try Self.start(command)
        identity = ProcessIdentity(pid: pid)
        isReaped = Mutex(false)
        self.grace = grace
        let (exits, continuation) = AsyncStream.makeStream(of: Exit.self)
        ending = Task.detached {
            for await exit in exits {
                return exit
            }
            return .status(0)
        }
        // Waiting blocks, so it gets a thread of its own.
        let thread = Thread { [self] in continuation.yield(waitAndReap()) }
        thread.name = "dev.semicoder.foo.sidecar"
        thread.start()
    }

    /// Returns after the program and everything it has started are gone.
    public func waitForExit() async -> Exit {
        await ending.value
    }

    /// Asks the whole group to stop, and kills it if that takes too long.
    public func stop() async {
        signal(SIGTERM)
        let timer = Task.detached { [self] in
            try await Task.sleep(for: grace)
            signal(SIGKILL)
        }
        _ = await ending.value
        timer.cancel()
    }

    @discardableResult
    private func signal(_ number: Int32) -> Bool {
        isReaped.withLock { !$0 && kill(-pid, number) == 0 }
    }

    private func waitAndReap() -> Exit {
        var info = siginfo_t()
        // Leaves the process as a zombie, which keeps the number of the group.
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
        Self.endGroup(grace: grace, signal: signal)
        return isReaped.withLock { isReaped in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1, errno == EINTR {}
            isReaped = true
            let number = status & 0x7F
            return number == 0 ? .status((status >> 8) & 0xFF) : .signal(number)
        }
    }

    /// Blocks until nothing is left of the group.
    private static func endGroup(grace: Duration, signal: (Int32) -> Bool) {
        let deadline = ContinuousClock.now + grace
        guard signal(SIGTERM) else { return }
        while signal(0) {
            if ContinuousClock.now >= deadline { _ = signal(SIGKILL) }
            usleep(20000)
        }
    }

    /// Ends a program that an earlier run of Foo could not stop, for example
    /// because it crashed.
    @concurrent public static func endLeftover(
        _ identity: ProcessIdentity, grace: Duration = .seconds(5),
    ) async {
        endGroup(grace: grace) { number in
            ProcessIdentity(pid: identity.pid) == identity && kill(-identity.pid, number) == 0
        }
    }

    // MARK: Start

    private typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32

    /// macOS counts a child as part of the app that starts it, so a plugin could
    /// record the screen with the permission of Foo. This makes it responsible
    /// for itself. The function is not public, but there is no other way.
    private static let disclaim: Disclaim? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(defaultHandle, "responsibility_spawnattrs_setdisclaim")
            .map { unsafeBitCast($0, to: Disclaim.self) }
    }()

    private static func start(_ command: Command) throws(Failure) -> (pid_t, Channel?) {
        guard command.hasChannel else { return try (spawn(command, pipes: nil), nil) }
        let input = try makePipe(), output = try makePipe()
        // Otherwise writing to a program that has ended would end Foo as well.
        _ = fcntl(input.write.fileDescriptor, F_SETNOSIGPIPE, 1)
        // The ends of the program are closed here when they go out of scope.
        let pid = try spawn(command, pipes: (input.read, output.write))
        return (pid, Channel(input: input.write, output: output.read))
    }

    private static func makePipe() throws(Failure) -> (read: FileHandle, write: FileHandle) {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw .system(errno) }
        // Programs that Foo starts in another way must not keep them open. The
        // numbers are higher than those in the program, which would replace them.
        for (index, end) in ends.enumerated() {
            ends[index] = fcntl(end, F_DUPFD_CLOEXEC, Channel.descriptors.output + 1)
            close(end)
        }
        return (
            FileHandle(fileDescriptor: ends[0], closeOnDealloc: true),
            FileHandle(fileDescriptor: ends[1], closeOnDealloc: true),
        )
    }

    private static func spawn(
        _ command: Command, pipes: (input: FileHandle, output: FileHandle)?,
    ) throws(Failure) -> pid_t {
        func check(_ code: Int32) throws(Failure) {
            guard code == 0 else { throw .system(code) }
        }

        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        var signals = sigset_t()
        sigemptyset(&signals)
        try check(posix_spawnattr_setsigmask(&attributes, &signals))
        sigfillset(&signals)
        try check(posix_spawnattr_setsigdefault(&attributes, &signals))
        guard let disclaim, disclaim(&attributes, 1) == 0 else { throw .cannotDisclaim }

        var actions: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        let output = command.output.path(percentEncoded: false)
        let log = O_WRONLY | O_APPEND | O_CREAT
        try check(posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_addopen(&actions, 1, output, log, 0o600))
        try check(posix_spawn_file_actions_adddup2(&actions, 1, 2))
        if let pipes {
            let (input, output) = Channel.descriptors
            try check(posix_spawn_file_actions_adddup2(&actions, pipes.input.fileDescriptor, input))
            try check(posix_spawn_file_actions_adddup2(&actions, pipes.output.fileDescriptor, output))
        }
        try check(posix_spawn_file_actions_addchdir(&actions, command.folder.path(percentEncoded: false)))

        var arguments = ([command.executable] + command.arguments).map { strdup($0) } + [nil]
        var environment = command.environment.map { strdup("\($0)=\($1)") } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        var pid: pid_t = 0
        let status = withExtendedLifetime(pipes) {
            posix_spawn(&pid, command.executable, &actions, &attributes, &arguments, &environment)
        }
        try check(status)
        return pid
    }
}
