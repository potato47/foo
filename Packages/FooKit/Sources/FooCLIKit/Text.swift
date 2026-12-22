import Foundation

/// Text of the command line tool in the language of the app.
///
/// The tool is a single file without a resource bundle, so both languages are
/// written next to each other in the source.
func text(_ english: String, _ chinese: String) -> String {
    CLILanguage.isChinese ? chinese : english
}

enum CLILanguage {
    static let isChinese: Bool = {
        let settings = UserDefaults(suiteName: AppLocator.identity.bundleID)
        switch settings?.string(forKey: "general.language") {
        case "zh-Hans": return true
        case "en": return false
        default: return Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        }
    }()
}
