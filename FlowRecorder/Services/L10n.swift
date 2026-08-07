import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case spanish = "es"

    var id: String { rawValue }

    /// Labels always in their native form for the language picker.
    var pickerLabel: String {
        switch self {
        case .english: "English"
        case .spanish: "Español"
        }
    }
}

/// Lightweight EN/ES strings. Default language is English.
enum L10n {
    private static let languageKey = "prefs.language"

    static var language: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: languageKey) ?? AppLanguage.english.rawValue
        return AppLanguage(rawValue: raw) ?? .english
    }

    static func t(_ english: String, es spanish: String) -> String {
        language == .spanish ? spanish : english
    }

    static func tf(_ english: String, es spanish: String, _ args: CVarArg...) -> String {
        String(format: t(english, es: spanish), arguments: args)
    }
}
