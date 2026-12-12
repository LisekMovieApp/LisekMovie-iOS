import Foundation

/// Interface strings in the language picked in the app (not only the phone's):
/// the account's `ui_language` first, then the phone's language, Polish by default.
enum L {
    private(set) static var language = "pl"
    private static var bundle: Bundle = .main

    static func use(_ code: String) {
        language = code == "en" ? "en" : "pl"
        if let path = Bundle.main.path(forResource: language, ofType: "lproj"), let b = Bundle(path: path) {
            bundle = b
        } else {
            bundle = .main
        }
    }

    /// The string for `key`.
    static func t(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    /// The string for `key` with `%@` / `%d` arguments.
    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: Locale(identifier: language), arguments: args)
    }

    /// The phone's language when it is one the app has, else Polish.
    static var deviceLanguage: String {
        let first = Locale.preferredLanguages.first?.lowercased() ?? "pl"
        return first.hasPrefix("en") ? "en" : "pl"
    }
}
