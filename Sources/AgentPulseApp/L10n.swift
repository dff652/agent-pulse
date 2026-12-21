import Foundation

enum AppLanguage: String {
    case zh = "zh-Hans"
    case en = "en"
}

enum L10n {
    static func resolve(_ setting: String) -> AppLanguage {
        switch setting {
        case "zh-Hans":
            return .zh
        case "en":
            return .en
        default:
            let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
            return preferred.lowercased().hasPrefix("zh") ? .zh : .en
        }
    }

    static func t(_ zh: String, _ en: String, _ lang: AppLanguage) -> String {
        lang == .en ? en : zh
    }
}
