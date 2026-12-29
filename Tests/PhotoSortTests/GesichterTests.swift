import AppKit
import SwiftUI
import Testing
@testable import PhotoSort
import Testgesichter

/// Gesichter auf den Fotos zeigen, wiederfinden und einzeln austauschen. Gerechnete Gesichter, keine echten Personen.
extension Alle { @Suite @MainActor final class GesichterTests {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-gesichter-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func warte(_ was: String, _ f: () -> Bool) async throws {
        for _ in 0..<800 { if f() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func oeffne(_ fotos: [(Aufnahme, String)]) async throws -> (Modell, URL) {
        let o = ort.appendingPathComponent("Fotos"), m = Modell(); try FileManager.default.createDirectory(at: o, withIntermediateDirectories: true)
        for (i, f) in fotos.enumerated() { schreibe(rendere(f.0), o.appendingPathComponent("IMG_\(i + 1).jpg"), zeit: "2026:07:12 \(f.1)") }
        m.testQuelle = FalscheFotos(); m.starten(); try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        return (m, o)
    }
    private var drei: [(Aufnahme, String)] { gruppe().enumerated().map { ($1, "12:30:1\($0)") } }
    private func bild(_ m: Modell, _ n: Int) throws -> Bild { try #require(m.alleBilder.first { $0.foto.name == "IMG_\(n).jpg" }) }

    /// Ein Album, das schon ganz hier liegt, aber neu ausgewertet werden muss, zeigt seinen Fortschritt im Fenster
    @Test func fortschrittBeimNeuAuswerten() async throws {
        let (vorher, _) = try await oeffne(drei + drei.map { ($0.0, "12:40" + $0.1.dropFirst(5)) }), b = try #require(vorher.bereich); #expect(vorher.allesSichern())
        try b.speichere(analyse: b.analyse().mapValues { var x = $0; x.v = 2; return x })
        try FileManager.default.removeItem(at: Ablage.zuletzt)                  // sonst geht es beim Start gleich wieder auf
        let m = Modell(); m.testQuelle = FalscheFotos(); m.starten(); try await warte("Alben") { m.alben[.ordner]?.isEmpty == false && m.job == nil }
        m.oeffnen(m.alben[.ordner]![0])
        #expect(m.job?.sofort == true)                                         // liegt alles hier: erst einmal nichts zeigen
        var gesehen: [Job] = []
        for _ in 0..<3000 { guard let j = m.job else { break }; if !j.sofort, gesehen.last != j { gesehen.append(j) }; try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.job == nil && gesehen.contains { $0.gesamt == 6 && $0.schritt == "Fotos werden analysiert" }, "\(gesehen)")
        #expect(try b.analyse().values.allSatisfy { $0.v == Bildanalyse.version })
    }

    private final class Blattfenster: NSWindow { var eltern: NSWindow?; override var sheetParent: NSWindow? { eltern } }
    /// Beim Tauschen schaltet die Leertaste das ganze Foto und das Fokusbild um. Die Fenster erscheinen nie.
    @Test func vorherNachherMitLeertaste() async throws {
        let (m, _) = try await oeffne(drei), p = try bild(m, 1); m.augenPruefen(p); let a = try #require(m.augen); try await warte("suchen") { !a.rechnet }
        let haupt = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false); haupt.identifier = .init("haupt-1")
        let f = Blattfenster(contentRect: NSRect(x: 0, y: 0, width: 960, height: 760), styleMask: [.titled], backing: .buffered, defer: false); f.eltern = haupt
        func taste(_ k: UInt16, gehalten: Bool = false, _ w: NSWindow? = nil) -> Bool { Tastatur.nimm(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: (w ?? f).windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: gehalten, keyCode: k)!, m) }
        #expect(a.geht && !a.vorher && a.gezeigt === a.ergebnis)
        #expect(taste(49) && a.vorher && a.gezeigt === a.montage!.bilder[0])
        #expect(taste(49, gehalten: true) && a.vorher)                         // gedrückt halten flackert nicht
        #expect(taste(49) && !a.vorher && !taste(36) && !taste(49, haupt) && !a.vorher)      // andere Tasten und Fenster bleiben unberührt
        // Der Ausschnitt zeigt das getauschte Gesicht und sieht vorher anders aus als nachher
        let q = try #require(a.personen.first { $0.gewaehlt != nil }), r = a.fokus(q)
        #expect(r.contains(q.gesicht) && abs(r.width - r.height) <= 1 && a.ergebnis!.width == a.montage!.bilder[0].width)
        func daten(_ b: CGImage) throws -> Data { let c = try #require(b.cropping(to: r)); return try #require(NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])) }
        #expect(try daten(a.montage!.bilder[0]) != daten(a.ergebnis!))
        // Wer ein anderes Gesicht nimmt, sieht gleich das Ergebnis
        _ = taste(49); a.nimm(q, q.kandidaten.last!.foto); #expect(!a.vorher); #expect(taste(49) && a.vorher); try await warte("nehmen") { !a.rechnet }; a.vorher = false
        // Zum Ansehen: BILDER=Ordner
        if let o = ProcessInfo.processInfo.environment["BILDER"] {
            for v in [true, false] {
                a.vorher = v; let h = NSHostingView(rootView: AugenBlatt(pruefung: a).environment(m).background(Color(nsColor: .windowBackgroundColor))); h.frame = NSRect(origin: .zero, size: h.fittingSize); f.contentView = h; h.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(400)); let b = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds)); h.cacheDisplay(in: h.bounds, to: b)
                try b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: o).appendingPathComponent(v ? "vorher.png" : "nachher.png"))
            }
        }
    }

    @Test func rangfarben() async throws {
        func f(_ auge: Double, _ zu: Bool, _ lacht: Bool, _ q: Double = 0.5) -> Gesicht { Gesicht(x: 0, y: 0, w: 0.2, h: 0.2, quality: q, leftEye: auge, rightEye: auge, smileCurve: lacht ? 0.1 : 0, mouthWidth: lacht ? 1 : 0.8, ciSmile: lacht, ciLeftClosed: zu, ciRightClosed: zu) }
        let zu = try #require(Serien.gesichtswert(f(0.13, true, true))), ernst = try #require(Serien.gesichtswert(f(0.3, false, false))), froh = try #require(Serien.gesichtswert(f(0.3, false, true)))
        #expect(zu < 0.2 && 0.4...0.7 ~= ernst && froh > 0.8)                  // rot, gelb, grün
        #expect(Serien.gesichtswert(Gesicht(x: 0, y: 0, w: 0.2, h: 0.2)) == nil)
        func ton(_ w: Double) -> Double { Double(NSColor(Color.gesicht(w)).usingColorSpace(.deviceRGB)!.hueComponent) }
        #expect(ton(zu) < 0.06 && 0.1...0.25 ~= ton(ernst) && ton(froh) > 0.3 && zip(stride(from: 0, to: 0.8, by: 0.1), stride(from: 0.1, to: 0.9, by: 0.1)).allSatisfy { ton($0) < ton($1) })
        // Aus, bis man es einschaltet, auch bei Einstellungen von früher
        let alt = try JSONDecoder().decode(EinstellungenDatei.Ansicht.self, from: Data("{}".utf8))
        #expect(!EinstellungenDatei().seite.ansicht.gesichterfarben && !alt.gesichterfarben)
        let (m, _) = try await oeffne(drei); let werte = m.serie!.fotos.flatMap { p in p.hauptgesichter.compactMap(Serien.gesichtswert) }
        #expect(werte.count == 9 && werte.filter { $0 <= 0.2 }.count == 3, "\(werte)")       // auf jedem Foto hat genau eine Person die Augen zu
    }

    @Test func hinzufuegenUndWiederfinden() async throws {
        let (m, _) = try await oeffne(drei), punkte = m.serie!.fotos.map(\.punkte)
        var p = try bild(m, 1); let g = try #require(p.gezeigteGesichter.last); #expect(p.gezeigteGesichter.count == 3 && p.eigene.isEmpty)
        // Schon erkannt: kommt neben die Fotos, ohne doppelt zu erscheinen
        m.gesichtDazu(p, .zero, rahmen: g.rahmen); try await warte("suchen") { m.arbeitet == nil }
        #expect(m.serie!.fotos.count == 3 && m.serie!.fotos.allSatisfy { $0.eigene.count == 1 && $0.gezeigteGesichter.count == 3 && $0.alleGesichter.count == 3 && $0.gezeigteGesichter.last!.x > 0.6 }, "\(m.hinweis?.text ?? "")")
        #expect(m.serie!.fotos.map(\.punkte) == punkte)                         // zählt nicht für die Punkte
        // Hier ist kein Gesicht: Der Rahmen kommt trotzdem, und PhotoSort sagt es
        let leer = CGPoint(x: 0.5, y: 0.8); #expect(p.gesicht(bei: leer) == nil)
        m.gesichtDazu(p, leer); try await warte("Rahmen") { m.arbeitet == nil }
        p = try bild(m, 1); let r = try #require(p.gesicht(bei: leer)); #expect(r.person != nil && p.eigene.count == 2 && m.hinweis?.text.contains("nicht sicher") == true)
        let vorher = r.w; m.gesichtGroesse(p, r.person!, 1.25); p = try bild(m, 1); #expect(abs(p.gesicht(bei: leer)!.w - vorher * 1.25) < 1e-9)
        // Fehlt es auf einem Foto, lässt es sich dort zeigen
        let q = try bild(m, 2); m.gesichtWeg(q, r.person!, ueberall: false); #expect(m.fehlendeGesichter(try bild(m, 2)) == [r.person!] && m.fehlendeGesichter(p).isEmpty)
        m.gesichtDazu(try bild(m, 2), leer, person: r.person!); try await warte("zeigen") { m.arbeitet == nil }
        #expect(try bild(m, 2).eigene.contains { $0.person == r.person } && m.fehlendeGesichter(try bild(m, 2)).isEmpty)
        // Steht in der Datei und ist nach dem nächsten Öffnen noch da
        let b = try #require(m.bereich), frisch = bilderLaden(b, m.album!, try b.analyse(), schutz: []); #expect(frisch.first { $0.id == p.id }?.eigene == p.eigene)
        m.gesichtWeg(p, r.person!, ueberall: true); #expect(m.alleBilder.allSatisfy { !$0.eigene.contains { $0.person == r.person } && $0.eigene.count == 1 })
    }

    @Test func drehtMit() async throws {
        let e = EigenesGesicht(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1), "a", grad: 0), g = e.gesicht(bei: 90)
        #expect(abs(g.x - 0.7) < 1e-9 && abs(g.y - 0.1) < 1e-9 && abs(g.w - 0.1) < 1e-9 && abs(g.h - 0.3) < 1e-9 && g.person == "a")
        #expect(EigenesGesicht(g.rahmen, "a", grad: 90).gesicht(bei: 0).rahmen.insetBy(dx: -1e-9, dy: -1e-9).contains(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)))
        let (m, _) = try await oeffne(drei); var p = try bild(m, 1); let f = p.gezeigteGesichter[0]
        m.gesichtDazu(p, .zero, rahmen: f.rahmen); try await warte("suchen") { m.arbeitet == nil }
        m.drehen(p, 90); try await warte("drehen") { m.arbeitet == nil }
        p = try bild(m, 1); let d = try #require(p.eigene.first); #expect(abs(d.x - (1 - f.y - f.h)) < 1e-6 && abs(d.y - f.x) < 1e-6)
        // Kommt die Drehung ins Original, bleibt der Rahmen, wo er ist
        let b = m.bereich!; _ = try await hintergrund { try b.uebernimmDrehung([Ergebnis(id: p.id, neu: "neu-1")]) }
        let danach = try #require(try b.eigene()["neu-1"]?.first); #expect(abs(danach.gesicht(bei: 0).x - d.x) < 1e-9 && abs(danach.gesicht(bei: 0).y - d.y) < 1e-9)
    }

    /// Dieselbe Person mit offenen Augen gibt es nur 90 Sekunden später an anderer Stelle. Was mehr als zwei Minuten weg ist, zählt nicht.
    @Test func alternativeAusDerNaehe() async throws {
        // Rechts jemand, den auch das Netz von den beiden anderen unterscheidet
        var a = gruppe()[0]; a.koepfe[2].haut = SIMD3(0.4, 0.25, 0.18); a.koepfe[2].breit = 0.66; var b = a; b.koepfe[0].x += 0.004; b.saat = 5
        var spaeter = a; spaeter.saat = 7; spaeter.koepfe = [a.koepfe[2]]; spaeter.koepfe[0].x = 0.3; spaeter.koepfe[0].offen = 1; spaeter.koepfe[0].lacht = 1
        var fern = spaeter; fern.saat = 8; a.saat = 1
        let (m, o) = try await oeffne([(a, "12:30:10"), (b, "12:30:12"), (spaeter, "12:31:40"), (fern, "12:33:00")])
        let p = try bild(m, 1), g = try #require(p.gezeigteGesichter.last); #expect(m.serie!.fotos.count == 2)
        m.gesichtSuchen(p, g); let s = try #require(m.augen); #expect(m.blatt == .augen && s.fotos.map(\.foto.name) == ["IMG_1.jpg", "IMG_2.jpg", "IMG_3.jpg"])
        try await warte("suchen") { !s.rechnet }
        let k = try #require(s.personen.first); #expect(k.kandidaten.count == 2 && k.gewaehlt == 2 && s.geht && s.text.contains("einer anderen Serie") && !s.text.contains("dieselbe Person"), "\(s.titel) \(s.text)")
        #expect(s.ausdruck(0, k.gesicht, k.offen).hasPrefix("Augen zu") && s.ausdruck(2, k.kandidaten.first { $0.foto == 2 }!.gesicht, 1).hasPrefix("Augen offen"))
        let vorher = try Data(contentsOf: o.appendingPathComponent("IMG_1.jpg"))
        m.augenSichern(s); try await warte("sichern") { m.arbeitet == nil }
        let neu = try #require(m.bilder.first { $0.foto.name == "IMG_1 anderes Gesicht.jpg" }, "\(m.frage?.text ?? "")")
        #expect(neu.hauptgesichter.count == 3 && neu.hauptgesichter.allSatisfy { (Serien.augen($0) ?? 0) > 0.5 } && neu.kopie == nil && m.fokusBild?.id == neu.id)
        #expect(try Data(contentsOf: o.appendingPathComponent("IMG_1.jpg")) == vorher)
    }

    @Test func klickstelleUndMenue() async throws {
        #expect(Gesichterebene.lage(CGSize(width: 400, height: 200), 1.5, 1, .center) == CGRect(x: 50, y: 0, width: 300, height: 200))
        #expect(Gesichterebene.lage(CGSize(width: 400, height: 200), 1.5, 2, UnitPoint(x: 0, y: 0)) == CGRect(x: 100, y: 0, width: 600, height: 400))
        // Ein Fenster, das nie erscheint: Der Rechtsklick kommt an der richtigen Stelle an, andere Klicks bleiben unberührt
        let f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false), v = Rechtsklick.Flaeche(frame: NSRect(x: 100, y: 50, width: 200, height: 100))
        f.contentView!.addSubview(v)
        func klick(_ t: NSEvent.EventType, _ x: Double, _ y: Double, _ m: NSEvent.ModifierFlags = []) -> CGPoint? { v.stelle(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: m, timestamp: 0, windowNumber: f.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        #expect(klick(.rightMouseDown, 110, 140) == CGPoint(x: 10, y: 10) && klick(.leftMouseDown, 110, 140, .control) == CGPoint(x: 10, y: 10))
        #expect(klick(.leftMouseDown, 110, 140) == nil && klick(.rightMouseDown, 50, 140) == nil && v.hitTest(NSPoint(x: 150, y: 80)) == nil)
        v.aktiv = { false }; #expect(klick(.rightMouseDown, 110, 140) == nil)
        // Auf einem Gesicht und daneben stehen verschiedene Einträge
        let (m, _) = try await oeffne(drei), p = try bild(m, 1), g = p.gezeigteGesichter[0]
        func titel(_ o: CGPoint?) -> [String] { let h = NSHostingMenu(rootView: FotoMenue(modell: m, serie: m.serie!, bild: p, ort: o)); h.update(); return h.items.map(\.title) }
        #expect(titel(CGPoint(x: g.x + g.w / 2, y: g.y + g.h / 2)).first == "Anderes Gesicht suchen …")
        #expect(titel(CGPoint(x: 0.01, y: 0.99)).first == "Gesicht hier hinzufügen" && titel(nil).first == "Gesichter")
    }
} }
