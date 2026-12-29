import AppKit
import SwiftUI
import Testing
@testable import PhotoSort

/// Gemeinsam vergrößern, blind entscheiden, Hinweis auf neue Versionen und frei werdender Speicher
extension Alle { @Suite @MainActor final class Entscheiden {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func warte(_ was: String, _ f: () -> Bool) async throws {
        for _ in 0..<600 { if f() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func modell() -> Modell { let m = Modell(); m.testQuelle = FalscheFotos(); m.starten(); return m }
    private func geoeffnet(_ serien: [Int], personen: Int = 0) async throws -> Modell {
        let m = modell(), o = ort.appendingPathComponent("Fotos"); try Testbilder.ordner(o, serien: serien, einzelne: 1, personen: personen)
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        return m
    }
    private func bild(_ id: String, _ g: [Gesicht]) -> Bild {
        var b = Bild(foto: Foto(id: id, name: id, zeit: ""), datei: ort, stand: .now); b.gesichter = g; b.breite = 1500; b.hoehe = 1000; return b
    }
    private func nahe(_ a: CGPoint, _ x: Double, _ y: Double, _ weit: Double = 0.01) -> Bool { abs(a.x - x) < weit && abs(a.y - y) < weit }
    /// Zum Ansehen: BILDER=Ordner
    private func zeichne(_ m: Modell, _ v: some View, _ name: String, _ g: NSSize) async throws {
        guard let o = ProcessInfo.processInfo.environment["BILDER"] else { return }
        let f = NSWindow(contentRect: NSRect(origin: .zero, size: g), styleMask: [.titled], backing: .buffered, defer: false); f.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: v.environment(m).background(Color(nsColor: .windowBackgroundColor))); h.frame = NSRect(origin: .zero, size: g); f.contentView = h; h.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(900)); let b = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds)); h.cacheDisplay(in: h.bounds, to: b)
        try b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: o).appendingPathComponent(name + ".png"))
    }

    @Test func voreinstellungen() throws {
        for e in [EinstellungenDatei(), try JSONDecoder().decode(EinstellungenDatei.self, from: Data("{}".utf8)), try JSONDecoder().decode(EinstellungenDatei.self, from: Data(#"{"seite":{"ansicht":{}}}"#.utf8))] {
            #expect(e.seite.ansicht.gemeinsam && !e.seite.ansicht.blind && !e.versionen && !e.speicherplatz)
        }
        var e = EinstellungenDatei(); e.seite.ansicht.gemeinsam = false; e.seite.ansicht.blind = true; e.versionen = true; e.speicherplatz = true; e.versionNeueste = "1.2"; e.versionGefragt = 5
        #expect(try JSONDecoder().decode(EinstellungenDatei.self, from: JSONEncoder().encode(e)) == e)
    }

    /// Die Stelle folgt dem Gesicht, auch wenn alle verrutscht sind oder eins fehlt
    @Test func stelleFolgtGesicht() {
        let a = bild("a", [Gesicht(x: 0.2, y: 0.3, w: 0.1, h: 0.15), Gesicht(x: 0.6, y: 0.3, w: 0.1, h: 0.15)])
        let b = bild("b", [Gesicht(x: 0.7, y: 0.35, w: 0.1, h: 0.15), Gesicht(x: 0.3, y: 0.35, w: 0.1, h: 0.15)])         // andere Reihenfolge
        #expect(nahe(Blick.entsprechung(CGPoint(x: 0.25, y: 0.375), a, b), 0.35, 0.425) && nahe(Blick.entsprechung(CGPoint(x: 0.65, y: 0.375), a, b), 0.75, 0.425))
        let eins = bild("c", [Gesicht(x: 0.64, y: 0.3, w: 0.1, h: 0.15)])
        #expect(nahe(Blick.entsprechung(CGPoint(x: 0.65, y: 0.375), a, eins), 0.69, 0.375) && Blick.paare(a, eins).count == 1)
        // Ohne Gesichter ist es dieselbe Stelle, und aus dem Foto heraus geht es nie
        #expect(Blick.entsprechung(CGPoint(x: 0.1, y: 0.9), a, bild("d", [])) == CGPoint(x: 0.1, y: 0.9))
        for x in stride(from: 0.0, through: 1, by: 0.05) { let p = Blick.entsprechung(CGPoint(x: x, y: 1 - x), a, b); #expect((0...1).contains(p.x) && (0...1).contains(p.y)) }
        // Beim Verschieben springt nichts
        var davor: CGPoint?
        for i in 0...400 { let p = Blick.entsprechung(CGPoint(x: Double(i) / 400, y: 0.375), a, b); if let d = davor { #expect(hypot(p.x - d.x, p.y - d.y) < 0.02) }; davor = p }
    }

    @Test func gemeinsamVergroessern() async throws {
        let m = try await geoeffnet([3, 2], personen: 2); m.zeige(m.serien[0], merken: false)
        let s = m.serie!, p = s.fotos[0]
        #expect(!m.gezoomt && s.fotos.allSatisfy { m.blick(auf: $0) == nil })
        m.zoomen(p, CGPoint(x: 0.4, y: 0.4)); #expect(m.gezoomt && s.fotos.allSatisfy { m.blick(auf: $0)?.faktor == Blick.nah } && m.blick(auf: p)?.ort == CGPoint(x: 0.4, y: 0.4))
        try await zeichne(m, VergleichAnsicht(), "zoom", NSSize(width: 1280, height: 800))
        m.grossAuf(); m.fokusVerschieben(1); #expect(m.blick(auf: m.fokusBild!)?.faktor == Blick.nah)                    // auch groß beim Blättern
        try await zeichne(m, Grossansicht(), "zoom-gross", NSSize(width: 1100, height: 760))
        m.grossZu(); #expect(!m.gezoomt)
        // Eine andere Serie beginnt ganz
        m.zoomen(p, CGPoint(x: 0.4, y: 0.4)); m.blaettern(1); #expect(!m.gezoomt && m.blick == nil); m.blaettern(-1)
        // Esc verkleinert
        _ = NSApplication.shared
        let f = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false); f.isReleasedWhenClosed = false; f.identifier = .init("haupt"); defer { f.close() }
        func esc() throws -> Bool { Tastatur.nimm(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: f.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)), m) }
        m.zoomen(p, CGPoint(x: 0.4, y: 0.4)); #expect(try esc()); #expect(!m.gezoomt); #expect(try !esc())
        // Abgeschaltet gilt die Stelle nur für das eine Foto
        m.einst.seite.ansicht.gemeinsam = false; m.zoomen(p, CGPoint(x: 0.4, y: 0.4))
        #expect(m.blick(auf: p) != nil && m.blick(auf: s.fotos[1]) == nil)
    }

    @Test func blindEntscheiden() async throws {
        let m = try await geoeffnet([4, 3], personen: 1); m.zeige(m.serien[0], merken: false)
        let vorher = m.serie!.fotos.map(\.id), sehend = m.serie!.bestes; #expect(sehend != nil && m.serie!.fotos.filter(m.behalten).map(\.id) == [sehend])
        m.einst.seite.ansicht.blind = true
        let s = m.serie!
        #expect(s.bestes == nil && Set(s.fotos.map(\.id)) == Set(vorher) && s.fotos.allSatisfy(m.behalten) && m.raus.isEmpty)
        #expect(s.fotos.compactMap(\.datum) == s.fotos.compactMap(\.datum).sorted() && s.fotos.allSatisfy { $0.datum != nil } && s.vorschlag == s.fotos[0])
        try await zeichne(m, VergleichAnsicht(), "blind", NSSize(width: 1280, height: 800))
        // Nichts angefasst heißt: Alles bleibt
        m.fertigWeiter(); #expect(m.raus.isEmpty && s.fotos.allSatisfy { m.ent.fotos[$0.id] == Entscheidung(keep: true, done: true, blind: true) })
        let t = m.serie!; #expect(t.id != s.id); m.nurDieses(t, t.fotos[2]); m.fertigWeiter(); #expect(Set(m.raus.map(\.id)) == Set(t.fotos.prefix(2).map(\.id)))
        #expect(m.allesSichern()); #expect(try m.bereich!.entscheidungen() == m.ent)
        // Zurück mit Vorschlag: Entschiedenes bleibt, die alte Reihenfolge ist wieder da
        m.einst.seite.ansicht.blind = false
        #expect(m.serien[0].fotos.map(\.id) == vorher && m.serien[0].bestes == sehend && m.raus.count == 2)
        // Sehend noch einmal bestätigt, bleibt vermerkt, wie zuerst entschieden wurde
        m.zeige(m.serien[0]); m.fertigWeiter(); #expect(m.ent.fotos[vorher[0]]?.blind == true)
    }

    @Test func versionenVergleichen() throws {
        for (a, b, neuer) in [("1.1", "1.0", true), ("1.10", "1.9", true), ("1.0", "1.0", false), ("1.0.0", "1.0", false), ("1.0.1", "1.0", true), ("0.9", "1.0", false), ("2", "1.9.9", true), ("", "1.0", false), ("1.1-beta", "1.0", false), ("1.1", "", false)] {
            #expect(Version.neuer(a, als: b) == neuer, "\(a) \(b)")
        }
        #expect(try Version.lies(Data(#"{"tag_name":"v1.2","name":"x"}"#.utf8)) == "1.2")
        for t in [#"{"tag_name":"neu"}"#, #"{"message":"Not Found"}"#, "<html>", #"{"tag_name":"v"}"#] { #expect(throws: Fehler.self) { try Version.lies(Data(t.utf8)) } }
    }
    /// Ohne Zustimmung geht keine Anfrage hinaus, sonst höchstens eine am Tag
    @Test func hinweisAufNeueVersion() async throws {
        let n = Kasten(0), antwort = Kasten("1.1")
        func neu() -> Modell { let m = Modell(); m.testQuelle = FalscheFotos(); m.version = "1.0"; m.versionHolen = { n.aendere { $0 += 1 }; if antwort.wert.isEmpty { throw Fehler(fertig: "aus") }; return antwort.wert }; m.starten(); return m }
        let m = neu(); try await Task.sleep(for: .milliseconds(200)); #expect(n.wert == 0 && m.neueVersion == nil)
        m.einst.versionen = true; try await warte("eingeschaltet") { m.neueVersion == "1.1" }; #expect(n.wert == 1 && m.frage == nil)
        try await zeichne(m, StartAnsicht(), "start", NSSize(width: 1000, height: 640))
        #expect(m.allesSichern())
        let m2 = neu(); #expect(m2.neueVersion == "1.1"); try await Task.sleep(for: .milliseconds(200)); #expect(n.wert == 1)    // am selben Tag nicht noch einmal
        m2.einst.versionGefragt = Date().timeIntervalSince1970 - 90_000; antwort.aendere { $0 = "1.2" }
        m2.versionPruefen(); try await warte("nächster Tag") { m2.neueVersion == "1.2" }; #expect(n.wert == 2)
        // Ohne Netz bleibt es still, von Hand gibt es eine Antwort
        m2.einst.versionGefragt = nil; antwort.aendere { $0 = "" }; m2.versionPruefen(); try await warte("ohne Netz") { n.wert == 3 }; try await Task.sleep(for: .milliseconds(100)); #expect(m2.hinweis == nil && m2.frage == nil)
        m2.versionPruefen(vonHand: true); try await warte("Fehler") { m2.hinweis != nil }
        antwort.aendere { $0 = "1.3" }; try await Task.sleep(for: .milliseconds(100)); m2.versionPruefen(vonHand: true); try await warte("von Hand") { m2.frage != nil }; #expect(m2.frage?.titel.contains("1.3") == true)
        m2.einst.versionen = false; #expect(m2.neueVersion == nil)
    }

    @Test func freiWerdenderSpeicher() async throws {
        let m = try await geoeffnet([3, 3]), s = m.serie!; m.nurDieses(s, s.fotos[0]); m.fertigWeiter()
        let summe = Int64(m.raus.compactMap(\.foto.bytes).reduce(0, +)), text = summe.formatted(.byteCount(style: .file)); #expect(m.raus.count == 2 && summe > 0)
        m.einst.setze(.ordner, .loeschen); #expect(m.platzText == nil)                                                    // von Anfang an aus
        m.einst.speicherplatz = true; #expect(m.platzText?.contains(text) == true)
        m.anwenden(); #expect(m.frage?.text.contains(text) == true && m.frage?.gefahr == true); m.frage = nil
        m.durch = true; try await zeichne(m, FertigSeite(), "fertig", NSSize(width: 900, height: 640)); m.durch = false
        m.einst.setze(.ordner, .papierkorb); #expect(m.platzText?.contains(text) == true)
        m.einst.setze(.ordner, .ordner); #expect(m.platzText == nil)                                                       // verschoben wird nichts frei
        for (r, n) in [(Reiter.bewertung, "bewertung"), (.aussortieren, "aussortieren"), (.allgemein, "allgemein")] { m.reiter = r; try await zeichne(m, EinstellungenAnsicht(), n, NSSize(width: 560, height: 560)) }
    }
} }
