import Foundation
import Testing
@testable import PhotoSort

/// Spielt PhotoPrism nach, so wie es internal/api und internal/entity/search beschreiben
private final class FalschesPhotoPrism: @unchecked Sendable {
    static let passwort = "abc123-def456-ghi789-jkl012", album = "atestalbum000001"
    let ordner: URL
    var server: Testserver!
    var oeffentlich = false, marke = "vorschau1", seite = 5
    var drin: [String: Bool] = [:]                  // Foto -> hidden wie in photos_albums
    var fotos: [String: [String: Any]] = [:]
    var archiv: Set<String> = [], darfArchiv = true
    var stur: Set<String> = [], antwortVerloren = false, kaputtAb = Int.max, aenderungen = 0, darfDrehen = true

    init(_ o: URL) throws {
        ordner = o
        try Testbilder.ordner(o, serien: [3, 3])
        for (i, n) in try FileManager.default.contentsOfDirectory(atPath: o.path).sorted().enumerated() {
            let d = Bilddatei.lies(o.appendingPathComponent(n))
            anlegen("ps\(i)", "image", [datei("fs\(i)", "2025/\(n)", hash: "\(i)", b: d.breite!, h: d.hoehe!)], zeit: d.zeit!)
        }
        // RAW mit erzeugtem JPEG, Live Photo mit Film, Video und ein kaputtes Foto
        anlegen("pt1", "raw", [datei("ft1", "2025/IMG_9001.CR2.jpg", hash: "0", root: "sidecar", b: 900, h: 1350), datei("ft1r", "2025/IMG_9001.CR2", hash: "f1", primary: false, typ: "raw", art: "raw", bytes: 25_000_000)], zeit: "2025-08-01T10:00:00")
        anlegen("pt2", "live", [datei("ft2", "2025/IMG_9002.jpg", hash: "1"), datei("ft2v", "2025/IMG_9002.mov", hash: "f2", primary: false, typ: "mov", art: "video")], zeit: "2025-08-02T10:00:00")
        anlegen("pt3", "video", [datei("ft3", "2025/IMG_9003.mp4.jpg", hash: "2", root: "sidecar"), datei("ft3v", "2025/IMG_9003.mp4", hash: "f3", primary: false, typ: "mp4", art: "video")], zeit: "2025-08-03T10:00:00")
        anlegen("pt4", "image", [datei("ft4", "2025/IMG_9004.jpg", hash: "3")], zeit: "2025-08-04T10:00:00"); fotos["pt4"]!["Quality"] = -1
        server = try Testserver { [weak self] in self?.antwort($0) ?? .text("weg", "text/plain", 500) }
    }
    func anlegen(_ id: String, _ typ: String, _ dateien: [[String: Any]], zeit: String) {
        let h = dateien[0]
        fotos[id] = ["UID": id, "Type": typ, "TakenAt": "2025-01-01T00:00:00Z", "TakenAtLocal": zeit + "Z", "TimeZone": "Europe/Berlin", "Quality": 3, "FileUID": h["UID"]!, "FileRoot": h["Root"]!, "FileName": h["Name"]!,
                     "OriginalName": "", "Hash": h["Hash"]!, "Width": h["Width"]!, "Height": h["Height"]!, "Files": dateien]
        drin[id] = false
    }
    func datei(_ uid: String, _ name: String, hash: String, root: String = "/", primary: Bool = true, typ: String = "jpg", art: String = "image", b: Int = 1350, h: Int = 900, bytes: Int = 1000) -> [String: Any] {
        ["UID": uid, "Name": name, "OriginalName": "", "Root": root, "Hash": hash, "Size": bytes, "FileType": typ, "MediaType": art, "Primary": primary, "Sidecar": false, "Video": art == "video", "Width": b, "Height": h, "Orientation": 1]
    }
    var imAlbum: Set<String> { Set(drin.filter { !$0.value }.keys) }

    private func antwort(_ a: Testserver.Anfrage) -> Testserver.Antwort {
        guard a.pfad.hasPrefix("/api/v1/") else { return .text("<html>", "text/html", 404) }
        let t = a.pfad.dropFirst(8).split(separator: "/").map(String.init)
        // Vorschaubilder prüfen nur das Token in der Adresse
        if let i = t.firstIndex(of: "t") {
            let marke = i == 0 ? t[2] : t[3], hash = i == 0 ? t[1] : "0", namen = try! FileManager.default.contentsOfDirectory(atPath: ordner.path).sorted()
            if !oeffentlich, marke != self.marke { return .text("<svg/>", "image/svg+xml", 403) }
            guard let n = Int(hash), n < namen.count else { return .text("<svg/>", "image/svg+xml") }
            return .bild(ordner.appendingPathComponent(namen[n]))
        }
        if !oeffentlich, a.kopf["x-auth-token"] != Self.passwort { return .json(["code": 401, "error": "Please log in and try again"], 401) }
        func liste(_ l: [[String: Any]], _ n: Int, _ grenze: Int) -> Testserver.Antwort {
            var r = Testserver.Antwort.json(l); r.kopf = ["X-Count": "\(n)", "X-Limit": "\(grenze)", "X-Offset": a.abfrage["offset"] ?? "0"]
            if !oeffentlich { r.kopf["X-Preview-Token"] = marke }
            return r
        }
        let grenze = min(seite, Int(a.abfrage["count"] ?? "") ?? 0), ab = Int(a.abfrage["offset"] ?? "") ?? 0
        switch (a.methode, t[0], t.count) {
        case ("GET", "albums", 1):
            if grenze == 0 { return .json(["error": "Unable to do that"], 400) }
            var alle: [[String: Any]] = [["UID": Self.album, "Type": "album", "Title": "Sommer", "PhotoCount": imAlbum.count, "Thumb": "", "Filter": "", "LinkCount": 0, "UpdatedAt": "2025-08-01T00:00:00Z"],
                                         ["UID": "asmart", "Type": "album", "Title": "Suche", "PhotoCount": 0, "Thumb": "3", "Filter": "label:cat", "LinkCount": 1]]
            alle += (0..<9).map { ["UID": "aleer\($0)", "Type": "album", "Title": "Leer \($0)", "PhotoCount": 0, "Thumb": "", "Filter": ""] }
            if a.abfrage["type"] != "album" { alle.append(["UID": "amonat", "Type": "month", "Title": "Juli 2025"]) }
            let l = Array(alle.dropFirst(ab).prefix(grenze)); return liste(l, l.count, grenze)
        case ("GET", "photos", 1):
            guard a.abfrage["s"] == Self.album, a.abfrage["merged"] == "true", grenze > 0 else { return .json(["error": "Invalid scope"], 400) }
            // Eine Zeile je Datei, danach werden aufeinanderfolgende desselben Fotos zusammengefasst
            let zeilen = imAlbum.sorted().flatMap { id in (fotos[id]!["Files"] as! [[String: Any]]).map { (id, $0) } }.dropFirst(ab).prefix(grenze)
            var r: [[String: Any]] = []
            for (id, d) in zeilen {
                if r.last?["UID"] as? String == id { r[r.count - 1]["Files"] = r[r.count - 1]["Files"] as! [[String: Any]] + [d]; continue }
                var p = fotos[id]!; p["Files"] = [d]; for k in ["Hash", "Width", "Height"] { p[k] = d[k] }; p["FileName"] = d["Name"]; r.append(p)
            }
            return liste(r, zeilen.count, grenze)
        case ("GET", "photos", 2): return fotos[t[1]].map { .json($0) } ?? .json(["error": "Not found"], 404)
        case ("DELETE", "albums", 3), ("POST", "albums", 3):
            aenderungen += 1
            if aenderungen >= kaputtAb { return .json(["error": "Something went wrong"], 500) }
            guard t[1] == Self.album, let ids = a.json["photos"] as? [String], !ids.isEmpty, ids.count <= 999 else { return .json(["error": "Bad"], 400) }
            let ok = ids.filter { fotos[$0] != nil && !stur.contains($0) }, weg = a.methode == "DELETE"
            for i in ok { drin[i] = weg }
            if antwortVerloren { return .text("", "text/plain", 502) }
            return .json(["code": 200, "message": "Changes successfully saved", "photos": ids, weg ? "removed" : "added": ok.map { ["PhotoUID": $0, "AlbumUID": t[1], "Hidden": weg] }])
        case ("POST", "batch", 3):
            // Archivieren blendet das Foto in allen Alben aus, Wiederherstellen macht das nicht rückgängig
            if !darfArchiv { return .json(["code": 403, "error": "Feature disabled"], 403) }
            guard t[1] == "photos", let ids = a.json["photos"] as? [String], !ids.isEmpty else { return .json(["error": "Bad"], 400) }
            for i in ids where !stur.contains(i) { if t[2] == "archive" { archiv.insert(i); drin[i] = true } else { archiv.remove(i) } }
            return .json(["code": 200, "message": "ok"])
        case ("PUT", "photos", 5):
            if !darfDrehen { return .json(["code": 403, "error": "Feature disabled"], 403) }
            var d = fotos[t[1]]!["Files"] as! [[String: Any]]; let i = d.firstIndex { $0["UID"] as? String == t[3] }!
            let alt = d[i]["Orientation"] as! Int, neu = a.json["Orientation"] as! Int
            if (alt > 4) != (neu > 4) { (d[i]["Width"], d[i]["Height"]) = (d[i]["Height"], d[i]["Width"]) }
            d[i]["Orientation"] = neu; fotos[t[1]]!["Files"] = d; return .json(fotos[t[1]]!)
        default: return .json(["error": "Not found"], 404)
        }
    }
}

extension Alle { @Suite final class PhotoPrismTests {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func aufbau() throws -> (FalschesPhotoPrism, PhotoPrism, AlbumInfo) {
        let f = try FalschesPhotoPrism(ort.appendingPathComponent("bilder"))
        let q = PhotoPrism(Zugang(url: f.server.adresse, schluessel: FalschesPhotoPrism.passwort), gemerkt: { _ in })
        return (f, q, try #require(try q.alben().first { $0.name == "Sommer" }))
    }
    private func anmelden(_ url: String, _ schluessel: String) throws -> Zugang { try PhotoPrism.anmelden(Zugang(url: url, schluessel: schluessel), zeige: { _, _ in }, weiter: { true }) }
    private func text(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return meldung(error) } }

    @Test func anmeldung() throws {
        let (f, _, _) = try aufbau()
        #expect(try anmelden(f.server.adresse, FalschesPhotoPrism.passwort).url == f.server.adresse)
        #expect(try anmelden(f.server.adresse + "/library/login", FalschesPhotoPrism.passwort).url == f.server.adresse)
        let falsch = text { _ = try self.anmelden(f.server.adresse, "geheimes-passwort") }
        #expect(falsch.contains("App-Passwort") && !falsch.contains("geheimes"))
        #expect(text { _ = try self.anmelden(f.server.adresse + "/galerie", FalschesPhotoPrism.passwort) }.contains("kein PhotoPrism"))
        // Ohne Anmeldung: Jedes Wort geht, und Vorschaubilder brauchen kein Token
        f.oeffentlich = true
        let q = PhotoPrism(try anmelden(f.server.adresse, "offen"), gemerkt: { _ in }), a = try #require(try q.alben().first { $0.name == "Sommer" })
        #expect(try q.vorschau(try #require(try q.fotos(a, alt: [:]) { _, _, _ in }.first), a.id).endung == "jpg")
    }

    @Test func albenMitSeiten() throws {
        let (f, q, a) = try aufbau(), alle = try q.alben()
        #expect(alle.count == 11 && alle.allSatisfy { Kennung.gueltig($0.id) })
        #expect(a.id == Kennung.album(.photoprism, f.server.adresse, FalschesPhotoPrism.album) && a.aenderbar && !a.geteilt)
        let s = try #require(alle.first { $0.name == "Suche" }); #expect(!s.aenderbar && s.geteilt)
        #expect(try q.titelbild(a).width > 0 && q.titelbild(s).width > 0)
        #expect(f.server.anfragen.contains { $0.pfad.hasSuffix("/t/3/vorschau1/tile_500") })
    }

    @Test func fotosMitSeiten() throws {
        let (f, q, a) = try aufbau()
        for seite in 1...7 {                        // auch wenn eine Seite mitten in einem Foto endet
            f.seite = seite
            let fotos = try q.fotos(a, alt: [:]) { _, _, _ in }
            #expect(fotos.count == 10 && Set(fotos.map(\.id)).count == 10 && !fotos.contains { ["pt3", "pt4"].contains($0.id) })
            let erstes = try #require(fotos.first { $0.id == "ps0" })
            #expect(erstes.name == "IMG_0001.jpg" && erstes.zeit == "2025-07-10T09:12:00" && erstes.breite == 1350 && erstes.hoehe == 900 && erstes.pfad == "0")
            #expect(Zeit.lies(erstes.zeit) == Calendar(identifier: .gregorian).date(from: DateComponents(year: 2025, month: 7, day: 10, hour: 9, minute: 12)))
            let live = try #require(fotos.first { $0.id == "pt2" }); #expect(live.name == "IMG_9002.jpg" && live.pfad == "1")
        }
        let raw = try #require(try q.fotos(a, alt: [:]) { _, _, _ in }.first { $0.id == "pt1" })
        #expect(raw.name == "IMG_9001.CR2" && raw.bytes == 25_000_000 && raw.breite == 900 && raw.hoehe == 1350 && raw.pfad == "0")
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { _, _, _ in throw Abgebrochen() } }
    }

    @Test func vorschaubilder() throws {
        let (f, q, a) = try aufbau()
        var foto = try #require(try q.fotos(a, alt: [:]) { _, _, _ in }.first)
        let (d, e) = try q.vorschau(foto, a.id); #expect(e == "jpg" && d.count > 1000)
        f.marke = "vorschau2"                       // das Token gilt nicht mehr
        #expect(try q.vorschau(foto, a.id).0 == d)
        foto.pfad = "ffff"                          // PhotoPrism schickt ein Symbol mit Status 200
        #expect(text { _ = try q.vorschau(foto, a.id) }.contains("kein Vorschaubild"))
    }

    @Test func entfernenMitTeilfehler() throws {
        let (f, q, a) = try aufbau(), fotos = try q.fotos(a, alt: [:]) { _, _, _ in }, drei = Array(fotos.prefix(3))
        f.stur = [drei[1].id]
        let r = try q.entfernen(a.id, drei)
        #expect(r.map(\.id) == drei.map(\.id) && r.map { $0.fehler == nil } == [true, false, true])
        #expect(f.imAlbum.contains(drei[1].id) && !f.imAlbum.contains(drei[0].id) && f.fotos.count == 12)
        #expect(!f.server.anfragen.contains { $0.pfad.contains("archive") || $0.pfad.contains("batch") })
        // Nur die Antwort ging verloren: Entscheidend ist, was im Album liegt
        f.antwortVerloren = true
        #expect(try q.entfernen(a.id, [fotos[4]]).allSatisfy { $0.fehler == nil } && !f.imAlbum.contains(fotos[4].id))
        f.antwortVerloren = false
        // Zurückholen, auch zweimal
        let s = Sicherung(album_id: a.id, album: a.name, quelle: .photoprism, entfernt: [drei[0].id, drei[2].id, fotos[4].id])
        #expect(try q.zurueckholen(s) == 3 && q.zurueckholen(s) == 3 && f.imAlbum.count == 12)
        // Ein Foto gibt es nicht mehr
        #expect(throws: (any Error).self) { try q.zurueckholen(Sicherung(album_id: a.id, album: a.name, quelle: .photoprism, entfernt: ["pweg"])) }
    }

    @Test func vieleFotosUndAbbruchMittendrin() throws {
        let (f, q, a) = try aufbau()
        for i in 0..<250 { f.anlegen(String(format: "pv%03d", i), "image", [f.datei("fv\(i)", "2025/V\(i).jpg", hash: "0")], zeit: "2025-09-01T10:00:00") }
        f.seite = 1000; f.kaputtAb = 3
        let viele = try q.fotos(a, alt: [:]) { _, _, _ in }.filter { $0.id.hasPrefix("pv") }, r = try q.entfernen(a.id, viele)
        #expect(r.count == 250 && r.filter { $0.fehler == nil }.count == 200)
        #expect(Set(r.filter { $0.fehler != nil }.map(\.id)) == Set(f.imAlbum.filter { $0.hasPrefix("pv") }))
    }

    @Test func serverWeg() throws {
        let (f, q, a) = try aufbau(), fotos = try q.fotos(a, alt: [:]) { _, _, _ in }
        let tot = PhotoPrism(Zugang(url: "http://127.0.0.1:9", schluessel: "x"), gemerkt: { _ in })
        #expect(text { _ = try tot.alben() }.contains("nicht erreichbar"))
        #expect(throws: (any Error).self) { try tot.entfernen(a.id, [fotos[0]]) }
        #expect(throws: (any Error).self) { try tot.zurueckholen(Sicherung(album_id: a.id, album: "", quelle: .photoprism, entfernt: [fotos[0].id])) }
        #expect(f.imAlbum.count == 12)
    }

    @Test func drehen() throws {
        let (f, q, a) = try aufbau(), fotos = try q.fotos(a, alt: [:]) { _, _, _ in }
        func foto(_ i: String) -> Foto { fotos.first { $0.id == i }! }
        func lage(_ i: String) -> Int { (f.fotos[i]!["Files"] as! [[String: Any]])[0]["Orientation"] as! Int }
        let r = try q.drehen(a.id, [(foto("ps0"), grad: 90), (foto("pt1"), grad: 90), (foto("pt2"), grad: 90), (foto("ps1"), grad: 270)]) { _, _, _ in }
        #expect(r.map { $0.fehler == nil } == [true, false, false, true] && r.allSatisfy { $0.neu == nil })
        #expect(lage("ps0") == 6 && lage("ps1") == 8 && lage("pt1") == 1 && lage("pt2") == 1)
        #expect(try q.fotos(a, alt: [:]) { _, _, _ in }.first { $0.id == "ps0" }?.breite == 900)
        _ = try q.drehen(a.id, [(foto("ps0"), grad: 270)]) { _, _, _ in }; #expect(lage("ps0") == 1)
        // Abbrechen: Was schon gedreht ist, wird gemeldet
        let h = try q.drehen(a.id, [(foto("ps0"), grad: 180), (foto("ps1"), grad: 90)]) { _, _, _ in throw Abgebrochen() }
        #expect(h.map { $0.fehler == nil } == [true, false] && lage("ps0") == 3 && lage("ps1") == 8)
        f.darfDrehen = false
        #expect(text { _ = try q.drehen(a.id, [(foto("ps0"), grad: 90)]) { _, _, _ in } }.contains("Voller Zugriff"))
    }

    @Test func archivieren() throws {
        let (f, q, a) = try aufbau(), b = try Ablauf.abgleichen(q, a) { _, _, _ in }
        f.darfArchiv = false
        #expect(throws: (any Error).self) { try Ablauf.anwenden(q, b, ["ps1", "ps2"], schutz: [], art: .archiv) }
        #expect(f.archiv.isEmpty && f.imAlbum.count == 12)
        for u in b.offeneSicherungen() { try FileManager.default.removeItem(at: u) }
        f.darfArchiv = true; f.stur = ["ps3"]
        let r = try Ablauf.anwenden(q, b, ["ps1", "ps2", "ps3"], schutz: [], art: .archiv)
        #expect(r.entfernt == 2 && r.fehler.count == 1 && f.archiv == ["ps1", "ps2"] && f.imAlbum.count == 10)
        #expect(try Ablauf.zurueckholen(q, b, b.offeneSicherungen()[0]) == 2)
        #expect(f.archiv.isEmpty && f.imAlbum.count == 12)
        #expect(throws: (any Error).self) { try Ablauf.anwenden(q, b, ["ps1"], schutz: [], art: .loeschen) }     // gibt es hier nicht
    }

    @Test func ganzerAblauf() throws {
        let (f, q, a) = try aufbau(), melde: Melde = { _, _, _ in }
        #expect(throws: Abgebrochen.self) { try Ablauf.abgleichen(q, a) { s, n, _ in if s.hasPrefix("Vorschau"), n > 1 { throw Abgebrochen() } } }
        let b = try Ablauf.abgleichen(q, a, melde), fotos = try #require(try b.album()).fotos
        #expect(fotos.count == 10 && b.hinweis == nil && fotos.allSatisfy { b.bild($0.id) != nil })
        let weg: Set<String> = ["ps1", "ps2", "pt1"]
        let r = try Ablauf.anwenden(q, b, weg, schutz: ["img_0002"])
        #expect(r.entfernt == 2 && r.fehler.isEmpty && f.imAlbum.count == 10 && f.imAlbum.contains("ps1"))
        #expect(try b.album()?.fotos.count == 8 && b.offeneSicherungen().count == 1)
        #expect(try Ablauf.zurueckholen(q, b, b.offeneSicherungen()[0]) == 2)
        #expect(try f.imAlbum.count == 12 && b.album()?.fotos.count == 10 && b.offeneSicherungen().isEmpty)
        // Gedreht: Kennung bleibt, Vorschaubild und Größe passen
        try b.drehe(["ps0": 90])
        #expect(try Ablauf.originaleDrehen(q, b, melde).gedreht == 1)
        let g = try #require(try b.album()?.fotos.first { $0.id == "ps0" }), neu = try #require(try q.fotos(a, alt: [:], melde: melde).first { $0.id == "ps0" })
        #expect(b.drehung.isEmpty && g.breite == 900 && neu.breite == 900 && neu.hoehe == 1350)
    }
} }
