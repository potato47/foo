import AppKit
import FooCore

/// What the user has chosen for the window of one plugin. It is the same the next
/// time the window opens.
final class PluginWindowOptions {
    private let pinned: SettingKey<Bool>
    private let appearance: SettingKey<Appearance>
    private let settings: SettingsStore

    weak var window: NSWindow? {
        didSet { apply() }
    }

    init(_ id: String, settings: SettingsStore = .shared) {
        pinned = .init("plugin.\(id).pinned", default: false)
        appearance = .init("plugin.\(id).appearance", default: .system)
        self.settings = settings
    }

    /// Whether the window stays above those of other apps.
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
        window.level = isPinned ? .floating : .normal
        // Mission Control and full screen leave out floating windows by default.
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
    }
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
