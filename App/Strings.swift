import FooCore
import Foundation

/// Looks up a string of the app.
func tr(_ key: String.LocalizationValue) -> String {
    Localization.shared.string(LocalizedStringResource(key, bundle: .main))
}
