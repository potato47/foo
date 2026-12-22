import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, SettingValue {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// The languages Foo is translated into.
    static let supported = ["en", "zh-Hans"]

    public var locale: Locale {
        switch self {
        case .system:
            let match = Bundle.preferredLocalizations(from: Self.supported, forPreferences: Self.systemLanguages).first
            return Locale(identifier: match ?? "en")
        case .english, .simplifiedChinese:
            return Locale(identifier: rawValue)
        }
    }

    /// The languages from System Settings, ignoring the override this app
    /// writes into its own domain.
    private static var systemLanguages: [String] {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        return global?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
    }
}

/// Resolves strings in the language chosen in the app.
///
/// Reading a string inside a SwiftUI body registers the view for updates, so a
/// language change takes effect at once.
@Observable
public final class Localization {
    public static let shared = Localization()

    public private(set) var locale: Locale

    private init() {
        locale = SettingsStore.shared[.language].locale
    }

    public func apply(_ language: AppLanguage) {
        locale = language.locale
        // Panels that the system provides read this at the next launch.
        if language == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        }
    }

    public func string(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }
}

/// Looks up a string of this module.
func tr(_ key: String.LocalizationValue) -> String {
    Localization.shared.string(LocalizedStringResource(key, bundle: .atURL(Bundle.module.bundleURL)))
}
