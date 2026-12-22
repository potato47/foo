import FooCore
import Foundation

/// Looks up a string of this module.
func tr(_ key: String.LocalizationValue) -> String {
    Localization.shared.string(LocalizedStringResource(key, bundle: .atURL(Bundle.module.bundleURL)))
}
