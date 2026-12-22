import AppKit
import ApplicationServices
import AVFoundation
import FooProtocol
import Observation

public enum Permission: String, CaseIterable, Identifiable {
    case screenRecording, microphone, inputMonitoring, accessibility

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .screenRecording: tr("Screen & System Audio Recording")
        case .microphone: tr("Microphone")
        case .inputMonitoring: tr("Input Monitoring")
        case .accessibility: tr("Accessibility")
        }
    }

    public var explanation: String {
        switch self {
        case .screenRecording: tr("Required for screenshots and screen recordings.")
        case .microphone: tr("Only needed to record your voice.")
        case .inputMonitoring: tr("Only needed to show keystrokes in recordings.")
        case .accessibility: tr("Only needed to scroll automatically in scrolling screenshots.")
        }
    }

    public var symbol: String {
        switch self {
        case .screenRecording: "rectangle.dashed.badge.record"
        case .microphone: "mic"
        case .inputMonitoring: "keyboard"
        case .accessibility: "accessibility"
        }
    }

    var isGranted: Bool {
        switch self {
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .inputMonitoring: CGPreflightListenEventAccess()
        case .accessibility: AXIsProcessTrusted()
        }
    }

    private var settingsPane: String {
        switch self {
        case .screenRecording: "Privacy_ScreenCapture"
        case .microphone: "Privacy_Microphone"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .accessibility: "Privacy_Accessibility"
        }
    }

    public func openSettings() {
        let address = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(settingsPane)"
        NSWorkspace.shared.open(URL(string: address)!)
    }
}

/// The permissions macOS has granted to Foo.
@Observable
public final class PermissionCenter {
    public static let shared = PermissionCenter()

    public private(set) var granted: Set<Permission> = []

    private init() {
        refresh()
    }

    public func refresh() {
        let current = Set(Permission.allCases.filter(\.isGranted))
        if current != granted { granted = current }
    }

    /// Keeps `granted` up to date while a view that shows it is visible.
    /// macOS sends no notification when the user changes a permission.
    public func watch() async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Shows the system prompt. macOS shows it only once, after that the user
    /// has to go to System Settings.
    @discardableResult
    public func request(_ permission: Permission) async -> Bool {
        if permission.isGranted {
            refresh()
            return true
        }
        switch permission {
        case .screenRecording: _ = CGRequestScreenCaptureAccess()
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        case .accessibility:
            let prompt = "AXTrustedCheckOptionPrompt"
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        refresh()
        return permission.isGranted
    }

    /// Throws unless the permission is granted, after asking for it.
    public func require(_ permission: Permission) async throws {
        guard await request(permission) else { throw FooError.permissionDenied(permission) }
    }
}
