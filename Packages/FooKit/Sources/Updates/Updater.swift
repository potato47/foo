import AppKit
import Observation
import Sparkle

/// Looks for new versions and installs them, with the windows of Sparkle.
@Observable
public final class Updater: NSObject {
    public static let shared = Updater()

    /// The development build has no feed, so it does not offer updates.
    public static let isEnabled = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?.isEmpty == false

    /// A version found in the background that the user has not looked at yet.
    public private(set) var availableVersion: String?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    public func start() {
        guard Self.isEnabled, controller == nil else { return }
        controller = SPUStandardUpdaterController(updaterDelegate: nil, userDriverDelegate: self)
    }

    /// Also shows an update that was found in the background.
    public func checkForUpdates() {
        // Foo has no Dock icon, so its windows would open behind other apps.
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    public var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
}

extension Updater: @MainActor SPUStandardUserDriverDelegate {
    public var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    /// A window that opens by itself could appear in a recording. The panel and
    /// the menu show the new version instead.
    public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _: SUAppcastItem, andInImmediateFocus _: Bool,
    ) -> Bool {
        false
    }

    public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state _: SPUUserUpdateState,
    ) {
        if !handleShowingUpdate { availableVersion = update.displayVersionString }
    }

    public func standardUserDriverDidReceiveUserAttention(forUpdate _: SUAppcastItem) {
        availableVersion = nil
    }

    public func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
