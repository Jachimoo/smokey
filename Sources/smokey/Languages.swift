import AppKit
import SwiftUI

enum SpeechLanguage {
    static let codes = ["en", "pl", "de", "fr", "es", "it", "pt", "uk", "cs", "sk", "ru", "nl", "sv", "ja"]

    private static let key = "speechLanguage"
    private static let automatic = "auto"

    /// The last language used, then the language of macOS, then detection.
    static var initial: String? {
        if let last = UserDefaults.standard.string(forKey: key) { return last == automatic ? nil : last }
        let system = CFPreferencesCopyValue(
            "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return (system as? [String])?.first.flatMap(code)
    }

    static func remember(_ language: String?) {
        UserDefaults.standard.set(language ?? automatic, forKey: key)
    }

    static func name(_ code: String) -> String {
        let name = Locale.current.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).localizedUppercase + name.dropFirst()
    }

    private static func code(_ identifier: String) -> String? {
        let code = Locale(identifier: identifier).language.languageCode?.identifier
        return codes.first { $0 == code }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = ""
    case english = "en", polish = "pl", german = "de", french = "fr", spanish = "es"

    private static let key = "AppleLanguages"
    var id: String { rawValue }

    /// Never translated, so everyone can find their own language.
    var nativeName: String {
        switch self {
        case .system: String(localized: "Same as macOS")
        case .english: "English"
        case .polish: "Polski"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        }
    }

    /// macOS stores its own per-app setting under the same key, possibly with a region, such as "de-DE".
    static var chosen: AppLanguage {
        let domain = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain)
        guard let first = (domain?[key] as? [String])?.first else { return .system }
        return AppLanguage(rawValue: String(first.prefix(2))) ?? .system
    }

    func choose() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set([rawValue], forKey: Self.key)
        }
    }
}

struct LanguageMenu: View {
    let model: AppModel
    @State private var chosen = AppLanguage.chosen

    var body: some View {
        Picker("Language", selection: $chosen) {
            ForEach(AppLanguage.allCases) { language in
                Text(verbatim: language.nativeName).tag(language)
                if language == .system { Divider() }
            }
        }
        .disabled(model.isBusy)
        .onChange(of: chosen) {
            chosen.choose()
            model.offerRestart()
        }
    }
}
