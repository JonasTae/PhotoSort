import Foundation
import Testing
@testable import PhotoSort

/// Spielt ein Lychee nach. Aufbau der Antworten wie in app/Http/Resources von Version 8.
final class FalschesLychee: @unchecked Sendable {
    let ordner: URL, namen: [String]
    var server: Testserver!
    var alben: [String: Set<String>] = [:]          // Zuordnung wie in photo_album
    var sterne = Set<String>()                      // "Album/Foto", gilt wie ab 7.13 je Album
    var geloescht = Set<String>(), gesperrt = Set<String>()
    var version: Any = "8.0.0", besitzer = true, stumm = false, ausfallAb: Int?, wackelt = false, marke = 1
    var rufe = 0, listen = 0
    static let a = "AlbumItalienAAAAAAAAAAAA", b = "AlbumRomBBBBBBBBBBBBBBBB", film = "Film0000000000000000000A"
    static func nr(_ i: Int) -> String { String(format: "Foto%020d", i) }

    init(_ o: URL) throws {
        ordner = o; try Testbilder.ordner(o, serien: [3, 3])
        namen = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted()
        alben[Self.a] = Set((1...8).map(Self.nr) + [Self.film]); alben[Self.b] = [Self.nr(1)]
        server = try Testserver { [unowned self] a in self.antwort(a) }
    }
    var zugang: Zugang { Zugang(url: server.adresse, schluessel: "tok+/=") }
    var quelle: Lychee { Lychee(zugang) { _ in } }

    private func album(_ i: String, _ titel: String, unter: Bool = false, tag: Bool = false) -> [String: Any] {
        ["id": i, "title": titel, "thumb": ["id": Self.nr(1), "mime_type": "image/jpeg", "thumb": "/uploads/\(marke)/1.jpg", "thumb2x": NSNull(), "placeholder": NSNull()], "is_tag_album": tag, "is_person_album": false, "is_locked": false,
         "has_subalbum": unter, "num_photos": alben[i]?.count ?? 0, "owner": besitzer ? "Anna A." : "Bert", "rights": ["can_edit": true, "can_transfer": besitzer, "can_move_content": true]]
    }
    private func foto(_ i: String, _ album: String) -> [String: Any] {
        if i == Self.film { return ["id": i, "title": "film.mp4", "mime_type": "video/mp4", "taken_at": NSNull(), "size_variants": ["original": NSNull()]] }
        let n = Int(i.dropFirst(4))!, z = Bilddatei.lies(ordner.appendingPathComponent(namen[n - 1])).zeit!
        func v(_ b: Int, _ h: Int, _ u: Any) -> [String: Any] { ["type": 0, "width": b, "height": h, "filesize": "1.00 MB", "url": u] }
        return ["id": i, "title": namen[n - 1], "mime_type": "image/jpeg", "taken_at": z + "+02:00", "created_at": "2025-08-01T10:00:00+00:00", "is_highlighted": sterne.contains(album + "/" + i), "precomputed": ["is_video": false],
                "size_variants": ["original": v(4000, 6000, "\(server.adresse)/uploads/\(marke)/\(n).jpg"), "medium2x": v(1440, 2160, "/uploads/\(marke)/\(n).jpg?m2"), "medium": v(720, 1080, "/uploads/\(marke)/\(n).jpg?m1"), "small": NSNull(), "raw": NSNull()]]
    }
    private func fehler(_ code: Int, _ t: String) -> Testserver.Antwort { .json(["message": t, "exception": "X"], code) }
    private func seiten<T>(_ l: [T], _ a: Testserver.Anfrage, _ n: Int) -> (ArraySlice<T>, [String: Any]) {
        let s = Int(a.abfrage["page"] ?? "1")!
        return (l.dropFirst((s - 1) * n).prefix(n), ["current_page": s, "last_page": max(1, (l.count + n - 1) / n), "per_page": n, "total": l.count])
    }

    func antwort(_ a: Testserver.Anfrage) -> Testserver.Antwort {
        if stumm { return .text("<html>Bad Gateway</html>", "text/html", 502) }
        if a.pfad.hasPrefix("/uploads/") {
            let t = a.pfad.split(separator: "/")
            return t[1] == "\(marke)" ? .bild(ordner.appendingPathComponent(namen[Int(t[2].prefix { $0.isNumber })! - 1])) : .text("abgelaufen", "text/plain", 403)
        }
        guard a.pfad.hasPrefix("/api/v2/") else { return .text("<html></html>", "text/html", 404) }
        guard a.kopf["accept"] == "application/json", a.kopf["content-type"] == "application/json" else { return fehler(415, "Unexpected Content-Type") }
        let p = String(a.pfad.dropFirst(8)), d = a.json
        if let t = a.kopf["authorization"], t != "Bearer tok+/=" { return fehler(400, "Invalid token") }
        if p == "Version" { return .json(["version": version, "is_new_release_available": false]) }
        guard a.kopf["authorization"] != nil else { return fehler(401, "Login required.") }
        switch (a.methode, p) {
        case ("GET", "Auth::user"): return .json(["id": 1, "username": "anna", "has_token": true])
        case ("GET", "Albums"):
            return .json(["smart_albums": [album("unsorted", "Unsortiert")], "tag_albums": [album("TagAlbumCCCCCCCCCCCCCCCC", "Tag", tag: true)], "pinned_albums": [album(Self.b, "Rom")], "albums": [album(Self.a, "Italien", unter: true)], "shared_albums": []])
        case ("GET", "Album::albums"):
            let (l, r) = seiten([album("AlbumLeerDDDDDDDDDDDDDDD", "Leer"), album(Self.b, "Rom")], a, 1)
            return .json(r.merging(["data": Array(l)]) { x, _ in x })
        case ("GET", "Album::photos"):
            guard let i = a.abfrage["album_id"], let alle = alben[i] else { return fehler(404, "No query results for model [Album].") }
            listen += 1
            var l = alle.sorted(); if wackelt, listen % 4 == 1 { l.swapAt(0, 5) }          // Seite 1 des ersten Durchgangs anders sortiert
            let (s, r) = seiten(l, a, 4)
            return .json(r.merging(["photos": s.map { foto($0, i) }]) { x, _ in x })
        case ("POST", "Photo::move"):
            let ids = d["photo_ids"] as! [String]
            guard d.keys.contains("album_id"), d.keys.contains("from_id") else { return fehler(422, "The from id field must be present.") }
            if ids.contains(where: geloescht.contains) { return fehler(404, "No query results for model [Photo].") }
            if ids.contains(where: gesperrt.contains) { return fehler(403, "Insufficient privileges") }
            rufe += 1; if let n = ausfallAb, rufe >= n { stumm = true; return .text("", "text/html", 502) }
            if let von = d["from_id"] as? String { alben[von]!.subtract(ids); for i in ids { sterne.remove(von + "/" + i) } }
            if let nach = d["album_id"] as? String { alben[nach]!.formUnion(ids) }
            return Testserver.Antwort(code: 204)
        case ("POST", "Photo::highlight"):
            for i in d["photo_ids"] as! [String] { sterne.insert((d["album_id"] as! String) + "/" + i) }
            return Testserver.Antwort(code: 204)
        default: return fehler(404, "The route \(p) could not be found.")
        }
    }
}

extension Alle { @Suite final class LycheeTests {
    let ort: URL, l: FalschesLychee
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
        l = try FalschesLychee(ort.appendingPathComponent("bilder"))
    }
    deinit { try? FileManager.default.removeItem(at: ort) }
    private func fehlertext(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return meldung(error) } }
    private func anmelden(_ z: Zugang) throws -> Zugang { try Lychee.anmelden(z, zeige: { _, _ in }, weiter: { true }) }
    private func album(_ q: Lychee) throws -> AlbumInfo { try #require(try q.alben().first { $0.name == "Italien" }) }
    private let A = FalschesLychee.a, B = FalschesLychee.b, nr = FalschesLychee.nr

    @Test func anmeldung() throws {
        #expect(try anmelden(l.zugang) == l.zugang)
        #expect(try anmelden(Zugang(url: l.zugang.url + "/gallery/abc", schluessel: "Bearer tok+/=")).url == l.zugang.url)
        let t = fehlertext { _ = try anmelden(Zugang(url: l.zugang.url, schluessel: "falschesWort")) }
        #expect(t.contains("API-Token") && !t.contains("falschesWort"))
        #expect(fehlertext { _ = try anmelden(Zugang(url: l.zugang.url + "/falsch", schluessel: "tok+/=")) }.contains("kein Lychee"))
        l.version = "7.0.2"; #expect(fehlertext { _ = try anmelden(l.zugang) }.contains("zu alt"))
        l.version = NSNull(); #expect(fehlertext { _ = try anmelden(l.zugang) }.isEmpty)          // Version verborgen
    }

    @Test func albenUndRechte() throws {
        let r = try l.quelle.alben().sorted { $0.name < $1.name }
        #expect(r.map(\.name) == ["Italien", "Italien / Rom"] && r.map(\.anzahl) == [9, 1])
        #expect(r.allSatisfy { $0.aenderbar && Kennung.gueltig($0.id) })
        let q = l.quelle; #expect(try q.titelbild(album(q)).width == 1350)
        l.besitzer = false; #expect(try l.quelle.alben().allSatisfy { !$0.aenderbar })
    }

    @Test func fotosUndVorschau() throws {
        let q = l.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        #expect(f.count == 8 && f[0].name == "IMG_0001.jpg" && f[0].zeit == "2025-07-10T09:12:00" && f[0].breite == 4000 && f[0].hoehe == 6000)
        #expect(try q.vorschau(f[0], a.id).endung == "jpg" && l.server.anfragen.last!.abfrage.keys.contains("m2"))
        // Abgelaufene Bildadressen werden einmal erneuert
        l.marke = 2; #expect(try !q.vorschau(f[1], a.id).0.isEmpty)
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { _, _, _ in throw Abgebrochen() } }
        // Unsichere Sortierung: ein Foto doppelt, eines fehlt
        l.wackelt = true; l.listen = 0; #expect(try q.fotos(a, alt: [:]) { _, _, _ in }.count == 8)
    }

    @Test func tokenBleibtBeimServer() throws {
        let fremd = try Testserver { _ in .text("x", "text/plain", 404) }
        // Bilder auf einem anderen Port gelten als fremd
        let s = try Testserver { a in
            a.pfad.hasSuffix("Version") ? .json(["version": "8.0.0"]) : a.pfad.hasSuffix("user") ? .json(["id": 1, "username": "a"])
                : .json(["albums": [["id": "AlbumItalienAAAAAAAAAAAA", "title": "A", "num_photos": 1, "thumb": ["id": "t", "thumb": fremd.adresse + "/t.jpg"], "rights": [String: Any]()] as [String: Any]]])
        }
        let r = Lychee(Zugang(url: s.adresse, schluessel: "geheim")) { _ in }
        #expect(throws: (any Error).self) { try r.titelbild(r.alben()[0]) }
        #expect(fremd.anfragen.count == 1 && fremd.anfragen[0].kopf["authorization"] == nil && s.anfragen[0].kopf["authorization"] == "Bearer geheim")
    }

    @Test func teilweiseAbgelehnt() throws {
        let q = l.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        l.gesperrt = [nr(2)]
        let r = try q.entfernen(a.id, Array(f.prefix(3)))
        #expect(r.map { $0.fehler == nil } == [true, false, true] && l.alben[A]!.contains(nr(2)) && !l.alben[A]!.contains(nr(1)))
        #expect(l.alben[B] == [nr(1)])                               // andere Alben bleiben
        l.gesperrt = Set(f.map(\.id)); #expect(fehlertext { _ = try q.entfernen(a.id, [f[3]]) }.contains("erlaubt das mit diesem Benutzer nicht"))
        #expect(!l.server.anfragen.contains { $0.pfad.contains("delete") || $0.methode == "DELETE" })
    }

    @Test func zurueckMitFavorit() throws {
        l.sterne = [A + "/" + nr(2)]
        let q = l.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        let r = try q.entfernen(a.id, Array(f.prefix(3)))
        #expect(r.map(\.nach) == [nil, "stern", nil] && l.sterne.isEmpty)
        let s = Sicherung(album_id: a.id, album: "", entfernt: r.map(\.id), verschoben: [nr(2): "stern"])
        #expect(try q.zurueckholen(s) == 3 && l.alben[A]!.count == 9 && l.sterne == [A + "/" + nr(2)])
        #expect(try q.zurueckholen(s) == 3)
        _ = try q.entfernen(a.id, Array(f.prefix(3))); l.geloescht = [nr(1)]
        #expect(try q.zurueckholen(s) == 2 && l.alben[A]!.count == 8)
        l.gesperrt = [nr(3)]; l.alben[A]!.remove(nr(3)); #expect(!fehlertext { _ = try q.zurueckholen(s) }.isEmpty)
        l.alben[A] = nil; #expect(fehlertext { _ = try q.zurueckholen(s) }.contains("gibt es in Lychee nicht mehr"))
    }

    @Test func serverFaelltAus() throws {
        let q = l.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        let viele = Array(f.prefix(2)) + (100..<148).map { Foto(id: nr($0), name: "x", zeit: "") } + f.dropFirst(2)
        l.ausfallAb = 2
        let r = try q.entfernen(a.id, viele)
        #expect(r.filter { $0.fehler == nil }.count == 50 && r.last!.nach == "?" && r.last!.fehler != nil)
        #expect(!fehlertext { _ = try q.entfernen(a.id, f) }.isEmpty && !fehlertext { _ = try q.fotos(a, alt: [:]) { _, _, _ in } }.isEmpty)
        let z = Zugang(url: "http://127.0.0.1:1", schluessel: "x"); #expect(fehlertext { _ = try anmelden(z) }.contains("nicht erreichbar"))
    }

    @Test func vonAnfangBisEnde() throws {
        let q = l.quelle, a = try album(q), b = try Ablauf.abgleichen(q, a) { _, _, _ in }
        #expect(try b.hinweis == nil && b.album()?.fotos.count == 8 && b.bild(nr(3)) != nil)
        let r = try Ablauf.anwenden(q, b, [nr(1), nr(3)], schutz: [])
        #expect(r.entfernt == 2 && r.fehler.isEmpty && l.alben[A]!.count == 7 && l.alben[B] == [nr(1)])
        let datei = try #require(try FileManager.default.contentsOfDirectory(at: b.sicherungen, includingPropertiesForKeys: nil).first)
        #expect(try Ablauf.zurueckholen(q, b, datei) == 2 && l.alben[A]!.count == 9)
        #expect(try b.album()?.fotos.count == 8)
    }
} }
