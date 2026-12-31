import Darwin
import FooCore
import Foundation

/// What the programs of a plugin find when they start.
nonisolated enum PluginEnvironment {
    /// Where Homebrew and macOS keep programs.
    static let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// A fixed list, so that nothing from the environment of Foo gets through.
    static func variables(path: String, data: URL, sdk: URL) -> [String: String] {
        [
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "SHELL": shell,
            "TMPDIR": NSTemporaryDirectory(),
            // Some languages read files as ASCII without it.
            "LANG": "en_US.UTF-8",
            "PATH": path,
            "FOO_PLUGIN_DATA": data.path(percentEncoded: false),
            // Bun finds `import "foo"` with it. The modules of Node do not look there,
            // so they import the file itself.
            "NODE_PATH": sdk.path(percentEncoded: false),
            "FOO_SDK": sdk.appending(path: "foo/index.js").path(percentEncoded: false),
        ]
    }

    /// The program that a shell would run in this folder.
    static func executable(_ name: String, in folder: URL, path: String) -> String? {
        let candidates = if name.hasPrefix("/") {
            [URL(filePath: name)]
        } else if name.contains("/") {
            [folder.appending(path: name).standardizedFileURL]
        } else {
            path.split(separator: ":").map { URL(filePath: String($0)).appending(path: name) }
        }
        return candidates.map { $0.path(percentEncoded: false) }.first { path in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
                && access(path, X_OK) == 0
        }
    }

    /// The login shell of the user.
    static var shell: String {
        getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    }

    /// The PATH in a terminal. An app that the Finder opens has only a short one,
    /// without node, bun and the like.
    ///
    /// The files of the shell run as a sidecar, because they must not get the
    /// permissions of Foo either.
    static func shellPath(shell: String = shell, timeout: Duration = .seconds(10)) async -> String {
        let output = FileManager.default.temporaryDirectory.appending(path: "foo-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        // Many people set PATH in files that only an interactive shell reads.
        let command = SidecarProcess.Command(
            executable: shell, arguments: ["-l", "-i", "-c", "/usr/bin/printenv PATH"],
            environment: [
                "HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": shell,
                "TMPDIR": NSTemporaryDirectory(), "TERM": "dumb", "PATH": defaultPath,
            ],
            folder: URL.homeDirectory, output: output,
        )
        guard let process = try? SidecarProcess(command, grace: .milliseconds(200)) else { return defaultPath }
        let timer = Task {
            try await Task.sleep(for: timeout)
            await process.stop()
        }
        let exit = await process.waitForExit()
        timer.cancel()
        // The files of the shell may print something as well.
        let lines = (try? String(contentsOf: output, encoding: .utf8))?.split(whereSeparator: \.isNewline)
        guard exit == .status(0), let path = lines?.last(where: { $0.hasPrefix("/") }) else { return defaultPath }
        return String(path)
    }
}

/// What plugins and their pages use to talk to Foo. Its source is in `sdk`.
nonisolated enum PluginSDK {
    static let folder = Bundle.main.bundleURL.appending(path: "Contents/Resources/sdk")

    /// Creates `window.foo` in a page.
    static func page(in folder: URL) -> String? {
        try? String(contentsOf: folder.appending(path: "page.js"), encoding: .utf8)
    }
}

/// Ports on the loopback addresses.
nonisolated enum LocalPort {
    /// Below the ports that macOS gives to outgoing connections. One of those
    /// could connect to itself while nothing listens, and would look like a service.
    static let range: Range<UInt16> = 20000 ..< 40000

    /// The preferred port if it is free, or another one that is.
    @concurrent static func choose(preferred: UInt16?, avoiding used: Set<UInt16>) async -> UInt16? {
        if let preferred, range.contains(preferred), isFree(preferred) { return preferred }
        return (0 ..< 100).lazy.map { _ in UInt16.random(in: range) }.first { !used.contains($0) && isFree($0) }
    }

    @concurrent static func isListening(_ port: UInt16) async -> Bool {
        accepts(port)
    }

    private static func isFree(_ port: UInt16) -> Bool {
        // Binding does not notice a program that listens on all addresses.
        !accepts(port) && withSocket(AF_INET) { descriptor in
            var enabled: Int32 = 1
            // Connections that have just been closed do not count.
            setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &enabled, socklen_t(MemoryLayout<Int32>.size))
            return withAddress(port) { bind(descriptor, $0, $1) == 0 }
        }
    }

    private static func accepts(_ port: UInt16) -> Bool {
        withSocket(AF_INET) { descriptor in withAddress(port) { connect(descriptor, $0, $1) == 0 } }
            || withSocket(AF_INET6) { descriptor in withAddress6(port) { connect(descriptor, $0, $1) == 0 } }
    }

    private static func withSocket(_ family: Int32, _ body: (Int32) -> Bool) -> Bool {
        let descriptor = socket(family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return body(descriptor)
    }

    private static func withAddress(_ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Bool) -> Bool {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    private static func withAddress6(_ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Bool) -> Bool {
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        address.sin6_addr = in6addr_loopback
        return withUnsafePointer(to: &address) {
            $0
                .withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    body($0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
        }
    }
}
