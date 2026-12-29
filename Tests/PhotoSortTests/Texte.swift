import Foundation
import Testing

/// Jeder Text der Oberfläche hat eine deutsche und eine englische Fassung mit denselben Platzhaltern
@Test func katalogIstVollstaendig() throws {
    let ort = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Bau/Localizable.xcstrings")
    let katalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: ort)) as? [String: Any]), texte = try #require(katalog["strings"] as? [String: [String: Any]])
    #expect(texte.count > 900)
    func platzhalter(_ s: String) -> [String] { s.matches(of: #/%(?:\d+\$)?(@|lld|d)/#).map { String($0.1) }.sorted() }
    for (text, eintrag) in texte where eintrag["shouldTranslate"] as? Bool != false {
        for sprache in ["de", "en"] {
            let e = ((eintrag["localizations"] as? [String: Any])?[sprache] as? [String: Any])?["stringUnit"] as? [String: Any]
            // Was noch nicht als übersetzt gilt, kommt nicht in die App
            guard let wert = e?["value"] as? String, !wert.isEmpty, e?["state"] as? String == "translated" else { Issue.record("Fehlt in \(sprache): \(text)"); continue }
            #expect(platzhalter(text) == platzhalter(wert), "\(text)")
        }
    }
}
