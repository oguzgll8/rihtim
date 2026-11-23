import Foundation

/// Inline two-language strings: `L("Ayarlar", "Settings")`. No key tables to keep in sync.
func L(_ tr: String, _ en: String) -> String {
    Lang.isTurkish ? tr : en
}

enum Lang {
    static var isTurkish: Bool {
        switch ConfigStore.shared.settings.language {
        case .tr: return true
        case .en: return false
        case .system:
            let code = Locale.preferredLanguages.first ?? "tr"
            return code.hasPrefix("tr")
        }
    }
}
