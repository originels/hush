import Foundation
import SwiftUI

/// A text of the interface, in the language Hush is shown in.
/// The key is the French text, as written in the code; the translations are in i18n/<language>.json,
/// turned into Localizable.strings and .stringsdict by scripts/build_app.sh.
/// `Text("…")` is translated by SwiftUI on its own; `tr` is for texts kept in a `String`.
func tr(_ key: String.LocalizationValue) -> String {
    String(localized: key)
}

/// A text that arrives at run time, such as an error message from the Rust core: translated when the
/// catalog has it, shown as is otherwise.
func trDynamic(_ s: String) -> String {
    Bundle.main.localizedString(forKey: s, value: s, table: nil)
}

/// The languages Hush is translated into, in the order of the language menu.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = ""
    case fr, en, es
    case ptBR = "pt-BR"
    case ru, ar, fa
    case zhHans = "zh-Hans"
    case de
    case turkish = "tr"

    var id: String { rawValue }

    /// Each language is named in itself, so anyone can find theirs.
    var name: String {
        switch self {
        case .system: tr("Langue du système")
        case .fr: "Français"
        case .en: "English"
        case .es: "Español"
        case .ptBR: "Português (Brasil)"
        case .ru: "Русский"
        case .ar: "العربية"
        case .fa: "فارسی"
        case .zhHans: "简体中文"
        case .de: "Deutsch"
        case .turkish: "Türkçe"
        }
    }

    /// The language chosen in Hush's settings, or `.system` to follow the Mac's.
    static var chosen: AppLanguage {
        get {
            guard let list = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String],
                  let first = list.first else { return .system }
            return AppLanguage(rawValue: first) ?? .system
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }
}

/// The locale of the language Hush is shown in, for country names and dates.
let appLocale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "fr")

/// Arabic and Persian read from right to left. macOS mirrors the interface only
/// when the whole Mac is in such a language, so Hush asks for it itself.
let appLayoutDirection: LayoutDirection =
    Locale.Language(identifier: appLocale.identifier).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
