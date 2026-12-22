import FooCore
import FooProtocol
import Foundation

/// Installs a link to the command line tool inside the app, and completions.
enum CommandLineTool {
    /// The development build must not replace the command of the installed app.
    static let name = AppIdentity.current.bundleID == AppIdentity.releaseID ? "foo" : "foo-dev"
    static let folder = "~/.local/bin"

    private static let home = URL.homeDirectory
    private static let tool = Bundle.main.bundleURL.appending(path: "Contents/Helpers/foo")
    private static let link = home.appending(path: ".local/bin/\(name)")
    private static let fishCompletions = home.appending(path: ".config/fish/completions/\(name).fish")
    private static let zshCompletions = home.appending(path: ".local/share/zsh/site-functions/_\(name)")

    static let zshSetup = "fpath=(~/.local/share/zsh/site-functions $fpath)"

    static var needsZshSetup: Bool {
        (ProcessInfo.processInfo.environment["SHELL"] ?? "").hasSuffix("zsh")
    }

    static var isInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == tool.path
    }

    static func install() throws {
        let manager = FileManager.default
        if let attributes = try? manager.attributesOfItem(atPath: link.path) {
            // Replace an outdated link of Foo, but nothing else.
            let destination = try? manager.destinationOfSymbolicLink(atPath: link.path)
            guard attributes[.type] as? FileAttributeType == .typeSymbolicLink,
                  destination?.hasSuffix("Foo.app/Contents/Helpers/foo") == true else {
                throw FooError.failed(tr("Another program is already at \(folder)/\(name)."))
            }
            try manager.removeItem(at: link)
        }
        try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: link, withDestinationURL: tool)
        installCompletions()
    }

    static func uninstall() throws {
        try FileManager.default.removeItem(at: link)
        try? FileManager.default.removeItem(at: fishCompletions)
        try? FileManager.default.removeItem(at: zshCompletions)
    }

    /// Completions are a convenience, so a failure is not reported.
    private static func installCompletions() {
        // The scripts contain the name `foo`.
        guard name == "foo" else { return }
        let manager = FileManager.default
        if manager.fileExists(atPath: home.appending(path: ".config/fish").path) {
            write(completionsFor: "fish", to: fishCompletions)
        }
        write(completionsFor: "zsh", to: zshCompletions)
    }

    private static func write(completionsFor shell: String, to url: URL) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = tool
        process.arguments = ["--generate-completion-script", shell]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return }
        let script = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? script.write(to: url)
    }
}
