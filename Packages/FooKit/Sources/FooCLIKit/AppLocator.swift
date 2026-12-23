import AppKit
import FooProtocol

/// Finds the app that contains this tool and starts it when needed.
enum AppLocator {
    /// `Foo.app`, when the tool runs from inside it. The tool is usually
    /// started through a symbolic link.
    static let appURL: URL? = {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        // Foo.app/Contents/Helpers/foo
        let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app : nil
    }()

    static let identity: AppIdentity = {
        let bundleID = appURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
        return AppIdentity(bundleID: bundleID ?? AppIdentity.releaseID)
    }()

    /// The version of the app, which the tool always shares.
    static let version = appURL
        .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String } ?? ""

    static var isCommandLineEnabled: Bool {
        // The app stores every setting as text.
        UserDefaults(suiteName: identity.bundleID)?.string(forKey: "cli.enabled") == "true"
    }

    /// The token is not an argument, because arguments end up in the history of the shell.
    static let runningClient = SocketClient(
        url: identity.socketURL,
        token: ProcessInfo.processInfo.environment["FOO_TOKEN"].flatMap { $0.isEmpty ? nil : $0 },
        caller: Caller.info,
    )

    /// A client for the running app. Starts the app in the background first.
    static func client() async throws -> SocketClient {
        let client = runningClient
        if client.isReachable { return client }
        guard isCommandLineEnabled else {
            throw RemoteError(.unavailable, text(
                "The command line tool is turned off. Turn it on in Foo › Settings › Command Line.",
                "命令行工具未启用。请在 Foo ›“设置”›“命令行”中打开。",
            ))
        }

        // Opening an app that is just starting would make it show its panel.
        if NSRunningApplication.runningApplications(withBundleIdentifier: identity.bundleID).isEmpty {
            try await launch()
        }
        for _ in 0 ..< 100 {
            if client.isReachable { return client }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw RemoteError(.unavailable, text("Foo does not answer.", "Foo 没有响应。"))
    }

    private static func launch() async throws {
        let url = appURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identity.bundleID)
        guard let url else {
            throw RemoteError(.unavailable, text("Foo is not installed.", "没有安装 Foo。"))
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
