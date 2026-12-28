import Foundation
import Testing
@testable import PhotoSort

/// Spielt ein Piwigo nach. Aufbau der Antworten wie in include/ws_functions von Version 16.
final class FalschesPiwigo: @unchecked Sendable {
    let ordner: URL, namen: [String]
    var server: Testserver!
    var alben: [Int: [Int]] = [:]           // Album -> Fotos in Rangfolge
    var fest = Set<Int>()                   // liegen physisch in Album 7
    var geloescht = Set<Int>()
    var angemeldet = false, admin = true, version = "16.5.0", folge = "date_available DESC, file ASC", proProSeite = 5
    var ohneDerivat = false, fremdeAdresse = false, stumm = false, abreissen = false, blockFehlerAb: Int?
    var logins = 0, entferntRufe = 0
    let schloss = NSLock()

    init(_ o: URL) throws {
        ordner = o; try Testbilder.ordner(o, serien: [3, 3])
        namen = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted()
        alben[7] = Array(1...namen.count) + [99]; alben[8] = [1]
        server = try Testserver { [unowned self] a in self.antwort(a) }
    }
    var zugang: Zugang { Zugang(url: server.adresse + "/galerie", nutzer: "anna", schluessel: "geheim") }
    var quelle: Piwigo { Piwigo(zugang) { _ in } }

    private func ok(_ r: Any) -> Testserver.Antwort { var a = Testserver.Antwort.json(["stat": "ok", "result": r]); a.typ = "text/plain; charset=utf-8"; return a }
    private func fehler(_ nr: Int, _ t: String) -> Testserver.Antwort { .json(["stat": "fail", "err": nr, "message": t], (400..<600).contains(nr) ? nr : 200) }
    static func felder(_ d: Data) -> [(String, String)] {
        String(decoding: d, as: UTF8.self).split(separator: "&").map { let t = $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { String($0).removingPercentEncoding! }; return (t[0], t[1]) }
    }
    private func foto(_ i: Int) -> [String: Any] {
        if i == 99 { return ["id": 99, "file": "film.mp4", "name": "Film", "width": NSNull(), "height": NSNull(), "date_creation": NSNull(), "derivatives": [String: Any]()] }
        let w = fremdeAdresse ? "http://intern.invalid/galerie" : server.adresse + "/galerie", z = Bilddatei.lies(ordner.appendingPathComponent(namen[i - 1])).zeit!
        func d(_ k: String, _ b: Int, _ h: Int) -> [String: Any] { ["url": "\(w)/i.php?/upload/\(i)-\(k).jpg", "width": b, "height": h] }
        return ["id": i, "file": namen[i - 1], "name": "Titel", "width": 1350, "height": 900, "date_creation": i == 8 ? NSNull() : z.replacingOccurrences(of: "T", with: " ") as Any, "date_available": "2025-08-01 10:00:00",
                "element_url": "\(w)/upload/\(i).jpg", "derivatives": ["square": d("sq", 120, 120), "medium": d("me", 792, 528), "xlarge": d("xl", 1224, 816), "xxlarge": d("xx", 1350, 900)]]
    }

    func antwort(_ a: Testserver.Anfrage) -> Testserver.Antwort {
        schloss.lock(); defer { schloss.unlock() }
        if stumm { return .text("<html>Bad Gateway</html>", "text/html", 502) }
        if a.pfad.hasPrefix("/galerie/i.php") || a.pfad.hasPrefix("/galerie/upload/") {
            if !(a.kopf["cookie"] ?? "").contains("pwg_id=s1") || !angemeldet { return .text("Zugriff verweigert", "text/plain", 401) }
            if ohneDerivat && a.pfad.hasSuffix("i.php") { return .text("kaputt", "text/plain", 500) }
            let nr = Int((a.pfad.hasSuffix("i.php") ? a.abfrage.keys.first! : a.pfad).split(separator: "/").last!.prefix { $0.isNumber })!
            return .bild(ordner.appendingPathComponent(namen[nr - 1]))
        }
        guard a.pfad == "/galerie/ws.php" else { return .text("<html>Not found</html>", "text/html", 404) }
        let f = a.daten.isEmpty ? a.abfrage.map { ($0.key, $0.value) } : Self.felder(a.daten), d = Dictionary(f, uniquingKeysWith: { _, b in b }), ids = f.filter { $0.0 == "image_id[]" }.map { Int($0.1)! }
        let drin = angemeldet && (a.kopf["cookie"] ?? "").contains("pwg_id=s1")
        switch d["method"] {
        case "pwg.session.getStatus":
            return ok(["username": drin ? "anna" : "guest", "status": drin ? (admin ? "webmaster" : "normal") : "guest", "pwg_token": "tok", "version": version, "available_sizes": ["square", "thumb", "medium", "xlarge", "xxlarge"]])
        case "pwg.session.login":
            logins += 1
            guard d["username"] == "anna", d["password"] == "geheim", a.methode == "POST" else { return fehler(999, "Invalid username/password") }
            angemeldet = true; var r = ok(true); r.kopf["Set-Cookie"] = "pwg_id=s1; path=/galerie/; HttpOnly"; return r
        case "pwg.categories.getList":
            if let g = d["thumbnail_size"], g != "medium" { return fehler(1003, "Invalid thumbnail_size") }
            let namen = [7: "Reise / Italien", 8: "Garten", 9: "Leer"]
            return ok(["categories": namen.keys.sorted().filter { d["cat_id"] == nil || d["cat_id"] == "\($0)" }.map { n in
                ["id": n, "name": namen[n]!, "nb_images": drin ? alben[n]?.count ?? 0 : 0, "image_order": folge, "date_last": "2025-07-10 09:12:00", "tn_url": "\(server.adresse)/galerie/i.php?/upload/1-me.jpg"] as [String: Any] }])
        case "pwg.categories.getAdminList":
            guard drin, admin else { return fehler(401, "Access denied") }
            return ok(["categories": [["id": "7", "dir": NSNull()], ["id": "8", "dir": "garten"]]])
        case "pwg.categories.getImages":
            let nr = Int(d["cat_id"]!)!, seite = Int(d["page"]!)!
            guard var l = alben[nr] else { return fehler(404, "cat_id {\(nr)} not found") }
            if d["order"] == "id" { l.sort() }
            if !drin { l = [] }
            return ok(["paging": ["page": seite, "per_page": proProSeite, "count": 0, "total_count": "\(l.count)"], "images": l.dropFirst(seite * proProSeite).prefix(proProSeite).map(foto)] as [String: Any])
        case "pwg.images.getInfo":
            let i = Int(d["image_id"]!)!; return geloescht.contains(i) ? fehler(404, "image_id not found") : ok(foto(i))
        case "pwg.images.setCategory":
            guard drin, admin else { return fehler(401, "Access denied") }
            guard d["pwg_token"] == "tok" else { return fehler(403, "Invalid security token") }
            let nr = Int(d["category_id"]!)!
            if d["action"] == "associate" { alben[nr]! += ids.filter { !alben[nr]!.contains($0) } } else {
                entferntRufe += 1
                if let n = blockFehlerAb, entferntRufe >= n { if abreissen { stumm = true }; return .text("", "text/html", 502) }
                alben[nr]!.removeAll { ids.contains($0) && !fest.contains($0) }          // feste Fotos überspringt Piwigo ohne Meldung
            }
            return ok(NSNull())
        case "pwg.images.setRank":
            alben[Int(d["category_id"]!)!] = ids; return ok(["image_id": ids])
        default: return fehler(501, "Method name is not valid")
        }
    }
}

extension Alle { @Suite final class PiwigoTests {
    let ort: URL, p: FalschesPiwigo
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
        p = try FalschesPiwigo(ort.appendingPathComponent("bilder"))
    }
    deinit { try? FileManager.default.removeItem(at: ort) }
    private func fehlertext(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return meldung(error) } }
    private func anmelden(_ z: Zugang) throws -> Zugang { try Piwigo.anmelden(z, zeige: { _, _ in }, weiter: { true }) }
    private func album(_ q: Piwigo) throws -> AlbumInfo { try #require(try q.alben().first { $0.name == "Reise / Italien" }) }

    @Test func anmeldung() throws {
        #expect(try anmelden(p.zugang) == p.zugang)
        #expect(try anmelden(Zugang(url: p.zugang.url + "/index.php?/categories", nutzer: "anna", schluessel: "geheim")).url == p.zugang.url)
        p.angemeldet = false
        let t = fehlertext { _ = try anmelden(Zugang(url: p.zugang.url, nutzer: "anna", schluessel: "falschesWort")) }
        #expect(t.contains("Benutzername oder Passwort") && !t.contains("falschesWort"))
        #expect(fehlertext { _ = try anmelden(Zugang(url: p.server.adresse, nutzer: "anna", schluessel: "geheim")) }.contains("kein Piwigo"))
        p.version = "13.8.0"; #expect(fehlertext { _ = try anmelden(p.zugang) }.contains("zu alt"))
    }

    @Test func albenUndRechte() throws {
        let l = try p.quelle.alben().sorted { $0.name < $1.name }
        #expect(l.map(\.name) == ["Garten", "Reise / Italien"] && l.map(\.anzahl) == [1, 9])
        #expect(l.map(\.aenderbar) == [false, true])                // Garten ist ein Ordner auf dem Server
        #expect(l.allSatisfy { Kennung.gueltig($0.id) } && l[1].id.hasSuffix("_7"))
        #expect(try p.quelle.titelbild(l[1]).width == 1350)
        p.admin = false
        #expect(try p.quelle.alben().allSatisfy { !$0.aenderbar })
        let q = p.quelle; #expect(fehlertext { _ = try q.entfernen(l[1].id, [Foto(id: "1", name: "a", zeit: "")]) }.contains("Administrator"))
    }

    @Test func fotosUndVorschau() throws {
        let q = p.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        #expect(f.count == 8 && !f.contains { $0.name.hasSuffix("mp4") })
        #expect(f[0].name == "IMG_0001.jpg" && f[0].zeit == "2025-07-10T09:12:00" && f[0].breite == 1350 && f[0].hoehe == 900)
        #expect(f[7].zeit.isEmpty)                                   // nur das Datum des Hochladens bekannt
        #expect(try q.vorschau(f[0], a.id).endung == "jpg")
        #expect(p.server.anfragen.last!.abfrage.keys.first == "/upload/1-xx.jpg")
        // Ohne vorherige Liste, mit falscher Adresse hinter einem Proxy und ohne fertige Größe
        p.ohneDerivat = true; p.fremdeAdresse = true
        #expect(try p.quelle.vorschau(f[1], a.id).0.count > 1000)
        // Abbrechen kommt durch
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { _, _, _ in throw Abgebrochen() } }
    }

    @Test func abgelaufeneSitzung() throws {
        let q = p.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        p.angemeldet = false; #expect(try q.fotos(a, alt: [:]) { _, _, _ in }.count == 8)
        p.angemeldet = false; #expect(try !q.vorschau(f[0], a.id).0.isEmpty)
        // Läuft die Sitzung mitten in der Liste ab, wird sie neu geholt
        let einmal = Kasten(true), p = p
        #expect(try q.fotos(a, alt: [:]) { _, _, _ in if einmal.aendere({ w in defer { w = false }; return w }) { p.angemeldet = false } }.count == 8)
        #expect(p.logins == 4)
    }

    @Test func festeFotosWerdenGemeldet() throws {
        p.fest = [2]
        let q = p.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        let r = try q.entfernen(a.id, Array(f.prefix(3)))
        #expect(r.map { $0.fehler == nil } == [true, false, true] && r[1].fehler!.contains("fest"))
        #expect(p.alben[7] == [2, 4, 5, 6, 7, 8, 99])
    }

    @Test func reihenfolgeUndZurueck() throws {
        p.folge = "rank ASC"; p.alben[7] = [5, 3, 1, 8, 2, 7, 4, 6]
        let q = p.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        let r = try q.entfernen(a.id, f.filter { ["5", "8", "6"].contains($0.id) })
        #expect(p.alben[7] == [3, 1, 2, 7, 4] && Dictionary(uniqueKeysWithValues: r.map { ($0.id, $0.nach) }) == ["5": "1", "8": "4", "6": "8"])
        let s = Sicherung(album_id: a.id, album: "", entfernt: r.map(\.id), verschoben: Dictionary(uniqueKeysWithValues: r.map { ($0.id, $0.nach!) }))
        #expect(try q.zurueckholen(s) == 3 && p.alben[7] == [5, 3, 1, 8, 2, 7, 4, 6])
        #expect(try q.zurueckholen(s) == 3 && p.alben[7] == [5, 3, 1, 8, 2, 7, 4, 6])           // zweimal schadet nicht
        // Inzwischen gelöschte Fotos trägt es nicht wieder ein
        _ = try q.entfernen(a.id, f.filter { $0.id == "5" || $0.id == "8" }); p.geloescht = [5]
        #expect(try q.zurueckholen(s) == 2 && !p.alben[7]!.contains(5) && p.alben[7]!.contains(8))
        p.alben[7] = nil; #expect(fehlertext { _ = try q.zurueckholen(s) }.contains("gibt es in Piwigo nicht mehr"))
    }

    @Test func serverFaelltAus() throws {
        p.alben[7] = Array(1...8); p.proProSeite = 500
        let q = p.quelle, a = try album(q), f = try q.fotos(a, alt: [:]) { _, _, _ in }
        // Zweiter Block scheitert, der Server lebt noch: Nachsehen klärt alles. Fotos außerhalb des Albums füllen den ersten Block.
        let viele = f.prefix(2) + (200..<248).map { Foto(id: "\($0)", name: "x", zeit: "") } + f.dropFirst(2)
        p.blockFehlerAb = 2
        var r = try q.entfernen(a.id, Array(viele))
        #expect(r.filter { $0.fehler != nil }.map(\.id) == ["3", "4", "5", "6", "7", "8"] && p.alben[7] == [3, 4, 5, 6, 7, 8])
        // Danach ist der Server ganz weg: Ungewisses wird gemeldet und für das Zurückholen gemerkt
        p.alben[7] = Array(1...8); p.entferntRufe = 0; p.abreissen = true
        r = try q.entfernen(a.id, Array(viele))
        #expect(r.filter { $0.fehler == nil }.count == 50 && r.last!.nach == "?" && r.last!.fehler!.contains("vielleicht"))
        #expect(fehlertext { _ = try q.alben() }.contains("Fehler (502)"))
        p.stumm = false; p.alben[7] = [3, 4, 5, 6]                    // der Block war doch halb angekommen
        #expect(try q.zurueckholen(Sicherung(album_id: a.id, album: "", entfernt: ["1", "2"], verschoben: ["7": "?", "8": "?"])) == 4 && Set(p.alben[7]!) == Set(1...8))
        // Von Anfang an weg
        p.entferntRufe = 0; p.stumm = true
        #expect(!fehlertext { _ = try q.entfernen(a.id, f) }.isEmpty && !fehlertext { _ = try q.fotos(a, alt: [:]) { _, _, _ in } }.isEmpty)
    }

    @Test func vonAnfangBisEnde() throws {
        let q = p.quelle, a = try album(q), b = try Ablauf.abgleichen(q, a) { _, _, _ in }
        #expect(try b.hinweis == nil && b.album()?.fotos.count == 8 && b.bild("3") != nil)
        let r = try Ablauf.anwenden(q, b, ["1", "3"], schutz: [])
        #expect(r.entfernt == 2 && r.fehler.isEmpty && p.alben[7]!.contains(2) && !p.alben[7]!.contains(3) && p.alben[8] == [1])
        let datei = try #require(try FileManager.default.contentsOfDirectory(at: b.sicherungen, includingPropertiesForKeys: nil).first)
        #expect(try Ablauf.zurueckholen(q, b, datei) == 2 && Set(p.alben[7]!) == Set(1...8).union([99]))
        #expect(try b.album()?.fotos.count == 8)
    }
} }
