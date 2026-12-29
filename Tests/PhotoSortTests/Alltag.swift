import AppKit
import Foundation
import SwiftUI
import Testing
@testable import PhotoSort

/// Fehler, die im Alltag aufgefallen sind und nicht wiederkommen sollen
extension Alle { @Suite @MainActor final class Alltag {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-alltag-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }
    private func warte(_ was: String, _ f: () -> Bool) async throws {
        for _ in 0..<2400 { if f() { return }; try await Task.sleep(for: .milliseconds(25)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func modell(_ apple: Quelle? = nil) -> Modell { let m = Modell(); m.testQuelle = apple ?? FalscheFotos(); m.starten(); return m }

    /// Während neue Fotos dazukommen, geht das Entscheiden weiter. Kein Klick darf dabei verloren gehen.
    @Test func auswahlBleibtBeimAbgleich() async throws {
        let o = ort.appendingPathComponent("Gross"), m = modell()
        try Testbilder.ordner(o, serien: Array(repeating: 4, count: 12), einzelne: 0)
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }; m.allesSichern()
        try Testbilder.schreibe(Testbilder.bild(szene: 900, variante: 0).0, o.appendingPathComponent("NEU_1.jpg"), zeit: "2025:12:01 10:00:00")
        let m2 = modell(); try await warte("starten") { m2.album != nil }
        #expect(m2.bilder.count == 48)
        var gewollt: [String: Entscheidung] = [:], runde = 0, verloren = 0
        while m2.bilder.count == 48, runde < 20000 {
            let p = m2.bilder[runde % 48]; m2.umschalten(p); gewollt[p.id] = m2.ent.fotos[p.id]; runde += 1
            try await Task.sleep(for: .milliseconds(1))
            if gewollt.contains(where: { m2.ent.fotos[$0] != $1 }) { verloren += 1; break }
        }
        try await warte("abgleichen") { m2.bilder.count == 49 && !m2.gleichtAb }
        #expect(verloren == 0 && gewollt.allSatisfy { m2.ent.fotos[$0] == $1 }, "nach \(runde) Klicks")
        // Auch ohne weiteren Klick kommt alles auf die Platte
        try await Task.sleep(for: .milliseconds(500))
        let platte = try Bereich(m2.album!.id).entscheidungen()
        #expect(gewollt.allSatisfy { platte.fotos[$0] == $1 })
    }

    /// Der Schutztext gilt, ohne dass jemand die Eingabetaste drückt
    @Test func schutztextGiltBeimTippen() async throws {
        _ = NSApplication.shared
        let m = modell(); m.einst.geschuetzt = "Alt"
        let h = NSHostingView(rootView: AussortierenReiter().environment(m))
        let w = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 600, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = h; w.orderFront(nil); defer { w.close() }
        func feld(_ v: NSView) -> NSTextField? { if let t = v as? NSTextField, t.isEditable { return t }; return v.subviews.lazy.compactMap(feld).first }
        try await warte("Feld") { feld(h)?.stringValue == "Alt" }
        try await Task.sleep(for: .milliseconds(500)); #expect(m.einst.geschuetzt == "Alt")        // nur Ansehen ändert nichts
        let t = try #require(feld(h)); w.makeFirstResponder(t); let e = try #require(w.firstResponder as? NSTextView)
        e.selectAll(nil); e.insertText("Hochzeit, ", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await warte("übernehmen") { m.einst.geschuetzt == "Hochzeit," }
        #expect(t.stringValue == "Hochzeit, " && m.einst.schutz.texte == ["hochzeit"])
        e.selectAll(nil); e.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await warte("leeren") { m.einst.geschuetzt.isEmpty }
    }

    /// Ein an der Quelle bearbeitetes Foto behält seine Kennung und bekommt trotzdem ein neues Vorschaubild
    @Test func bearbeitetesFotoWirdErneuert() async throws {
        let q = FalscheFotos(), dir = ort.appendingPathComponent("mediathek"); try q.fuelle(dir)
        for i in q.alle.indices { q.alle[i].stand = "2025-07-10T10:00:00Z" }
        let m = modell(q); try await warte("Alben") { m.alben[.apple]?.count == 2 }
        let a = m.alben[.apple]!.first { $0.name == "Urlaub" }!
        m.oeffnen(a); try await warte("öffnen") { m.job == nil }
        let f = q.alle[0], id = f.id, u = dir.appendingPathComponent(f.name)
        func vorschau() throws -> Data { try Data(contentsOf: Bereich(a.id).bild(id)!) }
        func auswertung() throws -> Data { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try e.encode(Bereich(a.id).analyse()[id]) }
        let alt = try vorschau(), altePunkte = try auswertung(); var n = q.geladen
        m.umschalten(m.bild(id)!); let wahl = m.behalten(m.bild(id)!); m.allesSichern()
        m.neuLaden(); try await warte("unverändert") { m.job == nil }; #expect(q.geladen == n)

        // Dieselben Maße, aber ein anderes Bild. Kommt es gerade nicht an, bleibt das alte, und der nächste Abgleich versucht es wieder.
        try FileManager.default.removeItem(at: u); q.alle[0].stand = "2025-12-29T10:00:00Z"
        m.neuLaden(); try await warte("nicht erreichbar") { m.job == nil }
        #expect(m.frage == nil && m.bilder.count == 8); #expect(try vorschau() == alt); n = q.geladen
        try Testbilder.schreibe(Testbilder.bild(szene: 77, variante: 0, breite: f.breite!, hoehe: f.hoehe!).0, u, zeit: "2025:07:10 09:12:00")
        let stand = m.bild(id)!.stand
        // Beim nächsten Start von selbst, im Hintergrund
        let m2 = modell(q); try await warte("erneuern") { m2.bild(id).map { $0.stand != stand } == true && !m2.gleichtAb }
        #expect(q.geladen == n + 1); #expect(try vorschau() == Data(contentsOf: u)); #expect(m2.behalten(m2.bild(id)!) == wahl)
        #expect(try auswertung() != altePunkte && Bereich(a.id).analyse()[id]?.v == Bildanalyse.version)
        m2.neuLaden(); try await warte("fertig") { m2.job == nil }; #expect(q.geladen == n + 1)
    }
    /// Alben aus Version 1.1 kennen den Stand noch nicht. Dort zählt, ob das Foto nach dem Laden bearbeitet wurde.
    @Test func standAusAlterVersion() throws {
        let b = try Bereich("apple_alt"); try b.speichereBild(Data([1]), "x", endung: "webp")
        func foto(_ s: String?) -> Foto { Foto(id: "x", name: "x", zeit: "", stand: s) }
        #expect(!b.veraltet(foto(nil)) && !b.veraltet(foto("2020-01-01T10:00:00Z")) && b.veraltet(foto("2099-01-01T10:00:00Z")) && !b.veraltet(foto("kFgGHQ==")))
        try b.merke(staende: [foto("kFgGHQ==")]); let n = try Bereich("apple_alt")
        #expect(!n.veraltet(foto("kFgGHQ==")) && n.veraltet(foto("anders")) && !n.veraltet(foto(nil)))
        // Ein anderes Bildformat lässt das alte nicht liegen
        try n.speichereBild(Data([2]), "x", endung: "jpg"); #expect(try FileManager.default.contentsOfDirectory(atPath: n.bilder.path) == ["x.jpg"])
    }

    /// Erst in „2024“ aussortiert, dann den Ordner darüber hinzugefügt
    @Test(arguments: [QuellenID.ordner, .xmp]) func aussortiertesImUnterordner(_ art: QuellenID) async throws {
        let oben = ort.appendingPathComponent("Bilder"), o = oben.appendingPathComponent("2024"), m = modell()
        try Testbilder.ordner(o, serien: [3], einzelne: 0)
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let s = m.serie!, name = s.fotos[0].foto.name
        m.nurDieses(s, s.fotos[0]); m.fertigWeiter(); m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        #expect(m.bilder.count == 1 && FileManager.default.fileExists(atPath: o.appendingPathComponent(Ordner.aussortiert).path))
        try await m.ordnerDazu(oben, unterordner: true, art: art); try await warte("Oberordner") { m.job == nil && m.album?.name == "Bilder" }
        #expect(m.bilder.map(\.foto.pfad) == ["2024/\(name)"])
    }
} }
