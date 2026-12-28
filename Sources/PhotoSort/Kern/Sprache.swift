import Foundation

/// Übersetzt einen Text, der nicht direkt in einer SwiftUI-Ansicht steht. Dort übersetzt SwiftUI selbst.
/// Der deutsche Text ist der Schlüssel, die Übersetzungen stehen in Bau/Localizable.xcstrings.
func L(_ text: String.LocalizationValue) -> String { String(localized: text) }

/// Die Sprache, in der die App gerade läuft. Ohne App, also in Tests, gibt es nur Deutsch.
let sprache: Locale = {
    guard Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil, let s = Bundle.main.preferredLocalizations.first else { return Locale(identifier: "de_DE") }
    return s == "de" ? Locale(identifier: "de_DE") : Locale(identifier: s)
}()

/// Im Katalog stehen Wörter wie „Series“ groß, weil sie auch als Überschrift dienen. Mitten im Satz schreibt nur Deutsch sie groß.
func imSatz(_ wort: String) -> String { sprache.language.languageCode == .german ? wort : wort.prefix(1).lowercased() + wort.dropFirst() }

/// Die Sprachwahl in den Einstellungen. Sie liegt dort, wo auch die Systemeinstellungen sie je App ablegen, und wirkt beim nächsten Start.
enum Sprachwahl {
    static let sprachen = [("en", "English"), ("de", "Deutsch")]
    static var gewaehlt: String {
        get {
            let l = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?["AppleLanguages"] as? [String] }?.first ?? ""
            return sprachen.first { l == $0.0 || l.hasPrefix($0.0 + "-") }?.0 ?? ""
        }
        set { newValue.isEmpty ? UserDefaults.standard.removeObject(forKey: "AppleLanguages") : UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
    }
}
