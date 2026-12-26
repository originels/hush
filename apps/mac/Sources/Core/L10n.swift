import Foundation
import SwiftUI

/// A text of the interface, in the language Hush is shown in.
/// The key is the French text, as written in the code; the translations are in i18n/<language>.json,
/// turned into Localizable.strings and .stringsdict by scripts/build_app.sh.
/// `Text("…")` is translated by SwiftUI on its own; `tr` is for texts kept in a `String`.
func tr(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Shown.now.bundle, locale: Shown.now.formats)
}

/// A text that arrives at run time, such as an error message from the Rust core: translated when the
/// catalog has it, shown as is otherwise.
func trDynamic(_ s: String) -> String {
    Shown.now.bundle.localizedString(forKey: s, value: s, table: nil)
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

/// The language on screen. macOS chooses it when the app starts; another one can take its place at any time.
struct Shown {
    private(set) static var now = Shown(Bundle.main.preferredLocalizations.first ?? "fr")

    let code: String
    /// Its texts.
    let bundle: Bundle
    let locale: Locale
    /// Its words, with the habits of the Mac: the region, the 12 or 24 hour clock.
    let formats: Locale

    private init(_ code: String) {
        self.code = code
        bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        locale = Locale(identifier: code)
        let mac = Locale.current
        if mac.language.languageCode == locale.language.languageCode, mac.language.script == locale.language.script {
            formats = mac
        } else {
            var parts = Locale.Components(locale: mac)
            parts.languageComponents = Locale.Language.Components(language: locale.language)
            parts.languageComponents.region = mac.region
            // the digits and the calendar of a language go with it
            parts.numberingSystem = nil
            formats = Locale(components: parts)
        }
    }

    static func take(_ l: AppLanguage) {
        let wanted = l == .system ? UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? [] : [l.rawValue]
        now = Shown(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: wanted).first ?? "fr")
    }
}

/// The locale of the language Hush is shown in, for country names.
var appLocale: Locale { Shown.now.locale }

/// Arabic and Persian read from right to left. macOS mirrors the interface only
/// when the whole Mac is in such a language, so Hush asks for it itself.
var appLayoutDirection: LayoutDirection {
    appLocale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
}

/// A table of texts, made again when the language changes.
final class PerLanguage<T> {
    private let make: () -> T
    private var made: (code: String, value: T)?

    init(_ make: @escaping () -> T) { self.make = make }

    var value: T {
        if let made, made.code == Shown.now.code { return made.value }
        let v = make()
        made = (Shown.now.code, v)
        return v
    }
}

extension Date {
    /// In the language on screen.
    func shown(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: Shown.now.formats))
    }

    /// « il y a 3 minutes »
    var ago: String {
        let f = RelativeDateTimeFormatter()
        f.locale = Shown.now.formats
        return f.localizedString(for: min(self, Date()), relativeTo: Date())
    }
}
