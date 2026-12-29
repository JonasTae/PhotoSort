import Foundation
import AppKit
import ImageIO
import SwiftUI
import Testing
@testable import PhotoSort

/// Alles nacheinander, weil die Tests denselben Datenordner umstellen
@Suite(.serialized) enum Alle {}

/// Ganze Abläufe mit künstlichen Fotos in einem eigenen Datenordner. Nie an echten Quellen.
extension Alle { @Suite @MainActor final class Ablaeufe {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func warte(_ was: String = "", _ f: () -> Bool) async throws {
        for _ in 0..<600 { if f() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func namen(_ u: URL) -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).filter { $0.hasSuffix(".jpg") }) }
    private func modell(_ apple: Quelle? = nil) -> Modell { let m = Modell(); m.testQuelle = apple ?? FalscheFotos(); m.starten(); if m.frage == nil, m.einst.geschuetzt.isEmpty { m.einst.geschuetzt = "Muster" }; return m }

    @Test func ordnerVonAnfangBisEnde() async throws {
        let o = ort.appendingPathComponent("Strand"), m = modell()
        try Testbilder.ordner(o, serien: [3, 4], schutz: true)
        let vorher = namen(o)
        try await m.ordnerDazu(o, unterordner: false)
        try await warte("öffnen") { m.job == nil }
        #expect(m.album?.name == "Strand" && m.bilder.count == 9 && m.frage == nil)
        #expect(m.serien.map(\.fotos.count) == [3, 4])
        #expect(m.imVergleich)

        // Entscheiden, widerrufen, wiederholen
        let s = m.serie!
        m.nurDieses(s, s.fotos[1]); #expect(s.fotos.map(m.behalten) == [false, true, false])
        m.widerrufen(); #expect(m.behalten(s.fotos[0]))
        m.wiederholen(); #expect(!m.behalten(s.fotos[0]))
        m.fertigWeiter(); #expect(m.raus.count == 2 && m.serie?.id == m.serien[1].id)
        let g = m.serien[1].fotos.first { $0.geschuetzt }!
        m.umschalten(g); #expect(m.behalten(g))
        m.fertigWeiter(); #expect(m.durch && m.weiterMit == nil)
        #expect(m.behalten(g))
        let raus = Set(m.raus.map(\.foto.name)); #expect(raus.count >= 4 && !raus.contains { $0.contains("Muster") })
        #expect(m.allesSichern())

        // Nach einem Neustart ist alles noch da
        let m2 = modell(); try await warte("neu starten") { m2.album != nil && m2.alben[.ordner] != nil }
        #expect(Set(m2.raus.map(\.foto.name)) == raus && m2.durch)
        #expect(m2.stand(m2.alben[.ordner]![0])?.fertig == 2)

        // Anwenden und zurückholen
        m2.anwenden(); try await warte("anwenden") { m2.arbeitet == nil }
        #expect(m2.frage == nil && namen(o) == vorher.subtracting(raus) && namen(o.appendingPathComponent("Aussortiert")) == raus)
        #expect(m2.bilder.count == 9 - raus.count && m2.raus.isEmpty && m2.sicherungen.count == 1)
        m2.zurueckholenFragen(); m2.frage!.ja(); m2.frage = nil
        try await warte("zurückholen") { m2.arbeitet == nil }
        #expect(m2.frage == nil && namen(o) == vorher && !FileManager.default.fileExists(atPath: o.appendingPathComponent("Aussortiert").path))
        #expect(m2.bilder.count == 9 && m2.sicherungen.isEmpty && m2.raus.isEmpty)
    }

    @Test func drehen() async throws {
        let o = ort.appendingPathComponent("Drehen"), m = modell()
        try Testbilder.ordner(o, serien: [3], einzelne: 0)
        // Als wären die Fotos älter: Die Kennung hängt an der Änderungszeit in ganzen Sekunden
        for n in namen(o) { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: o.appendingPathComponent(n).path) }
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let p = m.serie!.fotos[1], u = o.appendingPathComponent(p.foto.name), vorher = try Data(contentsOf: u)
        m.umschalten(p); let auswahl = m.behalten(p)
        m.drehen(p, 90); try await warte("drehen") { m.arbeitet == nil }
        let q = m.bild(p.id)!
        #expect(q.dreh == 90 && q.breite < q.hoehe && m.gedrehte.count == 1 && m.behalten(q) == auswahl)
        #expect(try Data(contentsOf: u) == vorher)                  // das Original bleibt, bis man es will
        m.originaleDrehenFragen(); m.frage!.ja(); m.frage = nil
        try await warte("Original") { m.arbeitet == nil }
        #expect(m.frage == nil && m.gedrehte.isEmpty)
        let a = Bilddatei.lies(u); #expect(a.breite == 900 && a.hoehe == 1350 && a.zeit != nil)
        let neu = m.bilder.first { $0.foto.name == p.foto.name }!
        #expect(neu.id != p.id && neu.foto.breite == 900 && m.behalten(neu) == auswahl)
        // Die Kennung passt weiter zur Datei: neu laden ändert nichts
        m.neuLaden(); try await warte("neu laden") { m.job == nil }
        #expect(m.bild(neu.id) != nil && m.bilder.count == 3)
        // Viermal gedreht ergibt wieder dieselben Bilddaten
        for _ in 0..<3 { try Bilddatei.dreheJPEG(u, grad: 90) }
        #expect(try Data(contentsOf: u) == vorher)
    }

    @Test func fotosAppOhneEchteMediathek() async throws {
        let q = FalscheFotos(); try q.fuelle(ort.appendingPathComponent("mediathek"))
        let m = modell(q); try await warte("Alben") { m.alben[.apple]?.count == 2 }
        m.oeffnen(m.alben[.apple]!.first { $0.name == "Urlaub" }!); try await warte("öffnen") { m.job == nil }
        #expect(m.serien.count == 2 && m.darfAendern)
        let s = m.serie!; m.nurDieses(s, s.fotos[0]); m.fertigWeiter()
        q.kaputt = true; m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        #expect(m.frage?.nurInfo == true && m.sicherungen.isEmpty && m.raus.count == 2 && q.drin.count == 8); m.frage = nil
        q.kaputt = false; m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        #expect(m.frage == nil && q.drin.count == 6 && m.bilder.count == 6)
        m.zurueckholenFragen(); m.frage!.ja(); m.frage = nil; try await warte("zurück") { m.arbeitet == nil }
        #expect(q.drin.count == 8 && m.bilder.count == 8)
        // Geteiltes Album: nur ansehen
        m.oeffnen(m.alben[.apple]!.first { $0.name == "Geteilt" }!); try await warte("öffnen") { m.job == nil }
        #expect(!m.darfAendern)
    }

    @Test func abbrechenLaesstAllesHeil() async throws {
        let o = ort.appendingPathComponent("Viele"), m = modell()
        try Testbilder.ordner(o, serien: [3, 3, 3, 3])
        try await m.ordnerDazu(o, unterordner: false); m.abbrechen(); try await warte("abbrechen") { m.job == nil }
        #expect(m.album == nil && m.frage == nil)
        m.oeffnen(AlbumInfo(id: Ordner.albumKennung(realerPfad(o)), quelle: .ordner, name: "Viele", anzahl: 14)); try await warte("öffnen") { m.job == nil }
        #expect(m.bilder.count == 14)
    }

    @Test func kaputteEinstellungenBleibenUnberuehrt() async throws {
        try Data("{kaputt".utf8).write(to: Ablage.einstellungen)
        let m = modell(); #expect(m.frage != nil)
        m.einst.geschuetzt = "x"; m.allesSichern()
        #expect(try String(contentsOf: Ablage.einstellungen, encoding: .utf8) == "{kaputt")
    }

    /// Spielt ein Immich nach
    private final class Immichlage { var herz = Set<String>(), archiv = Set<String>(), papierkorb = Set<String>(), weg = Set<String>(), fremd = Set<String>(), mitPapierkorb = true, alt = false, patch = false, hash: [String: String] = [:] }
    private func immich(_ o: URL, _ lage: Immichlage = Immichlage()) throws -> Testserver {
        try Testbilder.ordner(o, serien: [3, 3])
        let namen = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted(), alle = Dictionary(uniqueKeysWithValues: namen.enumerated().map { ("a-\($0)", $1) })
        var drin = Set(alle.keys), drehung: [String: Any] = [:]
        return try Testserver { a in
            if a.kopf["x-api-key"] != "test" { return .json(["message": "Invalid API key"], 401) }
            let p = String(a.pfad.dropFirst(4)), t = p.split(separator: "/").map(String.init)
            func foto(_ i: String) -> [String: Any] { let d = Bilddatei.lies(o.appendingPathComponent(alle[i]!)); return ["id": i, "type": "IMAGE", "originalFileName": alle[i]!, "isFavorite": lage.herz.contains(i), "thumbhash": lage.hash[i] ?? "kFgGHQ==", "localDateTime": d.zeit! + ".000Z", "exifInfo": ["fileSizeInByte": 1000]] }
            switch (a.methode, p) {
            case ("GET", "/albums"): return .json(a.abfrage.isEmpty ? [["id": "alb-1", "albumName": "Test", "assetCount": drin.count, "albumThumbnailAssetId": "a-0"]] : [])
            case ("GET", "/albums/alb-1"): return .json(["id": "alb-1", "assetCount": drin.subtracting(lage.papierkorb).subtracting(lage.weg).count, "assets": []])
            case ("POST", "/search/metadata"):
                // Ohne Album zählt die ganze Bibliothek nach Aufnahmezeit, wie beim echten Server auch mit archivierten Fotos
                let zeit = a.json["takenAfter"] as? String, iso = ISO8601DateFormatter(), von = zeit.flatMap(iso.date), bis = (a.json["takenBefore"] as? String).flatMap(iso.date)
                let menge = zeit == nil ? drin : Set(alle.keys.filter { i in let d = Zeit.lies(Bilddatei.lies(o.appendingPathComponent(alle[i]!)).zeit!)!; return d >= von! && bis.map { d < $0 } ?? true })
                let s = a.json["page"] as! Int, l = menge.subtracting(lage.papierkorb).subtracting(lage.weg).sorted(), k = (s - 1) * 5
                return .json(["assets": ["items": l.dropFirst(k).prefix(5).map { foto($0).merging(["visibility": lage.archiv.contains($0) ? "archive" : "timeline"]) { x, _ in x } }, "nextPage": k + 5 < l.count ? "\(s + 1)" : NSNull()] as [String: Any]])
            case ("DELETE", "/albums/alb-1/assets"), ("PUT", "/albums/alb-1/assets"):
                let ids = a.json["ids"] as! [String]; if a.methode == "PUT" { drin.formUnion(ids) } else { drin.subtract(ids) }
                return .json(ids.map { ["id": $0, "success": true] })
            case ("GET", "/server/features"): return .json(["trash": lage.mitPapierkorb])
            case ("DELETE", "/assets"), ("PUT", "/assets"), ("PATCH", "/assets"), ("POST", "/trash/restore/assets"):
                let ids = Set(a.json["ids"] as! [String])
                if a.methode == "PUT", lage.patch { return .json(["message": "Cannot PUT"], 404) }
                if !ids.isDisjoint(with: lage.fremd.union(lage.weg)) { return .json(["message": "Not found or no access"], 400) }
                switch a.methode {
                case "DELETE": if a.json["force"] as? Bool == true || !lage.mitPapierkorb { lage.weg.formUnion(ids) } else { lage.papierkorb.formUnion(ids) }
                case "POST": lage.papierkorb.subtract(ids); return .json(["count": ids.count])
                default:
                    // Alte Versionen übergehen visibility stillschweigend, neue isArchived
                    guard let an = lage.alt ? a.json["isArchived"] as? Bool : (a.json["visibility"] as? String).map({ $0 == "archive" }) else { break }
                    if an { lage.archiv.formUnion(ids) } else { lage.archiv.subtract(ids) }
                }
                return Testserver.Antwort(code: 204)
            default:
                if t.count == 2, t[0] == "assets" { return .json(foto(t[1]).merging(["width": 1350, "height": 900, "isArchived": lage.archiv.contains(t[1])]) { x, _ in x }) }      // die Auflösung steht nur hier
                if t.last == "thumbnail" { return .bild(o.appendingPathComponent(alle[t[1]]!)) }
                if t.last == "edits" { if a.methode == "PUT" { drehung[t[1]] = a.json["edits"] }; return .json(["edits": drehung[t[1]] ?? []]) }
                return .json(["message": "?"], 404)
            }
        }
    }
    @Test func immichVonAnfangBisEnde() async throws {
        let lage = Immichlage(), m = modell(), s = try immich(ort.appendingPathComponent("immich"), lage)
        await #expect(throws: (any Error).self) { try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "falsch")) }
        #expect(m.einst.immich.schluessel.isEmpty)
        try await m.verbinden(.immich, Zugang(url: s.adresse + "/", schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(m.alben[.immich]![0]); try await warte("öffnen") { m.job == nil }
        #expect(m.frage == nil && m.serien.count == 2 && m.bilder.count == 8 && m.bilder.allSatisfy { $0.foto.breite == 1350 })
        let r = m.serie!; m.nurDieses(r, r.fotos[0]); m.fertigWeiter(); let weg = m.raus.count
        m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.count == 8 - weg)
        m.zurueckholenFragen(); m.frage!.ja(); m.frage = nil; try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.count == 8)
        m.drehen(m.serie!.fotos[0], 90); try await warte("drehen") { m.arbeitet == nil }
        m.originaleDrehenFragen(); m.frage!.ja(); m.frage = nil; try await warte("Original") { m.arbeitet == nil }
        #expect(m.frage == nil && m.gedrehte.isEmpty)
        // In Immich zugeschnitten: Nur dieses eine Vorschaubild kommt neu
        m.neuLaden(); try await warte("neu laden") { m.job == nil }; let vorher = Dictionary(uniqueKeysWithValues: m.bilder.map { ($0.id, $0.stand) })
        lage.hash["a-3"] = "neu=="; m.neuLaden(); try await warte("bearbeitet") { m.job == nil }
        #expect(m.bilder.count == 8 && m.bilder.filter { vorher[$0.id] != $0.stand }.map(\.id) == ["a-3"])
    }

    private func tag(_ s: String) -> Date { Zeit.lies(s + "T12:00:00")! }
    @Test func zeitraumKennung() throws {
        for z in [Zeitraum(.apple, monate: 1), Zeitraum(.immich, monate: 12), Zeitraum(.immich, von: tag("2025-07-10"), bis: tag("2025-08-02"))] { #expect(Zeitraum(z.id) == z && Kennung.gueltig(z.id)) }
        for id in ["apple_1", "alb-1", "apple_zeit_", "apple_zeit_0m", "quatsch_zeit_3m", "apple_zeit_20250710", "apple_zeit_2025071x_20250802"] { #expect(Zeitraum(id) == nil, "\(id)") }
        #expect(Zeitraum(.apple, monate: 1).name == "Letzter Monat" && Zeitraum(.apple, monate: 3).name == "Letzte 3 Monate")
        #expect(Zeitraum(.apple, von: tag("2025-08-02"), bis: tag("2025-07-10")).name == "10. Juli bis 2. August 2025")         // vertauscht macht nichts
        #expect(Zeitraum(.apple, von: tag("2025-07-10"), bis: tag("2025-07-10")).name == "10. Juli 2025")
        let k = Calendar.current, g = Zeitraum(.apple, monate: 1).grenzen(tag("2026-03-31"))
        #expect(k.dateComponents([.month, .day, .hour], from: g.von) == DateComponents(month: 2, day: 28, hour: 0) && g.bis == nil)
        let f = Zeitraum(.apple, von: tag("2025-07-10"), bis: tag("2025-07-10"))
        #expect(f.enthaelt(Foto(id: "a", name: "", zeit: "2025-07-10T23:59:59")) && !f.enthaelt(Foto(id: "a", name: "", zeit: "2025-07-11T00:00:00")) && !f.enthaelt(Foto(id: "a", name: "", zeit: "2025-07-09T23:59:59")))
        // Ein Album kennt kein Archiv und ein Zeitraum kein „aus dem Album nehmen“
        #expect(QuellenID.apple.zeitinfo?.arten == [.papierkorb] && Set(QuellenID.immich.zeitinfo?.arten ?? []) == [.archiv, .papierkorb, .loeschen] && QuellenID.ordner.zeitinfo == nil)
        var e = EinstellungenDatei(); #expect(e.aktion(.apple, zeitraum: true) == .papierkorb && e.aktion(.apple) == .album && e.aktion(.immich, zeitraum: true) == .archiv)
        e.setze(.immich, .papierkorb, zeitraum: true); #expect(e.aktion(.immich, zeitraum: true) == .papierkorb && e.aktion(.immich) == .album)
        e.setze(.immich, .album, zeitraum: true); #expect(e.aktion(.immich, zeitraum: true) == .archiv)
    }
    /// Fotos-App: Zeiträume neben den Alben, Papierkorb nur nach Bestätigung, Vorschaubilder werden nicht doppelt geladen
    @Test func zeitraumInFotos() async throws {
        let q = FalscheFotos(); try q.fuelle(ort.appendingPathComponent("mediathek"))
        let m = modell(q); try await warte("Alben") { m.alben[.apple]?.count == 2 }
        #expect(m.zeitraeume(.apple).map(\.name) == ["Letzter Monat", "Letzte 3 Monate", "Letzte 6 Monate", "Letzte 12 Monate"] && m.zeitraeume(.ordner).isEmpty)
        m.oeffnen(m.alben[.apple]!.first { $0.name == "Urlaub" }!); try await warte("öffnen") { m.job == nil }
        let geladen = q.geladen; #expect(geladen == 8)
        let z = Zeitraum(.apple, von: tag("2025-07-10"), bis: tag("2025-07-31"))
        m.oeffnen(z.album()); try await warte("Zeitraum") { m.job == nil }
        #expect(m.frage == nil && m.album?.id == z.id && m.bilder.count == 8 && m.serien.count == 2 && m.darfAendern && q.geladen == geladen && m.imBehaelter == "im Zeitraum")
        #expect(m.zeitraeume(.apple).last?.name == "10. bis 31. Juli 2025" || m.zeitraeume(.apple).last?.name == z.name)
        let s = m.serie!; m.nurDieses(s, s.fotos[0]); m.fertigWeiter(); let weg = Set(m.raus.map(\.id)); #expect(weg.count == 2)
        // Ein anderer Zeitraum kennt die Entscheidung schon, das Album nicht
        let y = Zeitraum(.apple, von: tag("2025-07-01"), bis: tag("2025-07-31"))
        m.oeffnen(y.album()); try await warte("zweiter") { m.job == nil }; #expect(Set(m.raus.map(\.id)) == weg)
        m.anwenden(); #expect(m.frage?.gefahr == true && q.geloescht.isEmpty); m.frage!.ja(); m.frage = nil; try await warte("Papierkorb") { m.arbeitet == nil }
        #expect(m.frage == nil && Set(q.geloescht) == weg && m.bilder.count == 6 && m.sicherungen.isEmpty)
        m.oeffnen(z.album()); try await warte("wieder") { m.job == nil && m.bilder.count == 6 }; #expect(m.raus.isEmpty)
        m.oeffnen(m.alben[.apple]!.first { $0.name == "Urlaub" }!); try await warte("Album") { m.job == nil }
        #expect(m.aktion == .album && m.imBehaelter == "im Album")
        m.zeitraumVergessen(z.album()); #expect(!m.zeitraeume(.apple).contains { $0.id == z.id })
        if let o = ProcessInfo.processInfo.environment["BILDER"] {
            for (n, v, g) in [("zeitraeume", AnyView(BibliothekAnsicht(quelle: .apple)), NSSize(width: 980, height: 620)), ("einstellungen", AnyView(AussortierenReiter()), NSSize(width: 560, height: 900))] {
                let f = NSWindow(contentRect: NSRect(origin: .zero, size: g), styleMask: [.titled], backing: .buffered, defer: false); f.isReleasedWhenClosed = false
                let h = NSHostingView(rootView: v.environment(m).background(Color(nsColor: .windowBackgroundColor))); h.frame = NSRect(origin: .zero, size: g); f.contentView = h; h.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(500)); let b = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds)); h.cacheDisplay(in: h.bounds, to: b)
                try b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: o).appendingPathComponent(n + ".png"))
            }
        }
    }
    /// Immich: suchen nach Aufnahmezeit, archivieren ohne ein Album anzufassen, zurückholen
    @Test func zeitraumInImmich() async throws {
        let lage = Immichlage(), m = modell(), s = try immich(ort.appendingPathComponent("immich"), lage)
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        #expect(m.zeitraeume(.immich).count == 4)
        lage.archiv = ["a-7"]                                                 // schon archiviert: gehört nicht in die Zeitleiste
        let z = Zeitraum(.immich, von: tag("2025-07-10"), bis: tag("2025-07-31")), y = Zeitraum(.immich, von: tag("2025-07-01"), bis: tag("2025-07-31"))
        m.oeffnen(z.album()); try await warte("öffnen") { m.job == nil }
        #expect(m.frage == nil && m.bilder.count == 7 && m.serien.count == 2 && m.aktion == .archiv)
        let r = m.serie!; m.nurDieses(r, r.fotos[0]); m.fertigWeiter(); let weg = Set(m.raus.map(\.id)); #expect(weg.count == 2)
        m.oeffnen(y.album()); try await warte("zweiter") { m.job == nil }; #expect(Set(m.raus.map(\.id)) == weg)
        m.anwenden(); #expect(m.frage == nil); try await warte("archivieren") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.archiv == weg.union(["a-7"]) && m.bilder.count == 5 && m.sicherungen.count == 1)
        m.zurueckholenFragen(); m.frage!.ja(); m.frage = nil; try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.archiv == ["a-7"] && m.bilder.count == 7 && m.raus.isEmpty)
        m.oeffnen(z.album()); try await warte("erster") { m.job == nil }; #expect(m.raus.isEmpty)       // die alte Entscheidung kommt nicht wieder
        #expect(!s.anfragen.contains { $0.pfad.hasPrefix("/api/albums/") })
        // Außerhalb der Zeit ist nichts
        m.oeffnen(Zeitraum(.immich, von: tag("2024-01-01"), bis: tag("2024-01-31")).album()); try await warte("leer") { m.job == nil }; #expect(m.bilder.isEmpty || m.frage != nil)
    }

    /// Archiv, Papierkorb und Löschen in Immich, Löschen nur nach Bestätigung
    @Test(arguments: [(false, false), (true, false), (false, true)]) func immichArten(alt: Bool, patch: Bool) async throws {
        let lage = Immichlage(); lage.alt = alt; lage.patch = patch
        let m = modell(), s = try immich(ort.appendingPathComponent("immich"), lage)
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(m.alben[.immich]![0]); try await warte("öffnen") { m.job == nil }
        func waehle() -> Set<String> { let r = m.serien.first { !m.istFertig($0) } ?? m.serie!; m.nurDieses(r, r.fotos[0]); m.zeige(r); m.fertigWeiter(); return Set(m.raus.map(\.id)) }
        var ids = waehle(); #expect(ids.count == 2)

        // Beim Löschen passiert ohne Bestätigung nichts
        for a in [Aktion.papierkorb, .loeschen] { m.einst.setze(.immich, a); m.anwenden(); #expect(m.frage?.gefahr == true && m.frage?.text.contains("„Aussortieren“") == true); m.frage = nil }
        #expect(m.arbeitet == nil && lage.archiv.isEmpty && lage.papierkorb.isEmpty && lage.weg.isEmpty && m.raus.count == 2)
        m.einst.setze(.immich, .ordner); #expect(m.aktion == .album)                 // gibt es hier nicht, dann gilt der Standard

        // Archiv und zurück. Was vorher schon im Archiv war, bleibt dort.
        lage.archiv = [ids.sorted()[0]]
        m.einst.setze(.immich, .archiv); m.anwenden(); #expect(m.frage == nil); try await warte("archivieren") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.archiv == ids && m.bilder.count == 6 && m.sicherungen.count == 1)
        #expect(m.hinweis?.text.contains("archiviert") == true && m.hinweis?.text.contains("Einstellungen") == true)          // kein Fragen, nur der Hinweis
        m.zurueckholenFragen(); m.frage!.ja(); m.frage = nil; try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.archiv == [ids.sorted()[0]] && m.bilder.count == 8)

        // Papierkorb aus: nichts anfassen
        ids = waehle(); lage.mitPapierkorb = false
        m.einst.setze(.immich, .papierkorb); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("Papierkorb aus") { m.arbeitet == nil }
        #expect(m.frage?.text.contains("ausgeschaltet") == true && lage.weg.isEmpty && lage.papierkorb.isEmpty && !s.anfragen.contains { $0.methode == "DELETE" && $0.pfad == "/api/assets" }); m.frage = nil
        #expect(m.bereich!.offeneSicherungen().isEmpty)
        // Papierkorb an, ein Foto gehört jemand anderem
        lage.mitPapierkorb = true; lage.fremd = [ids.sorted()[0]]
        m.einst.setze(.immich, .papierkorb); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("Papierkorb") { m.arbeitet == nil }
        #expect(m.frage?.nurInfo == true && lage.papierkorb == [ids.sorted()[1]] && lage.weg.isEmpty && m.bilder.count == 7); m.frage = nil
        lage.fremd = []
        m.zurueckholenFragen(); m.frage!.ja(); m.frage = nil; try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.papierkorb.isEmpty && m.bilder.count == 8)

        // Endgültig: keine Sicherung zum Zurückholen, aber ein Protokoll
        ids = Set(m.raus.map(\.id)).union(waehle()); let offen = m.sicherungen.count
        m.einst.setze(.immich, .loeschen); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("löschen") { m.arbeitet == nil }
        #expect(m.frage == nil && lage.weg == ids && m.sicherungen.count == offen && m.bilder.count == 8 - ids.count)
        #expect(try FileManager.default.contentsOfDirectory(atPath: m.bereich!.sicherungen.path).contains { $0.hasSuffix(".loeschen") })
    }

    @Test func ordnerPapierkorbUndLoeschen() async throws {
        let o = ort.appendingPathComponent("Weg"), korb = ort.appendingPathComponent("korb"), m = modell(), echt = Ordner.inPapierkorb
        defer { Ordner.inPapierkorb = echt }
        try FileManager.default.createDirectory(at: korb, withIntermediateDirectories: true)
        try Testbilder.ordner(o, serien: [3, 3], schutz: true); let vorher = namen(o)
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        #expect(m.info.arten == [.ordner, .papierkorb, .loeschen] && m.aktion == .ordner)
        let s = m.serie!; m.nurDieses(s, s.fotos[0]); m.fertigWeiter(); let raus = Set(m.raus.map(\.foto.name))
        #expect(!raus.isEmpty && !raus.contains { $0.contains("Muster") })
        // Laufwerk ohne Papierkorb: Die Fotos bleiben, nichts wird ersatzweise gelöscht
        Ordner.inPapierkorb = { _ in throw CocoaError(.featureUnsupported) }
        m.einst.setze(.ordner, .papierkorb); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("ohne Korb") { m.arbeitet == nil }
        #expect(m.frage?.text.contains("keinen Papierkorb") == true && namen(o) == vorher); m.frage = nil
        Ordner.inPapierkorb = { try FileManager.default.moveItem(at: $0, to: korb.appendingPathComponent($0.lastPathComponent)) }
        m.einst.setze(.ordner, .papierkorb); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("Korb") { m.arbeitet == nil }
        #expect(m.frage == nil && namen(o) == vorher.subtracting(raus) && namen(korb) == raus && m.sicherungen.isEmpty)
        // Endgültig, als Einstellung gewählt: braucht trotzdem die Bestätigung
        m.einst.setze(.ordner, .loeschen); #expect(m.aktion == .loeschen)
        let t = m.serien.first { !m.istFertig($0) }!; m.zeige(t); m.nurDieses(t, t.fotos[0]); m.fertigWeiter(); let weg = Set(m.raus.map(\.foto.name)); #expect(!weg.isEmpty)
        m.anwenden(); #expect(m.arbeitet == nil && m.frage?.gefahr == true && namen(o) == vorher.subtracting(raus)); let ja = m.frage!.ja; m.frage = nil
        ja(); try await warte("löschen") { m.arbeitet == nil }
        #expect(m.frage == nil && namen(o) == vorher.subtracting(raus).subtracting(weg) && m.sicherungen.isEmpty && namen(korb) == raus)
        #expect(vorher.filter { $0.contains("Muster") }.isSubset(of: namen(o)))
    }

    /// Favoriten bleiben immer, auch wenn das Herz erst nach dem Öffnen dazukam, und lassen sich freigeben
    @Test func favoritenBleiben() async throws {
        let q = FalscheFotos(); try q.fuelle(ort.appendingPathComponent("mediathek"))
        let m = modell(q); try await warte("Alben") { m.alben[.apple]?.count == 2 }
        m.einst.setze(.apple, .papierkorb)
        q.herz = [q.alle[1].id]
        m.oeffnen(m.alben[.apple]!.first { $0.name == "Urlaub" }!); try await warte("öffnen") { m.job == nil }
        let s = m.serie!, fest = s.fotos.first { $0.id == q.alle[1].id }!, frei = s.fotos.filter { $0.id != fest.id }
        #expect(fest.geschuetzt && frei.count == 2 && !frei.contains { $0.geschuetzt })
        m.umschalten(fest); #expect(m.behalten(fest) && m.hinweis?.text.contains("Favoriten") == true)
        for p in frei where m.behalten(p) { m.umschalten(p) }
        m.zeige(s); m.fertigWeiter(); #expect(Set(m.raus.map(\.id)) == Set(frei.map(\.id)))
        // Lässt sich nicht nachsehen, ändert sich nichts
        q.herzKaputt = true; m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("kaputt") { m.arbeitet == nil }
        #expect(m.frage?.text.contains("nichts verändert") == true && q.geloescht.isEmpty && m.raus.count == 2 && m.bereich!.offeneSicherungen().isEmpty); m.frage = nil; q.herzKaputt = false
        // Ein Herz, das seit dem Öffnen dazugekommen ist
        q.herz.insert(frei[0].id); m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("anwenden") { m.arbeitet == nil }
        #expect(q.geloescht == [frei[1].id] && m.frage?.text.contains("ist ein Favorit und bleibt") == true && m.bild(frei[0].id)?.geschuetzt == true && m.raus.isEmpty); m.frage = nil
        // Abgeschaltet gilt wieder die eigene Entscheidung, auch nach dem Speichern
        m.einst.favoriten = false; #expect(m.raus.map(\.id) == [frei[0].id] && m.bild(fest.id)?.geschuetzt == false)
        m.allesSichern(); #expect(try EinstellungenDatei.lies().favoriten == false)
        m.anwenden(); m.frage!.ja(); m.frage = nil; try await warte("noch einmal") { m.arbeitet == nil }
        #expect(m.frage == nil && Set(q.geloescht) == Set(frei.map(\.id)))
    }
    @Test func favoritenInImmich() async throws {
        let lage = Immichlage(), m = modell(), s = try immich(ort.appendingPathComponent("immich"), lage)
        lage.herz = ["a-1"]
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(Zeitraum(.immich, von: tag("2025-07-10"), bis: tag("2025-07-31")).album()); try await warte("öffnen") { m.job == nil }
        #expect(m.bild("a-1")?.geschuetzt == true && m.bilder.filter(\.geschuetzt).count == 1)
        let r = m.serie!; for i in ["a-0", "a-2"] { if m.behalten(m.bild(i)!) { m.umschalten(m.bild(i)!) } }
        m.zeige(r); m.fertigWeiter(); #expect(Set(m.raus.map(\.id)) == ["a-0", "a-2"])
        lage.herz.insert("a-2"); m.anwenden(); try await warte("archivieren") { m.arbeitet == nil }
        #expect(lage.archiv == ["a-0"] && m.frage?.text.contains("Favorit") == true && m.bild("a-2")?.geschuetzt == true)
    }

    /// In der Seitenleiste steht nur, was eingerichtet ist
    @Test func quellenHinzufuegen() async throws {
        let m = modell(); #expect(m.eingerichtete == [.apple])
        m.hinzufuegen(.kamera); #expect(m.eingerichtete == [.apple, .kamera] && m.ort == .quelle(.kamera))
        m.entfernen(.kamera); #expect(m.eingerichtete == [.apple] && m.ort == .start && m.frage == nil)
        m.hinzufuegen(.immich); #expect(m.zugangBlatt == .immich); m.hinzufuegen(.synology); #expect(m.ordnerBlatt == .synology)
        let o = ort.appendingPathComponent("Neu"); try Testbilder.ordner(o, serien: [2])
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil && m.alben[.ordner]?.isEmpty == false }
        #expect(m.eingerichtete == [.apple, .ordner])
        // Aktualisieren findet Neues und meldet sich
        m.aktualisieren(.ordner); try await warte("aktualisieren") { !m.laedt.contains(.ordner) }
        #expect(m.hinweis?.text == "Ordner: aktualisiert, 1 Ordner.")
        // Entfernen fragt nach, lässt die Dateien in Ruhe, und eine noch laufende Abfrage bringt die Quelle nicht zurück
        let dateien = namen(o); m.ort = .quelle(.ordner); m.aktualisieren(.ordner); m.entfernen(.ordner)
        #expect(m.eingerichtete == [.apple, .ordner] && m.frage?.text.contains("„Neu“") == true)
        m.frage!.ja(); m.frage = nil; #expect(m.eingerichtete == [.apple] && m.ort == .start)
        try await Task.sleep(for: .milliseconds(300)); #expect(m.alben[.ordner] == nil && m.zustand[.ordner] == nil && namen(o) == dateien)
        try await m.ordnerDazu(o, unterordner: false); try await warte("wieder da") { m.job == nil && m.alben[.ordner]?.count == 1 }
        // Die Fotos-App bleibt auch nach einem Neustart weg, bis man sie wieder hinzufügt
        m.entfernen(.apple); #expect(m.eingerichtete == [.ordner] && m.alben[.apple] == nil); m.allesSichern()
        #expect(try EinstellungenDatei.lies().fotosAus)
        m.hinzufuegen(.apple); #expect(m.eingerichtete == [.apple, .ordner] && m.ort == .quelle(.apple))
        let n = m.serien.count; m.einzelneZeigen(true); #expect(m.serien.count > n); m.einzelneZeigen(false); #expect(m.serien.count == n)
    }

    /// Legt mit DEMO=<Ordner> künstliche Alben an, um die App anzusehen
    static let demo = ProcessInfo.processInfo.environment["DEMO"]
    @Test(.enabled(if: demo != nil)) func demoAnlegen() async throws {
        let d = URL(fileURLWithPath: Self.demo!); Ablage.wurzel = d.appendingPathComponent("app"); try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
        let m = modell()
        for (name, serien) in [("Wanderung Harz", [2, 3]), ("Garten", [4]), ("Sommer am See", [3, 2, 4, 7, 3, 2, 5, 3])] {
            let o = d.appendingPathComponent(name), g = try Testbilder.ordner(o, serien: serien, einzelne: 5, hoch: [0, 4], personen: 3, schutz: true)
            try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
            let b = m.bereich!; var a = try b.analyse()
            for f in m.album!.fotos { a[f.id]!.faces = g[f.name]! }
            try b.speichere(analyse: a)
        }
        // Ein Ordner für Lightroom mit einer fertigen Serie
        let o = d.appendingPathComponent("Hochzeit"); _ = try Testbilder.ordner(o, serien: [3, 2], einzelne: 3)
        try await m.ordnerDazu(o, unterordner: false, art: .xmp); try await warte("öffnen") { m.job == nil }
        let s = m.serie!; m.nurDieses(s, s.fotos[0]); m.fertigWeiter()
        m.allesSichern()
    }
} }

private func realerPfad(_ u: URL) -> String { let p = realpath(u.path, nil)!; defer { free(p) }; return String(cString: p) }

/// Spielt die Fotos-App nach. Bilder liegen in einem Testordner.
final class FalscheFotos: Quelle, @unchecked Sendable {
    let id = QuellenID.apple, parallel = 4
    var ordner: URL?, alle: [Foto] = [], drin: [String] = [], kaputt = false
    var herz = Set<String>(), herzKaputt = false
    func favoriten(_ fotos: [Foto]) throws -> Set<String> { if herzKaputt { throw Fehler("keine Antwort") }; return herz.intersection(fotos.map(\.id)) }
    func fuelle(_ o: URL) throws {
        try Testbilder.ordner(o, serien: [3, 3]); ordner = o
        alle = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted().map { n in let a = Bilddatei.lies(o.appendingPathComponent(n)); return Foto(id: "ABC_\(n.prefix(8))_L0", name: n, zeit: a.zeit!, breite: a.breite, hoehe: a.hoehe) }
        drin = alle.map(\.id)
    }
    func alben() throws -> [AlbumInfo] { ordner == nil ? [] : [AlbumInfo(id: "apple_1", quelle: .apple, name: "Urlaub", anzahl: drin.count), AlbumInfo(id: "apple_2", quelle: .apple, name: "Geteilt", anzahl: drin.count, geteilt: true, aenderbar: false)] }
    func titelbild(_ album: AlbumInfo) throws -> CGImage { throw Fehler("keins") }
    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] { alle.filter { drin.contains($0.id) && Zeitraum(album.id)?.enthaelt($0) != false }.map { var f = $0; f.favorit = herz.contains(f.id) ? true : nil; return f } }
    func zaehle(_ z: Zeitraum) -> Int? { alle.filter { drin.contains($0.id) && z.enthaelt($0) }.count }
    var geladen = 0; private let zaun = NSLock()
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) { zaun.withLock { geladen += 1 }; return (try Data(contentsOf: ordner!.appendingPathComponent(foto.name)), "jpg") }
    func hinweis(_ fehler: [(name: String, text: String)]) -> String { "fehlt" }
    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] { if kaputt { throw Fehler("nicht erlaubt") }; let w = Set(fotos.map(\.id)); drin.removeAll { w.contains($0) }; return fotos.map { Ergebnis(id: $0.id) } }
    var geloescht: [String] = []
    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] { if art == .papierkorb { geloescht += fotos.map(\.id) }; return try entfernen(album, fotos) }
    func zurueckholen(_ s: Sicherung) throws -> Int { drin += s.entfernt; return s.entfernt.count }
    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] { fotos.map { Ergebnis(id: $0.0.id) } }
}
