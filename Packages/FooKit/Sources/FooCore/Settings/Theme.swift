import AppKit
import SwiftUI

public enum Appearance: String, CaseIterable, SettingValue {
    case system, light, dark

    /// Nothing for `system`, so that a window looks like the app.
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Applies the theme to AppKit. SwiftUI content uses `fooTheme()`.
public enum Theme {
    public static func start() {
        let settings = SettingsStore.shared
        NSApp.appearance = settings[.appearance].nsAppearance
        settings.observe(.appearance) { NSApp.appearance = $0.nsAppearance }
        settings.observe(.language) { Localization.shared.apply($0) }
    }
}

private struct ThemeModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.locale, Localization.shared.locale)
    }
}

public extension View {
    /// Applies the language chosen in the app. Apply it at the root of every
    /// hosted view.
    func fooTheme() -> some View {
        modifier(ThemeModifier())
    }
}

public extension SettingKey where Value == AppLanguage {
    static var language: Self {
        .init("general.language", default: .system)
    }
}

public extension SettingKey where Value == Appearance {
    static var appearance: Self {
        .init("appearance.mode", default: .system)
    }
}

public extension SettingKey where Value == Bool {
    static var allowsCommandLine: Self {
        .init("cli.enabled", default: false)
    }

    static var playsSounds: Self {
        .init("general.sounds", default: true)
    }

    static var didOnboard: Self {
        .init("general.onboarded", default: false)
    }
}
