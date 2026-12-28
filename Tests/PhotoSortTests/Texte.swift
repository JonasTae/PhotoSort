import Foundation
import Testing

/// Jeder Text der Oberfläche hat eine englische Fassung mit denselben Platzhaltern
@Test func katalogIstVollstaendig() throws {
    let ort = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Bau/Localizable.xcstrings")
    let katalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: ort)) as? [String: Any]), texte = try #require(katalog["strings"] as? [String: [String: Any]])
    #expect(texte.count > 900)
    func platzhalter(_ s: String) -> [String] { s.matches(of: #/%(?:\d+\$)?(@|lld|d)/#).map { String($0.1) }.sorted() }
    for (text, eintrag) in texte where eintrag["shouldTranslate"] as? Bool != false {
        let en = ((eintrag["localizations"] as? [String: Any])?["en"] as? [String: Any])?["stringUnit"] as? [String: Any]
        guard let wert = en?["value"] as? String, !wert.isEmpty else { Issue.record("Nicht übersetzt: \(text)"); continue }
        #expect(platzhalter(text) == platzhalter(wert), "\(text)")
    }
}
