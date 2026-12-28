import Foundation
import Testing
@testable import PhotoSort

/// Spielt LibrePhotos 1.9 nach, auf Wunsch auch 1.0. Antworten nach api/serializers/album_user.py, photos.py und api/accounts/renewal.py.
private final class LibreServer: @unchecked Sendable {
    struct Bild { var id: String, hash: String, datei: String, video = false, papierkorb = false, besitzer = 1, hoch = false }
    let ordner: URL
    private(set) var server: Testserver!
    var bilder: [Bild] = [], drin: [String] = []            // Kennungen
    var alt = false                                         // Version 1.0: keine Verlängerung, Bilder nur mit Cookie
    var titel = "Sommer & Meer", gesperrt = false, haengen: Set<String> = [], patchFehler: Int?, weg = false, detailFehler: Set<String> = []
    var zugriff = Set<String>(), refresh = "", nr = 0, seiten = 1, kaputteBilder: Set<String> = []
    let unterpfad: String

    static func jwt(_ o: [String: Any]) -> String {
        func b(_ o: [String: Any]) -> String { try! JSONSerialization.data(withJSONObject: o).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        return b(["alg": "HS256"]) + "." + b(o) + ".x"
    }
    func neuesRefresh(alter: Double = 0) -> String { nr += 1; refresh = Self.jwt(["token_type": "refresh", "jti": "\(nr)", "iat": Date.now.timeIntervalSince1970 - alter, "renewable": !alt]); return refresh }
    private func neuerZugriff() -> String { nr += 1; let t = Date.now.timeIntervalSince1970, a = Self.jwt(["token_type": "access", "jti": "\(nr)", "iat": t, "exp": t + 300]); zugriff = [a]; return a }

    init(_ ordner: URL, unterpfad: String = "") throws {
        self.ordner = ordner; self.unterpfad = unterpfad
        try Testbilder.ordner(ordner, serien: [3, 3], einzelne: 1, hoch: [1])
        for (i, n) in try FileManager.default.contentsOfDirectory(atPath: ordner.path).sorted().enumerated() { bilder.append(Bild(id: "0000000\(i)-1111-4222-8333-444444444444", hash: "abcdef\(i)1", datei: n, hoch: (3..<6).contains(i))) }
        bilder.append(Bild(id: "0000000v-1111-4222-8333-444444444444", hash: "abcdefv1", datei: "film.mp4", video: true))
        bilder.append(Bild(id: "0000000p-1111-4222-8333-444444444444", hash: "abcdefp1", datei: "weg.jpg", papierkorb: true))
        bilder.append(Bild(id: "0000000f-1111-4222-8333-444444444444", hash: "abcdeff2", datei: "fremd.jpg", besitzer: 2))
        drin = bilder.map(\.id)
        server = try Testserver { [unowned self] a in self.antworte(a) }
    }
    var adresse: String { server.adresse + unterpfad }

    private func antworte(_ a: Testserver.Anfrage) -> Testserver.Antwort {
        guard a.pfad.hasPrefix(unterpfad) else { return .text("<html>", "text/html", 404) }
        if weg { return .text("", "text/plain", 502) }
        let p = String(a.pfad.dropFirst(unterpfad.count)), t = p.split(separator: "/").map(String.init)
        func fehler(_ feld: String, _ code: String, _ c: Int) -> Testserver.Antwort { .json(["errors": [["field": feld, "message": code, "code": code]]], c) }
        if p == "/api/auth/token/obtain/" {
            guard a.json["username"] as? String == "anna", a.json["password"] as? String == "geheim" else { return fehler("detail", "no_active_account", 401) }
            return .json(["refresh": neuesRefresh(), "access": neuerZugriff()])
        }
        if p == "/api/auth/token/refresh/" {
            guard a.json["refresh"] as? String == refresh else { return fehler("detail", "token_not_valid", 401) }
            return .json(!alt && a.json["rotate"] as? Bool == true ? ["access": neuerZugriff(), "refresh": neuesRefresh()] : ["access": neuerZugriff()])
        }
        let cookie = (a.kopf["cookie"] ?? "").replacingOccurrences(of: "jwt=", with: ""), traeger = String((a.kopf["authorization"] ?? "").dropFirst(7))
        if t.first == "media" {
            guard zugriff.contains(alt ? cookie : traeger) else { return .text("", "text/plain", 403) }
            guard let b = bilder.first(where: { $0.hash == t[2] }), !(t[1] == "thumbnails_big" && kaputteBilder.contains(b.id)) else { return .text("", "text/plain", 404) }
            return .bild(ordner.appendingPathComponent(b.datei))
        }
        guard zugriff.contains(traeger) else { return fehler("detail", "token_not_valid", 401) }
        switch (a.methode, t.count) {
        case ("GET", 4) where p == "/api/albums/user/list/":
            let s = Int(a.abfrage["page"]!)!
            var r: [[String: Any]] = [["id": 6 + s, "title": s == 1 ? titel : "Seite \(s)", "photo_count": drin.count, "locked": gesperrt, "shared_to": [], "public": false, "created_on": "2026-01-01T00:00:00Z", "cover_photo": ["image_hash": bilder[0].hash]]]
            if s == 1 { r.append(["id": 99, "title": "Gesperrt", "photo_count": 0, "locked": true, "shared_to": [["id": 2]], "cover_photo": NSNull()]) }
            return .json(["count": seiten + 1, "next": s < seiten ? "http://backend:8001/api/albums/user/list/?page=\(s + 1)" : NSNull(), "previous": NSNull(), "results": r])
        case ("GET", 4) where p == "/api/albums/user/7/":
            let items: [[String: Any]] = drin.compactMap { i in bilder.first { $0.id == i } }.map { b in
                let z = Bilddatei.lies(ordner.appendingPathComponent(b.datei)).zeit
                return ["id": b.id, "image_hash": b.hash, "url": b.hash, "date": z.map { $0 + "+00:00" } ?? "", "aspectRatio": b.hoch ? 0.75 : 1.5, "type": b.video ? "video" : "image", "owner": ["id": b.besitzer], "in_trashcan": b.papierkorb, "removed": false, "size": 1000]
            }
            return .json(["id": alt ? "7" : 7, "title": titel, "owner": ["id": 1], "grouped_photos": [["date": "2025-07-10T00:00:00Z", "location": "", "items": Array(items.prefix(4))], ["date": "No timestamp", "location": "", "items": Array(items.dropFirst(4))]]] as [String: Any])
        case ("GET", 3) where t[1] == "photos":
            guard let b = bilder.first(where: { $0.id == t[2] }) else { return fehler("detail", "not_found", 404) }
            if detailFehler.contains(b.id) { return .text("", "text/plain", 500) }
            // Hochformat meldet der Server hier quer, wie bei Fotos mit EXIF-Drehung in älteren Versionen
            return .json(["id": b.id, "image_path": ["/data/2025/\(b.datei).xmp", "/data/2025/\(b.datei)"], "width": b.hoch ? 1200 : 1350, "height": 900, "size": 1000, "hidden": false, "in_trashcan": false])
        case ("PATCH", 5) where p == "/api/albums/user/edit/7/":
            if let c = patchFehler { return .text("", "text/plain", c) }
            if gesperrt { return fehler("locked", "invalid", 400) }
            if let n = a.json["title"] as? String { titel = n }
            if let r = a.json["removedPhotos"] as? [String] { drin.removeAll { i in !haengen.contains(i) && r.contains(bilder.first { $0.id == i }!.hash) } }
            if let n = a.json["photos"] as? [String] {
                guard n.allSatisfy({ i in bilder.contains { $0.id == i && $0.besitzer == 1 } }) else { return fehler("photos", "does_not_exist", 400) }
                drin += n.filter { !drin.contains($0) }
            }
            return .json(["id": 7, "title": titel, "photos": drin])
        default: return fehler("detail", "not_found", 404)
        }
    }
}

extension Alle { @Suite final class LibrePhotosTests {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func server(_ unterpfad: String = "") throws -> LibreServer { try LibreServer(ort.appendingPathComponent("bilder"), unterpfad: unterpfad) }
    private func anmelden(_ s: LibreServer, _ passwort: String = "geheim", _ nutzer: String = "anna") throws -> Zugang {
        try LibrePhotos.anmelden(Zugang(url: s.adresse, nutzer: nutzer, schluessel: passwort), zeige: { _, _ in }, weiter: { true })
    }
    private func text(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return meldung(error) } }
    private let still: Melde = { _, _, _ in }

    @Test func anmeldenRichtigUndFalsch() throws {
        let s = try server("/galerie"), z = try anmelden(s)
        #expect(z.schluessel == s.refresh && z.nutzer == "anna" && !z.schluessel.contains("geheim"))
        #expect(s.server.anfragen[0].json["remember_me"] as? Bool == true && s.server.anfragen[0].json["renewable"] as? Bool == true)
        // Passwortfeld leer gelassen: Das gespeicherte Token kommt zurück und bleibt gültig
        #expect(try anmelden(s, z.schluessel) == z)
        #expect(text { _ = try anmelden(s, "falsch") }.contains("Benutzername und Passwort"))
        #expect(!text { _ = try anmelden(s, "falsch") }.contains("falsch"))
        #expect(text { _ = try LibrePhotos.anmelden(Zugang(url: s.server.adresse, nutzer: "anna", schluessel: "geheim"), zeige: { _, _ in }, weiter: { true }) }.contains("kein LibrePhotos"))
    }

    @Test func tokenErneuern() throws {
        let s = try server(); let frisch = try anmelden(s), gemerkt = Kasten<[Zugang]>([])
        // Abgelehntes Zugangstoken: genau einmal erneuern, auch bei mehreren Fäden
        let q = LibrePhotos(frisch) { z in gemerkt.aendere { $0.append(z) } }; _ = try q.alben()
        s.zugriff = []; let vorher = s.server.anfragen.filter { $0.pfad.hasSuffix("/refresh/") }.count
        let fehler = Kasten(0)
        PhotoSort.parallel(Array(0..<8), 8) { _ in do { _ = try q.alben() } catch { fehler.aendere { $0 += 1 } } }
        #expect(fehler.wert == 0 && s.server.anfragen.filter { $0.pfad.hasSuffix("/refresh/") }.count == vorher + 1)
        #expect(gemerkt.wert.isEmpty)                                     // heute erst angemeldet, noch nicht verlängern
        // Nach mehr als einem Tag wird verlängert und sofort gemerkt
        let alt = Zugang(url: s.adresse, nutzer: "anna", schluessel: s.neuesRefresh(alter: 90000))
        _ = try LibrePhotos(alt) { z in gemerkt.aendere { $0.append(z) } }.alben()
        #expect(gemerkt.wert.count == 1 && gemerkt.wert[0].schluessel == s.refresh && gemerkt.wert[0].schluessel != alt.schluessel && gemerkt.wert[0].url == alt.url)
        // Das alte Token gilt jetzt nicht mehr
        #expect(text { _ = try LibrePhotos(alt) { _ in }.alben() }.contains("Melde dich neu an"))
    }

    @Test func albenMitSeiten() throws {
        let s = try server(); s.seiten = 3
        let q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()
        #expect(a.map(\.name) == ["Sommer & Meer", "Gesperrt", "Seite 2", "Seite 3"])
        #expect(a.allSatisfy { Kennung.gueltig($0.id) } && Kennung.imServer(a[0].id) == "7")
        #expect(a[0].aenderbar && !a[0].geteilt && !a[1].aenderbar && a[1].geteilt)
        #expect(try q.titelbild(a[0]).width == 1350)
    }

    @Test(arguments: [false, true]) func fotosUndVorschau(alt: Bool) throws {
        let s = try server(); s.alt = alt
        let q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()[0], f = try q.fotos(a, alt: [:], melde: still)
        #expect(f.count == 7)                                             // ohne Video, Papierkorb und fremdes Foto
        #expect(f[0].name == "IMG_0001.jpg" && f[0].zeit == "2025-07-10T09:12:00" && f[0].breite == 1350 && f[0].hoehe == 900 && f[0].pfad == s.bilder[0].hash)
        #expect(f[3].breite == 900 && f[3].hoehe == 1200)
        #expect(try q.vorschau(f[0], a.id).endung == "jpg")
        s.kaputteBilder = [f[1].id]
        #expect(try q.vorschau(f[1], a.id).0.count > 1000)                // aus dem Original
        // Bekannte Fotos werden nicht noch einmal einzeln abgefragt
        let n = s.server.anfragen.count
        #expect(try q.fotos(a, alt: Dictionary(uniqueKeysWithValues: f.map { ($0.id, $0) }), melde: still) == f)
        #expect(s.server.anfragen.count == n + 1)
        // Ein Foto ohne Angaben bleibt weg, statt ohne Namen aufzutauchen
        s.detailFehler = [f[2].id]
        #expect(try q.fotos(a, alt: [:], melde: still).map(\.id) == f.map(\.id).filter { $0 != f[2].id })
    }

    @Test func entfernenMitTeilfehlern() throws {
        let s = try server(), q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()[0], f = try q.fotos(a, alt: [:], melde: still)
        // Eines bleibt hängen, eines ist schon draußen, eines gehört jemand anderem
        s.haengen = [f[1].id]; s.drin.removeAll { $0 == f[2].id }
        let r = try q.entfernen(a.id, [f[0], f[1], f[2], Foto(id: s.bilder.last!.id, name: "fremd.jpg", zeit: "")])
        #expect(r.map { $0.fehler == nil } == [true, false, true, false])
        #expect(!s.drin.contains(f[0].id) && s.drin.contains(f[1].id) && s.drin.contains(s.bilder.last!.id))
        let p = s.server.anfragen.filter { $0.methode != "GET" && !$0.pfad.contains("token") }
        #expect(p.count == 1 && p[0].methode == "PATCH" && Array(p[0].json.keys) == ["removedPhotos"] && s.titel == "Sommer & Meer")
        // Gleicher Inhalt zweimal im Album: lieber keines als beide
        s.bilder[4].hash = s.bilder[3].hash
        #expect(try q.entfernen(a.id, [f[3]])[0].fehler != nil && s.drin.contains(f[3].id))
        s.gesperrt = true; #expect(text { _ = try q.entfernen(a.id, [f[5]]) }.contains("gesperrt")); s.gesperrt = false
        s.patchFehler = 500; #expect(throws: (any Error).self) { try q.entfernen(a.id, [f[5]]) }
        #expect(s.drin.contains(f[5].id))
    }

    @Test func zurueckholenAuchWennEinesFehlt() throws {
        let s = try server(), q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()[0], f = try q.fotos(a, alt: [:], melde: still)
        _ = try q.entfernen(a.id, [f[0], f[1]])
        let si = Sicherung(album_id: a.id, album: a.name, quelle: .librephotos, entfernt: [f[0].id, f[1].id])
        #expect(try q.zurueckholen(si) == 2 && q.zurueckholen(si) == 2)
        #expect(Set(s.drin).count == s.drin.count && s.drin.contains(f[0].id) && s.drin.contains(f[1].id))
        _ = try q.entfernen(a.id, [f[0], f[1]]); s.bilder.removeAll { $0.id == f[0].id }
        #expect(text { _ = try q.zurueckholen(si) }.contains("1 Foto gibt es"))
        #expect(s.drin.contains(f[1].id))
    }

    @Test func abbrechenUndServerWeg() throws {
        let s = try server(), q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()[0], f = try q.fotos(a, alt: [:], melde: still)
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { t, n, _ in if t.hasPrefix("Angaben"), n > 0 { throw Abgebrochen() } } }
        s.weg = true
        #expect(throws: (any Error).self) { try q.entfernen(a.id, [f[0]]) }
        let tot = LibrePhotos(Zugang(url: "http://127.0.0.1:1", nutzer: "anna", schluessel: s.refresh)) { _ in }
        #expect(text { _ = try tot.alben() }.contains("nicht erreichbar"))
    }

    @Test func ganzerAblauf() throws {
        let s = try server(), q = LibrePhotos(try anmelden(s)) { _ in }, a = try q.alben()[0]
        let b = try Ablauf.abgleichen(q, a, still), f = try b.album()!.fotos
        #expect(f.count == 7 && f.allSatisfy { b.bild($0.id) != nil } && b.hinweis == nil)
        let r = try Ablauf.anwenden(q, b, [f[0].id, f[4].id], schutz: ["img_0005"])
        #expect(r.entfernt == 1 && r.fehler.isEmpty && !s.drin.contains(f[0].id) && s.drin.contains(f[4].id))
        #expect(try Ablauf.zurueckholen(q, b, b.offeneSicherungen()[0]) == 1)
        #expect(try Set(b.album()!.fotos.map(\.id)) == Set(f.map(\.id)) && b.offeneSicherungen().isEmpty)
    }
} }
