import CoreGraphics
import Foundation
import Testing
@testable import PhotoSort

extension Alle { @MainActor @Suite struct ModellQuellen {
    /// Zugang je Quelle: tolerant gelesen, einzeln entfernbar, Ordnerarten bleiben getrennt
    @Test func einstellungen() throws {
        let alt = Data(#"{"immich":{"url":"http://a","schluessel":"k"},"ordner":{"ordner_1":{"pfad":"/tmp/x","unterordner":true}}}"#.utf8)
        var e = try JSONDecoder().decode(EinstellungenDatei.self, from: alt)
        #expect(e.zugang(.immich)?.schluessel == "k" && e.ordner(.ordner).count == 1 && e.ordner(.synology).isEmpty && e.zugang(.piwigo) == nil)
        e.setze(.piwigo, Zugang(url: "http://p", nutzer: "n", schluessel: "s"))
        e.ordner["synology_2"] = .init(pfad: "/tmp/y", unterordner: false, art: .synology)
        let n = try JSONDecoder().decode(EinstellungenDatei.self, from: JSONEncoder().encode(e))
        #expect(n == e && n.zugang(.piwigo)?.nutzer == "n" && n.ordner(.synology).count == 1 && n.ordner(.ordner).count == 1)
        // Was mit aussortierten Fotos geschieht: Unbekanntes und Unmögliches zählt als Standard
        #expect(e.aktion(.immich) == .album && e.aktion(.ordner) == .ordner && e.aktion(.kamera) == .kopieren)
        e.setze(.immich, .papierkorb); #expect(e.aktion(.immich) == .papierkorb && e.aktion(.apple) == .album)
        e.setze(.immich, .album); #expect(e.aussortieren.isEmpty)
        e.aussortieren = ["immich": "quatsch", "piwigo": "loeschen"]; #expect(e.aktion(.immich) == .album && e.aktion(.piwigo) == .album)
        #expect(Regler().gap == 40 && Regler().dist == 0.4)
        e.setze(.immich, nil); e.setze(.piwigo, nil)
        #expect(e.zugang(.immich) == nil && e.zugang(.piwigo) == nil)
    }
    /// Jede gebaute Quelle hat vollständige Texte, und jede mit Formular eine Klasse dahinter
    @Test func steckbriefe() {
        for q in QuellenID.gebaute {
            let i = q.info
            #expect(!i.name.isEmpty && !i.unter.isEmpty && !i.text.isEmpty && !i.wo.isEmpty, "\(q)")
            #expect((i.formular != nil) == (q.server != nil), "\(q)")
            #expect(i.aktion != .album || !i.bleibt.isEmpty, "\(q)")
            #expect(![i.text, i.grenze, i.formular?.anleitung ?? "", i.formular?.hinweis ?? ""].appending(i.weitere.values).contains { $0.contains("–") || $0.contains("—") }, "\(q)")
        }
    }
    /// Teilfehler am Server: In der Sicherung steht nur, was wirklich oder vielleicht draußen ist
    @Test func sicherungBeiTeilfehler() throws {
        let ort = FileManager.default.temporaryDirectory.appendingPathComponent("teil-\(UUID().uuidString)"), alt = Ablage.wurzel
        Ablage.wurzel = ort; defer { Ablage.wurzel = alt; try? FileManager.default.removeItem(at: ort) }
        for (weg, erwartet) in [(false, ["a", "b"]), (true, ["a", "b", "c"])] {
            let q = Wackelserver(), id = "piwigo_x_\(weg)", b = try Bereich(id)
            q.listeKaputt = weg
            try b.speichere(album: AlbumDatei(id: id, name: "T", quelle: .piwigo, aenderbar: true, abgeglichen: nil, fotos: q.alle))
            let r = try Ablauf.anwenden(q, b, ["a", "b", "c"], schutz: [])
            let d = try FileManager.default.contentsOfDirectory(at: b.sicherungen, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
            #expect(r.entfernt == 1 && r.fehler.count == 2 && d.count == 1)
            #expect(try JSONDatei.lies(Sicherung.self, d[0])?.entfernt == erwartet)
        }
    }
} }

private extension Array { func appending(_ s: some Sequence<Element>) -> [Element] { self + Array(s) } }

/// a kommt raus, b kommt raus und meldet trotzdem einen Fehler, c bleibt
private final class Wackelserver: Quelle, @unchecked Sendable {
    let id = QuellenID.piwigo, parallel = 1, alle = ["a", "b", "c", "d"].map { Foto(id: $0, name: $0, zeit: "2025-01-01T10:00:00", breite: 10, hoehe: 10) }
    var listeKaputt = false
    func alben() throws -> [AlbumInfo] { [] }
    func titelbild(_ album: AlbumInfo) throws -> CGImage { throw Fehler("") }
    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] { if listeKaputt { throw Fehler("weg") }; return Array(alle.dropFirst(2)) }
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) { throw Fehler("") }
    func hinweis(_ fehler: [(name: String, text: String)]) -> String { "" }
    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] { fotos.map { Ergebnis(id: $0.id, fehler: $0.id == "a" ? nil : "Fehler") } }
    func zurueckholen(_ s: Sicherung) throws -> Int { 0 }
}
