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

public enum Accent: String, CaseIterable, SettingValue {
    case system, blue, purple, pink, red, orange, yellow, green, graphite

    public var nsColor: NSColor {
        switch self {
        case .system: .controlAccentColor
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .graphite: .systemGray
        }
    }

    public var color: Color {
        Color(nsColor: nsColor)
    }
}

/// Applies the theme to AppKit. SwiftUI content uses `fooTheme()`.
public enum Theme {
    public static var accent: Accent {
        SettingsStore.shared[.accent]
    }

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
            .tint(Theme.accent.color)
            .environment(\.locale, Localization.shared.locale)
    }
}

public extension View {
    /// The accent color and language chosen in the app. Apply it at the root of
    /// every hosted view.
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

public extension SettingKey where Value == Accent {
    static var accent: Self {
        .init("appearance.accent", default: .system)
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
