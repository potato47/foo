import AppKit
import AVFoundation
import FooProtocol
import ScreenCaptureKit

/// The displays, windows and microphones that can be captured.
public enum ScreenContent {
    public enum Failure: Error {
        case displayNotFound
        case windowNotFound
    }

    public struct Window: Sendable, Equatable {
        public let id: CGWindowID
        public let processID: pid_t
        public let app: String
        public let title: String
        /// In points, with the origin at the top left of the main display.
        public let frame: CGRect
    }

    /// The windows a user can see, front to back, without those of Foo that are
    /// not listed.
    public static func visibleWindows(including ownWindows: Set<CGWindowID>) -> [Window] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] ?? []
        let ownProcess = getpid(), dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber] as? CGWindowID,
                  let processID = entry[kCGWindowOwnerPID] as? pid_t,
                  processID != ownProcess || ownWindows.contains(id),
                  let layer = entry[kCGWindowLayer] as? Int, layer >= 0, layer < dockLayer,
                  // Many tools put invisible helpers above regular windows. Real
                  // floating windows, such as picture in picture, have a title.
                  layer == 0 || (entry[kCGWindowName] as? String)?.isEmpty == false,
                  (entry[kCGWindowAlpha] as? Double ?? 1) > 0.05,
                  let bounds = entry[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 40, frame.height >= 40 else { return nil }
            return Window(
                id: id,
                processID: processID,
                app: entry[kCGWindowOwnerName] as? String ?? "",
                title: entry[kCGWindowName] as? String ?? "",
                frame: frame,
            )
        }
    }

    /// Leaves out windows that are in the Dock or on another desktop.
    public static func onScreen(_ windows: Set<CGWindowID>) -> Set<CGWindowID> {
        guard !windows.isEmpty else { return [] }
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.intersection(list.compactMap { $0[kCGWindowNumber] as? CGWindowID })
    }

    static func shareable() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func display(_ id: CGDirectDisplayID, in content: SCShareableContent) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw Failure.displayNotFound }
        return display
    }

    static func window(_ id: CGWindowID, in content: SCShareableContent) throws -> SCWindow {
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw Failure.windowNotFound }
        return window
    }

    static func ownApplication(in content: SCShareableContent) -> [SCRunningApplication] {
        content.applications.filter { $0.processID == getpid() }
    }

    public static func microphones() -> [MicrophoneInfo] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone], mediaType: .audio, position: .unspecified,
        )
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        return session.devices.map {
            MicrophoneInfo(id: $0.uniqueID, name: $0.localizedName, isDefault: $0.uniqueID == defaultID)
        }
    }
}
