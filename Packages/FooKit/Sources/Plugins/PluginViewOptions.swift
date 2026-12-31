import AppKit
import FooCore
import FooUI

/// What the user has chosen for one window or icon. It is the same the next time
/// it opens.
final class PluginViewOptions {
    private let pinned: SettingKey<Bool>
    private let appearance: SettingKey<Appearance>
    private let form: SettingKey<Form>
    private let settings: SettingsStore

    weak var window: NSWindow? {
        didSet { apply() }
    }

    init(_ id: PluginViewID, settings: SettingsStore = .shared) {
        pinned = .init("\(id.name).pinned", default: false)
        appearance = .init("\(id.name).appearance", default: .system)
        form = .init("\(id.name).form", default: .automatic)
        self.settings = settings
    }

    private enum Form: String, SettingValue, CaseIterable {
        case automatic, panel, window
    }

    /// Whether the view of an icon is in a window. The plugin decides until the
    /// user has chosen.
    func isDetached(default standard: Bool) -> Bool {
        switch settings[form] {
        case .automatic: standard
        case .panel: false
        case .window: true
        }
    }

    func setDetached(_ isDetached: Bool) {
        settings[form] = isDetached ? .window : .panel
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
        // The panel is always on top while it is open. Its owner asks for the choice.
        if window is FloatingPanel { return }
        let floating = window as? PluginFloatingWindow
        window.level = isPinned ? .floating : floating?.standardLevel ?? .normal
        // Mission Control and full screen leave out floating windows by default.
        window.collectionBehavior = floating != nil
            // It comes to the user, who has just asked for it.
            ? [.managed, .participatesInCycle, .moveToActiveSpace, .fullScreenAuxiliary]
            : [.managed, .participatesInCycle, .fullScreenPrimary]
    }
}

extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
