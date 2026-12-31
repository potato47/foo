import AppKit
import FooCore

/// What the user has chosen for one view. It is the same the next time the view
/// opens.
final class PluginViewOptions {
    private let pinned: SettingKey<Bool>
    private let appearance: SettingKey<Appearance>
    private let settings: SettingsStore

    weak var window: NSWindow? {
        didSet { apply() }
    }

    init(_ id: PluginViewID, settings: SettingsStore = .shared) {
        pinned = .init("\(id.name).pinned", default: false)
        appearance = .init("\(id.name).appearance", default: .system)
        self.settings = settings
    }

    /// Whether the window stays above those of other apps, or the panel stays open.
    var isPinned: Bool {
        get { settings[pinned] }
        set {
            settings[pinned] = newValue
            apply()
        }
    }

    func switchAppearance(isDark: Bool, isAppDark: Bool = NSApp.effectiveAppearance.isDark) {
        settings[appearance] = Self.appearance(isDark: !isDark, isAppDark: isAppDark)
        apply()
    }

    /// The window follows Foo again as soon as both look the same. There is no
    /// other way back, because the button only knows light and dark.
    static func appearance(isDark: Bool, isAppDark: Bool) -> Appearance {
        if isDark == isAppDark { .system } else if isDark { .dark } else { .light }
    }

    private func apply() {
        guard let window else { return }
        window.appearance = settings[appearance].nsAppearance
        // A panel is always on top while it is open. Its owner asks for the choice.
        if window is NSPanel { return }
        window.level = isPinned ? .floating : .normal
        // Mission Control and full screen leave out floating windows by default.
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
    }
}

extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
