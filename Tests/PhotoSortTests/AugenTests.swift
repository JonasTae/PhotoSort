import CoreGraphics
import Foundation
import Kombinieren
import Testing
@testable import PhotoSort
import Testgesichter

/// Aussortierte Fotos bleiben in ihrer Serie, und geschlossene Augen lassen sich ersetzen. Gerechnete Gesichter, keine echten Personen.
extension Alle { @Suite @MainActor final class AugenTests {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-augen-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func warte(_ was: String, _ f: () -> Bool) async throws {
        for _ in 0..<800 { if f() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func modell() -> Modell { let m = Modell(); m.testQuelle = FalscheFotos(); m.starten(); return m }
    private func gesichter(_ name: String, _ aendere: (inout [Aufnahme]) -> Void = { _ in }) throws -> URL {
        let o = ort.appendingPathComponent(name); try FileManager.default.createDirectory(at: o, withIntermediateDirectories: true)
        var g = gruppe(); aendere(&g)
        for (i, a) in g.enumerated() { schreibe(rendere(a), o.appendingPathComponent("IMG_\(i + 1).jpg"), zeit: "2026:07:12 12:30:1\(i)") }
        return o
    }
    private func inhalt(_ o: URL) throws -> [String: Data] { Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(atPath: o.path).filter { $0.hasSuffix(".jpg") }.map { ($0, try Data(contentsOf: o.appendingPathComponent($0))) }) }

    // MARK: Aussortierte bleiben in der Serie

    @Test func serieBehaeltAusortierte() async throws {
        let o = ort.appendingPathComponent("Strand"), m = modell()
        try Testbilder.ordner(o, serien: [3, 4], einzelne: 0)
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let s = m.serie!, da = s.fotos[0].id, weg = Set(s.fotos.dropFirst().map(\.id))
        m.nurDieses(s, s.fotos[0]); m.fertigWeiter(); m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        // Die Serie steht noch da, das behaltene Foto vorn und violett, die übrigen als entfernt
        let t = try #require(m.serien.first { $0.fotos.contains { $0.id == da } })
        #expect(t.fotos.count == 3 && t.fotos[0].id == da && t.bestes == da && Set(t.fotos.filter(\.entfernt).map(\.id)) == weg)
        #expect(m.istFertig(t) && m.istFrueher(t) && m.bilder.count == 5 && m.alleBilder.count == 7 && m.raus.isEmpty && m.zurueck.isEmpty)
        // „Alle behalten“ holt nichts zurück, ein Klick merkt nur vor, und widerrufen geht auch
        m.zeige(t); m.alleBehalten(t); #expect(m.zurueck.isEmpty)
        let p = t.fotos[1]; m.umschalten(p); #expect(m.zurueck.map(\.id) == [p.id] && m.raus.isEmpty)
        m.widerrufen(); #expect(m.zurueck.isEmpty); m.wiederholen()
        #expect(!FileManager.default.fileExists(atPath: o.appendingPathComponent(p.foto.name).path))
        m.hinzufuegen(); try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && FileManager.default.fileExists(atPath: o.appendingPathComponent(p.foto.name).path))
        let u = try #require(m.serien.first { $0.fotos.contains { $0.id == da } })
        #expect(u.da.count == 2 && u.fotos.filter(\.entfernt).count == 1 && m.behalten(m.bild(p.id)!) && m.istFertig(u) && m.bilder.count == 6)
        // Das andere bleibt in der Sicherung und lässt sich weiter zurückholen
        #expect(m.sicherungen.count == 1 && m.raus.isEmpty)

        // Vorschaubilder löschen verschont die aussortierten
        let rest = weg.subtracting([p.id]).first!, id = m.album!.id
        try Speicher.vorschauenLoeschen(ohne: nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: Ablage.daten.appendingPathComponent(id).appendingPathComponent("bilder").path).map { String($0.prefix { $0 != "." }) } == [rest])
        #expect(m.allesSichern())
        // Nach einem Neustart und neuem Laden ist alles wieder da
        let n = modell(); try await warte("Alben") { n.alben[.ordner]?.isEmpty == false }
        n.oeffnen(n.alben[.ordner]![0]); try await warte("neu öffnen") { n.job == nil }
        #expect(n.bilder.count == 6 && n.alleBilder.filter(\.entfernt).map(\.id) == [rest])
        n.umschalten(n.bild(rest)!); n.hinzufuegen(); try await warte("letztes") { n.arbeitet == nil }
        #expect(n.frage == nil && n.bilder.count == 7 && n.sicherungen.isEmpty && !n.alleBilder.contains(where: \.entfernt))
        #expect(!FileManager.default.fileExists(atPath: o.appendingPathComponent("Aussortiert").path))
    }

    // MARK: Augen

    @Test func augenImOrdner() async throws {
        let o = try gesichter("Gruppe"), vorher = try inhalt(o), m = modell()
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let s = try #require(m.serie); #expect(s.fotos.count == 3 && s.fotos.allSatisfy(m.augenZu))
        let p = s.fotos[0]; m.augenPruefen(p)
        let a = try #require(m.augen); #expect(m.blatt == .augen); try await warte("prüfen") { !a.rechnet }
        #expect(a.geht && a.fehler == nil && a.zue.count == 1 && a.titel == "Gesichter tauschen" && a.montage?.grund == 0, "\(a.titel) \(a.text)")
        #expect(try inhalt(o) == vorher)                            // prüfen ändert nichts
        m.augenSichern(a); try await warte("sichern") { m.arbeitet == nil }
        let danach = try inhalt(o), name = "\((p.foto.name as NSString).deletingPathExtension) Augen offen.jpg"
        #expect(m.frage == nil && Set(danach.keys) == Set(vorher.keys).union([name]) && vorher.allSatisfy { danach[$0] == $1 }, "\(m.frage?.text ?? "")")
        let neu = try #require(m.bilder.first { $0.foto.name == name })
        #expect(m.serie?.fotos.contains { $0.id == neu.id } == true && neu.datum == p.datum, "\(neu.foto.zeit) \(p.foto.zeit)")
        #expect(neu.foto.pixel == p.foto.pixel && m.behalten(neu) && !m.augenZu(neu))
        #expect(neu.hauptgesichter.count == 3 && neu.hauptgesichter.allSatisfy { (Serien.augen($0) ?? 0) >= Augenpruefung.zu })
        // Es gleicht dem ursprünglichen fast ganz und würde ohne den Vermerk als Kopie gelten
        #expect(neu.kopie == nil && m.bild(p.id)?.kopie == nil && (m.bild(neu.id)?.punkte ?? 0) > 1)
        var ohne = [p, neu]; Kopien.finde(&ohne, try m.bereich!.analyse()); #expect(ohne.contains { $0.kopie != nil })
        #expect(m.fokusBild?.id == neu.id && m.augen == nil && m.blatt == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: o.path).allSatisfy { !$0.hasSuffix(".tmp") })
    }

    /// Tauschen geht auch, wenn niemand die Augen zu hat oder alle anderen Fassungen sie zu haben. PhotoSort ordnet nur und lehnt nichts ab.
    @Test func tauschenOhneAugenpruefung() async throws {
        let o = try gesichter("Offen") { g in for i in g.indices { for k in 0..<3 { g[i].koepfe[k].offen = i > 0 && k == 0 ? 0 : 1 } } }, m = modell()
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let p = try #require(m.alleBilder.first { $0.foto.name == "IMG_1.jpg" }); #expect(!m.augenZu(p) && m.tauschMoeglich(p)); m.augenPruefen(p)
        let a = try #require(m.augen); try await warte("suchen") { !a.rechnet }
        #expect(a.tauschbar.count == 3 && !a.geht && a.titel == "Gesichter tauschen" && a.text.hasPrefix("Wähle eine Person"), "\(a.titel) \(a.text)")
        for k in a.personen { #expect(k.kandidaten.count == 2); #expect(!k.kandidaten.map(a.hinweis).contains { $0.contains("geht nicht") || $0.contains("passt nicht") }) }
        // Ausdrücklich ein Gesicht mit geschlossenen Augen
        let l = a.personen[0]; a.nimm(l, l.kandidaten[0].foto); try await warte("nehmen") { !a.rechnet }
        #expect(a.geht && !a.text.contains("geht nicht") && !a.text.contains("passt nicht"), "\(a.text)")
        // „Nur Augen“ gilt nur für diese Person, bleibt beim Wechsel des Fotos und wird genau so gesichert
        a.nimm(a.personen[0], teil: .augen); try await warte("nur Augen") { !a.rechnet }; #expect(a.teil(a.personen[0]) == .augen && a.teil(a.personen[1]) == nil)
        a.nimm(a.personen[0], teil: .gesicht); try await warte("ganz") { !a.rechnet }; #expect(a.teil(a.personen[0]) == .gesicht)
        a.nimm(a.personen[0], teil: .augen); try await warte("nur Augen") { !a.rechnet }
        a.nimm(a.personen[0], l.kandidaten[1].foto); try await warte("anderes Foto") { !a.rechnet }
        #expect(a.personen[0].gewaehlt == l.kandidaten[1].foto && a.teil(a.personen[0]) == .augen && a.wahl.map(\.teil) == [.augen])
        m.augenSichern(a); try await warte("sichern") { m.arbeitet == nil }
        let neu = try #require(m.bilder.first { $0.foto.name == "IMG_1 andere Gesichter.jpg" }, "\(m.frage?.text ?? "")")
        #expect((Serien.augen(neu.hauptgesichter.min { $0.x < $1.x }!) ?? 1) < Augenpruefung.zu && m.bilder.count == 4)
    }
    /// Auch was PhotoSort weit hinten einordnet, lässt sich wählen und in voller Auflösung sichern
    @Test func ueberstimmen() async throws {
        let o = try gesichter("Dunkel") { g in for i in g.indices { for k in 0..<3 { g[i].koepfe[k].offen = 1 } }; for i in 1..<3 { g[i].koepfe[0].haar = SIMD3(0.9, 0.85, 0.7) } }, m = modell()
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let p = try #require(m.alleBilder.first { $0.foto.name == "IMG_1.jpg" }), g = try #require(p.hauptgesichter.min { $0.x < $1.x })
        m.gesichtSuchen(p, g); let a = try #require(m.augen); try await warte("suchen") { !a.rechnet }
        let k = try #require(a.personen.first?.kandidaten.last); #expect(k.urteil == .schlecht && !a.titel.contains("geht"), "\(k) \(a.titel)")
        a.nimm(a.personen[0], k.foto); try await warte("nehmen") { !a.rechnet }; #expect(a.geht)
        m.augenSichern(a); try await warte("sichern") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.contains { $0.foto.name == "IMG_1 anderes Gesicht.jpg" } && m.hinweis?.text.contains("Übergang") == true, "\(m.frage?.text ?? "") \(m.hinweis?.text ?? "")")
    }

    /// Ein aussortiertes und ein hier gedrehtes Foto dürfen helfen, und das neue Foto liegt richtig herum
    @Test func augenAusAussortierten() async throws {
        let o = try gesichter("Gedreht") { $0 = Array($0.prefix(2)) }, m = modell()
        try await m.ordnerDazu(o, unterordner: false); try await warte("öffnen") { m.job == nil }
        let s = try #require(m.serie); m.nurDieses(s, s.fotos[0]); m.fertigWeiter(); m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        let p = try #require(m.bilder.first); #expect(m.bilder.count == 1 && m.augenZu(p))
        m.augenPruefen(p); let a = try #require(m.augen); try await warte("prüfen") { !a.rechnet }
        #expect(a.geht && a.wahl.allSatisfy { $0.aus.entfernt })
        m.augenSichern(a); try await warte("sichern") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.count == 2 && m.alleBilder.count == 3, "\(m.frage?.text ?? "")")
    }

    // MARK: Immich

    private final class Lage: @unchecked Sendable { var dazu: [String: Data] = [:], felder: [String] = [], neueVersion = false, ohneRecht = false, abgelehnt = 0 }
    /// Spielt ein Immich nach, das Originale liefert und neue Fotos annimmt
    private func immich(_ o: URL, _ lage: Lage) throws -> Testserver {
        let namen = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted(), alle = Dictionary(uniqueKeysWithValues: namen.enumerated().map { ("a-\($0)", $1) })
        var drin = Set(alle.keys)
        return try Testserver { a in
            let p = String(a.pfad.dropFirst(4)), t = p.split(separator: "/").map(String.init)
            func datei(_ i: String) -> Data? { lage.dazu[i] ?? alle[i].flatMap { try? Data(contentsOf: o.appendingPathComponent($0)) } }
            func foto(_ i: String) -> [String: Any] {
                let u = FileManager.default.temporaryDirectory.appendingPathComponent("immich-\(UUID().uuidString).jpg"); try? datei(i)!.write(to: u); defer { try? FileManager.default.removeItem(at: u) }
                let d = Bilddatei.lies(u)
                return ["id": i, "type": "IMAGE", "originalFileName": alle[i] ?? "neu.jpg", "localDateTime": d.zeit! + ".000Z", "width": d.breite!, "height": d.hoehe!, "exifInfo": ["fileSizeInByte": datei(i)!.count]]
            }
            switch (a.methode, p) {
            case ("GET", "/albums"): return .json(a.abfrage.isEmpty ? [["id": "alb-1", "albumName": "Test", "assetCount": drin.count]] : [])
            case ("GET", "/albums/alb-1"): return .json(["id": "alb-1", "assetCount": drin.count, "assets": drin.sorted().map(foto)])
            case ("DELETE", "/albums/alb-1/assets"), ("PUT", "/albums/alb-1/assets"):
                let ids = a.json["ids"] as! [String]; if a.methode == "PUT" { drin.formUnion(ids) } else { drin.subtract(ids) }
                return .json(ids.map { ["id": $0, "success": true] })
            case ("POST", "/assets"):
                if lage.ohneRecht { return .json(["message": "Missing required permission: asset.upload"], 403) }
                let grenze = a.kopf["content-type"]!.components(separatedBy: "boundary=")[1], kopf = Data("\r\n\r\n".utf8)
                let i = a.daten.range(of: Data("name=\"assetData\"".utf8))!, k = a.daten.range(of: kopf, in: i.upperBound..<a.daten.endIndex)!, e = a.daten.range(of: Data("\r\n--\(grenze)--".utf8))!
                let vorn = String(decoding: a.daten[..<i.lowerBound], as: UTF8.self)
                if vorn.contains("deviceId") == lage.neueVersion { lage.abgelehnt += 1; return .json(["message": "deviceId"], 400) }
                lage.felder = ["fileCreatedAt", "fileModifiedAt"].filter(vorn.contains)
                lage.dazu["neu-1"] = Data(a.daten[k.upperBound..<e.lowerBound]); return .json(["id": "neu-1", "status": "created"], 201)
            default:
                guard t.count > 1, t[0] == "assets", let d = datei(t[1]) else { return .json(["message": "?"], 404) }
                if t.last == "original" { return Testserver.Antwort(typ: "application/octet-stream", daten: d) }
                return t.last == "thumbnail" ? Testserver.Antwort(typ: "image/jpeg", daten: d) : .json(foto(t[1]))
            }
        }
    }
    @Test(arguments: [false, true]) func augenInImmich(neueVersion: Bool) async throws {
        let o = try gesichter("immich"), lage = Lage(); lage.neueVersion = neueVersion
        let m = modell(), s = try immich(o, lage), vorher = try inhalt(o)
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(m.alben[.immich]![0]); try await warte("öffnen") { m.job == nil }
        // Fehlt dem Schlüssel das Recht, sagt PhotoSort welches, und nichts ist halb fertig
        lage.ohneRecht = true
        m.augenPruefen(m.serie!.fotos[0]); var a = try #require(m.augen); try await warte("prüfen") { !a.rechnet }
        m.augenSichern(a); try await warte("ohne Recht") { m.arbeitet == nil }
        #expect(m.frage?.text.contains("asset.upload") == true && m.bilder.count == 3); m.frage = nil
        lage.ohneRecht = false
        m.augenPruefen(m.serie!.fotos[0]); a = try #require(m.augen); try await warte("prüfen") { !a.rechnet }
        m.augenSichern(a); try await warte("sichern") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.count == 4 && m.serie?.fotos.contains { $0.id == "neu-1" } == true, "\(m.frage?.text ?? "")")
        #expect(lage.felder.count == 2 && lage.abgelehnt == (neueVersion ? 1 : 0))
        #expect(try inhalt(o) == vorher)
        #expect(!s.anfragen.contains { $0.methode == "DELETE" })
    }

    /// Sicherungen von früher kennen nur Kennungen. Immich hat die Fotos noch, also kommen sie zurück in ihre Serie.
    @Test func alteSicherungInImmich() async throws {
        let o = ort.appendingPathComponent("alt"), lage = Lage(); try Testbilder.ordner(o, serien: [3], einzelne: 0)
        let m = modell(), s = try immich(o, lage)
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(m.alben[.immich]![0]); try await warte("öffnen") { m.job == nil }
        let r = m.serie!; m.nurDieses(r, r.fotos[0]); m.fertigWeiter(); m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        // So sah es vor dieser Fassung aus: keine Angaben, und die Vorschaubilder fehlen
        let b = m.bereich!, u = b.offeneSicherungen()[0]; var alt = try #require(try JSONDatei.lies(Sicherung.self, u))
        #expect(alt.fotos?.count == 2); alt.fotos = nil; alt.entfernt.append("gibt-es-nicht"); try JSONDatei.schreibe(alt, u)
        for i in alt.entfernt { if let v = b.bild(i) { try FileManager.default.removeItem(at: v) } }
        m.neuLaden(); try await warte("neu laden") { m.job == nil }
        #expect(m.bilder.count == 1 && m.alleBilder.filter(\.entfernt).count == 2 && m.serie?.fotos.count == 3)
        #expect(try JSONDatei.lies(Sicherung.self, u)?.fotos?.count == 2)
        m.umschalten(m.serie!.fotos[1]); m.hinzufuegen(); try await warte("zurück") { m.arbeitet == nil }
        #expect(m.frage == nil && m.bilder.count == 2 && m.alleBilder.count == 3)
    }

    /// So liegen die meisten Alben von früher da: nur Entscheidungen und Sicherungen, keine Fotoliste, keine Analyse, keine Bilder.
    @Test func fruehereEntscheidungenKommenZurueck() async throws {
        let o = ort.appendingPathComponent("frueher"), lage = Lage(); try Testbilder.ordner(o, serien: [3, 2], einzelne: 1)
        let m = modell(), s = try immich(o, lage)
        try await m.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { m.alben[.immich]?.isEmpty == false }
        m.oeffnen(m.alben[.immich]![0]); try await warte("öffnen") { m.job == nil }
        for r in m.serien { m.nurDieses(r, r.fotos[0]) ; m.fertigWeiter() }
        let bleibt = Set(m.serien.map { $0.fotos[0].id }); #expect(bleibt.count == 2)
        m.anwenden(); try await warte("anwenden") { m.arbeitet == nil }
        let b = m.bereich!, u = b.offeneSicherungen()[0]; var alt = try #require(try JSONDatei.lies(Sicherung.self, u))
        #expect(alt.entfernt.count == 3); alt.fotos = nil; alt.quelle = nil; try JSONDatei.schreibe(alt, u)
        for n in try FileManager.default.contentsOfDirectory(atPath: b.ordner.path) where !["entscheidungen.json", "sicherungen"].contains(n) { try FileManager.default.removeItem(at: b.ordner.appendingPathComponent(n)) }
        let entschieden = try b.entscheidungen()

        let n = modell(); try await n.verbinden(.immich, Zugang(url: s.adresse, schluessel: "test")); try await warte("Alben") { n.alben[.immich]?.isEmpty == false }
        n.oeffnen(n.alben[.immich]![0]); try await warte("wieder öffnen") { n.job == nil && n.album != nil }
        #expect(n.serien.map(\.fotos.count).sorted() == [2, 3] && n.alleBilder.filter(\.entfernt).count == 3)
        #expect(n.serien.allSatisfy { n.istFertig($0) && n.istFrueher($0) })                         // lila, nicht grün
        #expect(Set(n.serien.flatMap(\.da).map(\.id)) == bleibt && n.serien.flatMap(\.da).allSatisfy(n.behalten))
        #expect(n.raus.isEmpty && n.zurueck.isEmpty && n.ent == entschieden)
    }
} }
