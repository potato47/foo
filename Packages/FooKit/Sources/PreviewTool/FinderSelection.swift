import AppKit
import FooCore

/// The files that are selected in the Finder. macOS asks the user once
/// whether Foo may control it.
enum FinderSelection {
    private static let finder = "com.apple.finder"

    static func files() async throws -> [URL] {
        switch await permission() {
        case noErr: break
        case OSStatus(errAEEventNotPermitted):
            throw FooError.failed(
                tr("Allow Foo to control the Finder in System Settings › Privacy & Security › Automation."),
            )
        default: throw FooError.failed(tr("The Finder does not answer."))
        }
        // Paths may contain line breaks, so this returns a list.
        let source = """
        tell application id "\(finder)"
            set found to {}
            repeat with one in (get selection)
                try
                    set end of found to POSIX path of (one as alias)
                end try
            end repeat
            return found
        end tell
        """
        var problem: NSDictionary?
        guard let answer = NSAppleScript(source: source)?.executeAndReturnError(&problem), problem == nil else {
            throw FooError.failed(tr("The Finder does not answer."))
        }
        guard answer.numberOfItems > 0 else { throw FooError.failed(tr("Select something in the Finder first.")) }
        return (1 ... answer.numberOfItems).compactMap { answer.atIndex($0)?.stringValue }.map { URL(filePath: $0) }
    }

    /// Waits for the answer of the user, so it must not run on the main thread.
    @concurrent private nonisolated static func permission() async -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
    }
}
