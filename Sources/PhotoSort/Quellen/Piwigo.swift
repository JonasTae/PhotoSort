import CoreGraphics
import Foundation
import ImageIO

/// Piwigo ab Version 14 über ws.php. Angemeldet wird wie im Browser, die Sitzung hängt am Cookie.
final class Piwigo: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "Piwigo", symbol: "server.rack", unter: L("Eigene Fotogalerie"),
        text: L("Verbindet sich mit deiner Piwigo-Galerie und zeigt deren Alben."), aktion: .album, wo: L("In Piwigo"), bleibt: L("In deiner Piwigo-Galerie"),
        grenze: L("PhotoSort löscht in Piwigo nichts. Liegt ein Foto nur in diesem einen Album, gehört es danach zu keinem Album mehr. Du findest es in der Verwaltung unter „Stapelverarbeitung“ mit dem Filter „Verwaiste Dateien“. Lösche dort die verwaisten Fotos nicht, sonst sind sie endgültig weg. Alben, die Piwigo aus Ordnern auf dem Server eingelesen hat, lassen sich nur ansehen, weil ihre Fotos fest dazugehören."),
        vorher: L("Fotos, die nur in diesem Album liegen, führt Piwigo danach als „Verwaiste Dateien“. Lösche sie dort nicht, sonst sind sie endgültig weg."),
        formular: Formular(anleitung: L("Trage die Adresse ein, unter der du deine Galerie im Browser öffnest, dazu den Benutzernamen und das Passwort, mit denen du dich dort anmeldest."),
            felder: [.init(art: .adresse, name: L("Adresse der Galerie"), beispiel: "https://fotos.example.org/piwigo"), .init(art: .nutzer, name: L("Benutzername")), .init(art: .schluessel, name: L("Passwort"))],
            hinweis: L("Nötig ist Piwigo 14 oder neuer. Fotos aus Alben entfernen dürfen nur Administratoren. Mit einem anderen Konto kannst du die Alben ansehen und sortieren. Ab Piwigo 16 geht auch ein API-Schlüssel aus deinem Profil: Die ID kommt ins Feld „Benutzername“, das Geheimnis ins Feld „Passwort“. Den brauchst du auch, wenn deine Anmeldung einen zweiten Code verlangt.")))

    let id = QuellenID.piwigo
    let parallel = 4
    private let zugang: Zugang, netz: Netz
    private let schloss = NSLock()
    private let bilder = Kasten<[String: Galerie.Bild]>([:])

    init(_ zugang: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) { self.zugang = zugang; netz = Netz("Piwigo", zugang.url) }

    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        var z = z
        if let r = z.url.range(of: #"/[^/]*\.php.*$"#, options: .regularExpression) { z.url.removeSubrange(r) }     // aus dem Browser kopiert
        z.url = try Galerie.ziel(Netz("Piwigo", z.url), "/ws.php?format=json&method=pwg.session.getStatus")
        _ = try Piwigo(z, gemerkt: { _ in }).alben()
        return z
    }

    // MARK: Anfragen

    private func ruf(_ methode: String, _ felder: [(String, String)] = []) throws -> Any? {
        var daten: Data, code = 200
        do { daten = try netz.formular("POST", "/ws.php?format=json", [("method", methode)] + felder).daten } catch let e as Netz.Status { (daten, code) = (e.daten, e.code) }
        // PHP-Warnungen können vor der Antwort stehen
        if let a = daten.range(of: Data(#"{"stat""#.utf8)) { daten = daten[a.lowerBound...] }
        guard let o = (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any], let stat = o["stat"] as? String else {
            if code >= 500 { throw Fehler("Piwigo meldet einen Fehler (\(code)). Versuche es später noch einmal.") }
            if code == 401 || code == 403 { throw Fehler("Der Server lässt die Verbindung nicht zu (\(code)). Vielleicht ist die Schnittstelle von Piwigo abgeschaltet oder die Seite zusätzlich geschützt.") }
            throw Fehler("Unter dieser Adresse antwortet kein Piwigo. Trage die Adresse ein, unter der du die Galerie im Browser öffnest.")
        }
        if stat == "ok" { return o["result"] }
        let nr = Self.zahl(o["err"]) ?? code
        switch nr {
        case 999: throw Galerie.Abgelehnt(code: nr, text: L("Piwigo lehnt Benutzername oder Passwort ab. Verlangt deine Anmeldung einen zweiten Code, nimm einen API-Schlüssel (ab Piwigo 16)."))
        case 401, 403: throw Galerie.Abgelehnt(code: nr, text: L("Piwigo erlaubt das mit diesem Konto nicht. Dafür brauchst du ein Administratorkonto."))
        default: throw Galerie.Abgelehnt(code: nr, text: L("Piwigo meldet einen Fehler (\(nr)). \(o["message"] as? String ?? "")"))
        }
    }
    /// Manche Versionen liefern Zahlen als Text
    private static func zahl(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }

    private struct Sitzung { var token: String, admin: Bool, groessen: [String] }
    private func stand() throws -> Sitzung? {
        guard let s = try ruf("pwg.session.getStatus") as? [String: Any] else { throw Fehler("Unter dieser Adresse antwortet kein Piwigo.") }
        let art = s["status"] as? String ?? "guest"
        if art == "guest" { return nil }
        if let v = s["version"] as? String, let n = Int(v.prefix { $0.isNumber }), n < 14 { throw Fehler("Dein Piwigo (Version \(v)) ist zu alt. Nötig ist Version 14 oder neuer.") }
        return Sitzung(token: s["pwg_token"] as? String ?? "", admin: art == "admin" || art == "webmaster", groessen: s["available_sizes"] as? [String] ?? [])
    }
    /// Meldet sich an, wenn nötig. Nach etwa einer Stunde läuft die Sitzung ab, und Piwigo zeigt dann ohne Fehlermeldung nur noch, was Gäste sehen.
    private func sitzung() throws -> Sitzung {
        schloss.lock(); defer { schloss.unlock() }
        if let s = try stand() { return s }
        _ = try ruf("pwg.session.login", [("username", zugang.nutzer), ("password", zugang.schluessel)])
        guard let s = try stand() else { throw Fehler("Die Anmeldung bei Piwigo hat nicht gehalten. Prüfe, ob die Adresse genau so lautet wie im Browser.") }
        return s
    }
    /// Lief die Sitzung unterwegs ab, ist das Ergebnis unvollständig und wird neu geholt
    private func angemeldet<T>(_ f: (Sitzung) throws -> T) throws -> T {
        for _ in 0..<2 { let s = try sitzung(), r = try f(s); if try stand() != nil { return r } }
        throw Fehler("Piwigo meldet dich immer wieder ab. Versuche es später noch einmal.")
    }

    // MARK: Alben und Fotos

    func alben() throws -> [AlbumInfo] {
        try angemeldet { s in
            var felder = [("recursive", "true"), ("fullname", "true")]
            if let g = ["small", "medium", "large"].first(where: s.groessen.contains) { felder.append(("thumbnail_size", g)) }
            guard let liste = (try ruf("pwg.categories.getList", felder) as? [String: Any])?["categories"] as? [[String: Any]] else { throw Fehler("Piwigo hat keine Alben geliefert.") }
            // Alben mit einem Ordner auf dem Server: Ihre Fotos lassen sich nicht herauslösen
            var fest = Set<Int>()
            if s.admin, let alle = (try ruf("pwg.categories.getAdminList") as? [String: Any])?["categories"] as? [[String: Any]] {
                fest = Set(alle.filter { ($0["dir"] as? String)?.isEmpty == false }.compactMap { Self.zahl($0["id"]) })
            }
            return liste.compactMap { a in
                guard let nr = Self.zahl(a["id"]), let n = Self.zahl(a["nb_images"]), n > 0 else { return nil }
                return AlbumInfo(id: Kennung.album(.piwigo, netz.basis, "\(nr)"), quelle: .piwigo, name: a["name"] as? String ?? "?", anzahl: n, titelbild: a["tn_url"] as? String,
                                 geaendert: (a["date_last"] as? String)?.replacingOccurrences(of: " ", with: "T"), aenderbar: s.admin && !fest.contains(nr))
            }
        }
    }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let t = album.titelbild else { throw Fehler("Kein Titelbild.") }
        return try geschuetzt { try Immich.bild(lade(t).daten) }
    }

    /// Alle Einträge eines Albums. Ohne `ordnung` in der Reihenfolge, die im Album eingestellt ist.
    private func inhalt(_ nr: String, ordnung: String? = "id", _ melde: (Int, Int) throws -> Void = { _, _ in }) throws -> [[String: Any]] {
        var r: [[String: Any]] = [], schon = Set<Int>(), seite = 0, gelesen = 0
        while true {
            let felder = [("cat_id", nr), ("per_page", "500"), ("page", "\(seite)")] + (ordnung.map { [("order", $0)] } ?? [])
            guard let a = try ruf("pwg.categories.getImages", felder) as? [String: Any], let liste = a["images"] as? [[String: Any]] else { throw Fehler("Piwigo hat keine Fotoliste geliefert.") }
            gelesen += liste.count; seite += 1
            r += liste.filter { Self.zahl($0["id"]).map { schon.insert($0).inserted } ?? false }
            let gesamt = Self.zahl((a["paging"] as? [String: Any])?["total_count"])
            try melde(gelesen, gesamt ?? gelesen)
            if liste.isEmpty || gelesen >= gesamt ?? .max { return r }
        }
    }
    private func nummern(_ nr: String) throws -> Set<String> { try angemeldet { _ in Set(try inhalt(nr).compactMap { Self.zahl($0["id"]).map(String.init) }) } }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        try angemeldet { _ in
            try inhalt(Kennung.imServer(album.id)) { try melde(L("Fotos werden aufgelistet"), $0, $1) }.compactMap { e in
                guard let nr = Self.zahl(e["id"]), let datei = e["file"] as? String, Galerie.istBild(datei) else { return nil }
                let b = Self.bild(e), z = (e["date_creation"] as? String ?? "").replacingOccurrences(of: " ", with: "T")
                bilder.aendere { $0["\(nr)"] = b }
                return Foto(id: "\(nr)", name: datei, zeit: Zeit.lies(z) == nil ? "" : z, breite: b.breite, hoehe: b.hoehe, bytes: nil)
            }
        }
    }
    private static func bild(_ e: [String: Any]) -> Galerie.Bild {
        let d = (e["derivatives"] as? [String: Any] ?? [:]).filter { $0.key != "square" && $0.key != "thumb" }
        return Galerie.Bild(original: e["element_url"] as? String, breite: zahl(e["width"]), hoehe: zahl(e["height"]), groessen: d.values.compactMap { v in
            guard let v = v as? [String: Any], let u = v["url"] as? String, let b = zahl(v["width"]), let h = zahl(v["height"]) else { return nil }
            return (u, b, h)
        })
    }

    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        var b = bilder.wert[foto.id]
        if b == nil {
            _ = try sitzung()
            guard let e = try ruf("pwg.images.getInfo", [("image_id", foto.id)]) as? [String: Any] else { throw Fehler("Piwigo hat zu diesem Foto nichts geliefert.") }
            b = Self.bild(e); bilder.aendere { $0[foto.id] = b }
        }
        return try geschuetzt { try Galerie.erstes(b!.adressen) { try Galerie.vorschau(lade($0).daten) } }
    }
    /// Geschützte Bilder gibt es nur mit gültiger Sitzung
    private func geschuetzt<T>(_ f: () throws -> T) throws -> T {
        do { return try f() } catch { guard try stand() == nil else { throw error }; _ = try sitzung(); return try f() }
    }
    /// Lädt ein Bild. Hinter einem Proxy nennt Piwigo manchmal eine Adresse, die von außen nicht stimmt.
    private func lade(_ adresse: String) throws -> Netz.Antwort {
        let hier = URLComponents(string: netz.basis)
        guard var u = URL(string: adresse, relativeTo: URL(string: netz.basis + "/")).flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: true) }) else { throw Fehler("Piwigo nennt keine gültige Bildadresse.") }
        let fremd = u.host != hier?.host ? u.string : nil
        (u.scheme, u.host, u.port) = (hier?.scheme, hier?.host, hier?.port)
        return try Galerie.erstes([u.string, fremd].compactMap { $0 }) {
            let a = try netz.hole("GET", $0, zeit: 120)          // Größen entstehen oft erst beim ersten Abruf
            guard CGImageSourceCreateWithData(a.daten as CFData, nil).map(CGImageSourceGetCount) ?? 0 > 0 else { throw Fehler("Piwigo hat statt des Bildes etwas anderes geliefert.") }
            return a
        }
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von Piwigo. „Album neu laden“ versucht es noch einmal.")
    }

    // MARK: Entfernen und Zurückholen

    private func ordne(_ aktion: String, _ nr: String, _ ids: [String]) throws {
        func los() throws { _ = try ruf("pwg.images.setCategory", [("category_id", nr), ("action", aktion), ("pwg_token", try sitzung().token)] + ids.map { ("image_id[]", $0) }) }
        // Lief die Sitzung gerade ab, gilt der Token nicht mehr
        do { try los() } catch let e as Galerie.Abgelehnt where e.code == 401 || e.code == 403 { try los() }
    }
    /// Reihenfolge der Fotos, wenn sie im Album von Hand festgelegt ist, sonst nil. Zum Zurückschreiben muss die ganze Liste in eine Anfrage passen.
    private func handfolge(_ nr: String) throws -> [String]? {
        let a = ((try ruf("pwg.categories.getList", [("cat_id", nr)]) as? [String: Any])?["categories"] as? [[String: Any]])?.first { "\(Self.zahl($0["id"]) ?? 0)" == nr }
        let erste = (a?["image_order"] as? String ?? "").lowercased().split(separator: ",").first?.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
        guard erste == "rank" || erste == "rank asc", Self.zahl(a?["nb_images"]) ?? .max <= 900 else { return nil }
        return try inhalt(nr, ordnung: nil).compactMap { Self.zahl($0["id"]).map(String.init) }
    }

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let nr = Kennung.imServer(album)
        guard try sitzung().admin else { throw Fehler("Fotos aus Alben entfernen dürfen in Piwigo nur Administratoren. Trage den Zugang eines Administrators ein.") }
        var platz: [String: String] = [:]
        for (i, f) in ((try? handfolge(nr)) ?? []).enumerated() { platz[f] = "\(i + 1)" }
        return try Galerie.entferne(fotos.map(\.id), merke: platz, bleibt: L("gehört fest zu diesem Album, weil die Datei dort auf dem Server liegt"),
                                    nimm: { try ordne("dissociate", nr, $0) }, inhalt: { try nummern(nr) })
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let nr = Kennung.imServer(s.album_id), ids = Galerie.zurueck(s)
        guard try sitzung().admin else { throw Fehler("Fotos zurückholen dürfen in Piwigo nur Administratoren. Trage den Zugang eines Administrators ein.") }
        let vorher: Set<String>
        do { vorher = try nummern(nr) } catch let e as Galerie.Abgelehnt where e.code == 404 { throw Fehler("Dieses Album gibt es in Piwigo nicht mehr.") }
        // Piwigo würde auch gelöschte Fotos eintragen, deshalb vorher nachsehen
        let fehlen = try ids.filter { !vorher.contains($0) }.filter { i in
            do { _ = try ruf("pwg.images.getInfo", [("image_id", i)]); return true } catch let e as Galerie.Abgelehnt where e.code == 404 { return false }
        }
        for block in Galerie.bloecke(fehlen) { try ordne("associate", nr, block) }
        let danach = try nummern(nr), da = ids.filter(danach.contains)
        try Galerie.pruefe(offen: fehlen.count { !danach.contains($0) }, da: da.count, "Piwigo")
        stelleReihenfolgeHer(nr, s.verschoben ?? [:], Set(fehlen))
        return da.count
    }
    /// Die Fotos sind schon zurück. Klappt das hier nicht, stehen sie nur an anderer Stelle.
    private func stelleReihenfolgeHer(_ nr: String, _ merke: [String: String], _ neu: Set<String>) {
        let platz = merke.compactMap { i, p in neu.contains(i) ? Int(p.drop { $0 == "?" }).map { (id: i, stelle: $0) } : nil }.sorted { $0.stelle < $1.stelle }
        guard !platz.isEmpty, var folge = try? handfolge(nr) else { return }
        let weg = Set(platz.map(\.id)); folge.removeAll(where: weg.contains)
        for p in platz { folge.insert(p.id, at: min(max(p.stelle - 1, 0), folge.count)) }
        if folge.count > 1 { _ = try? ruf("pwg.images.setRank", [("category_id", nr)] + folge.map { ("image_id[]", $0) }) }
    }
}

/// Was Piwigo und Lychee gemeinsam brauchen
enum Galerie {
    /// Der Server hat geantwortet und die Anfrage sicher nicht ausgeführt
    struct Abgelehnt: LocalizedError { var code: Int, text: String; var errorDescription: String? { text } }

    /// Folgt einer Weiterleitung, etwa von http auf https, und liefert die neue Basis. Sonst würde aus jedem POST ein GET. Hier gehen noch keine Zugangsdaten mit.
    static func ziel(_ n: Netz, _ pfad: String, kopf: [String: String] = [:]) throws -> String {
        let a: Netz.Antwort
        do { a = try n.hole("GET", pfad, kopf: kopf) } catch is Netz.Status { return n.basis }
        guard let u = a.http.url, let neu = u.absoluteString.range(of: pfad, options: [.backwards, .anchored]).map({ String(u.absoluteString[..<$0.lowerBound]) }), neu != n.basis else { return n.basis }
        guard u.host == URL(string: n.basis)?.host, u.scheme == "https" else { throw Fehler("Die Adresse leitet weiter zu \(neu). Trage diese Adresse ein, wenn das dein Server ist.") }
        return neu
    }

    static func istBild(_ datei: String) -> Bool { ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "tif", "tiff", "bmp"].contains((datei as NSString).pathExtension.lowercased()) }

    struct Bild {
        var original: String?, breite: Int?, hoehe: Int?, groessen: [(url: String, breite: Int, hoehe: Int)]
        /// Bei gedrehten Fotos zählt manchmal die Datei, wie sie ist. Die kleineren Größen sind immer richtig herum.
        init(original: String?, breite: Int?, hoehe: Int?, groessen: [(url: String, breite: Int, hoehe: Int)]) {
            (self.original, self.breite, self.hoehe) = (original, breite, hoehe)
            self.groessen = groessen.sorted { max($0.breite, $0.hoehe) < max($1.breite, $1.hoehe) }
            if let b = breite, let h = hoehe, let g = self.groessen.last, (b > h && g.breite < g.hoehe) || (b < h && g.breite > g.hoehe) { (self.breite, self.hoehe) = (h, b) }
        }
        /// Adressen für die Vorschau, die beste zuerst
        var adressen: [String] {
            let lang = groessen.map { max($0.breite, $0.hoehe) }, voll = max(breite ?? .max, hoehe ?? .max)
            let gut = lang.firstIndex { $0 >= 1600 } ?? lang.lastIndex { $0 >= 1200 || $0 >= voll }
            var r = (gut.map { [groessen[$0].url] } ?? []) + [original].compactMap { $0 }
            for g in groessen.reversed() where !r.contains(g.url) { r.append(g.url) }
            return Array(r.prefix(3))
        }
    }

    static func erstes<T>(_ liste: [String], _ f: (String) throws -> T) throws -> T {
        var fehler: Error?
        for e in liste { do { return try f(e) } catch { fehler = fehler ?? error } }
        throw fehler ?? Fehler("Für dieses Foto gibt der Server kein Bild heraus.")
    }

    /// Gibt kleine JPEG-, PNG- und WebP-Bilder unverändert weiter und verkleinert alles andere
    static func vorschau(_ daten: Data) throws -> (Data, endung: String) {
        guard let q = CGImageSourceCreateWithData(daten as CFData, nil), let e = CGImageSourceCopyPropertiesAtIndex(q, 0, nil) as? [CFString: Any],
              let b = e[kCGImagePropertyPixelWidth] as? Int, let h = e[kCGImagePropertyPixelHeight] as? Int else { throw Fehler("Das Bild ist nicht lesbar.") }
        let art = CGImageSourceGetType(q) as String? ?? ""
        if max(b, h) <= 2200, let endung = ["public.jpeg": "jpg", "public.png": "png", "org.webmproject.webp": "webp"][art] { return (daten, endung) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try daten.write(to: tmp)
        guard let klein = Bilddatei.klein(tmp, 2048) else { throw Fehler("Das Bild ist nicht lesbar.") }
        return (try Bilddatei.jpeg(klein), "jpg")
    }

    static func bloecke(_ ids: [String], _ n: Int = 50) -> [[String]] { stride(from: 0, to: ids.count, by: n).map { Array(ids[$0..<min($0 + n, ids.count)]) } }

    /// Nimmt Fotos blockweise heraus und sieht danach im Album nach, was wirklich fehlt. `merke` kommt je Foto in die Sicherung.
    /// Lässt sich nicht nachsehen, bekommen Fotos mit ungewissem Ausgang dort ein „?“ und werden beim Zurückholen mit eingeschlossen.
    static func entferne(_ ids: [String], merke: [String: String], bleibt: String, nimm: ([String]) throws -> Void, inhalt: () throws -> Set<String>) throws -> [Ergebnis] {
        var bestaetigt = Set<String>(), ungewiss = Set<String>(), grund: [String: String] = [:], abbruch: Error?
        bloecke: for block in bloecke(ids) {
            do { try nimm(block); bestaetigt.formUnion(block) } catch let e as Abgelehnt {
                // Ein einzelnes Foto kann den ganzen Block scheitern lassen
                abbruch = abbruch ?? e
                if block.count > 1, e.code != 401 {
                    for i in block {
                        do { try nimm([i]); bestaetigt.insert(i) } catch let e as Abgelehnt { grund[i] = e.code == 404 ? L("gibt es auf dem Server nicht mehr") : L("darf nicht herausgenommen werden") } catch { ungewiss.insert(i); abbruch = error; break bloecke }
                    }
                }
                if bestaetigt.isEmpty { break }
            } catch { ungewiss.formUnion(block); abbruch = error; break }
        }
        if let da = try? inhalt() {
            let r = ids.map { i in Ergebnis(id: i, fehler: !da.contains(i) ? nil : grund[i] ?? (bestaetigt.contains(i) ? bleibt : L("blieb im Album, weil der Vorgang abbrach")), nach: da.contains(i) ? nil : merke[i]) }
            if let abbruch, r.allSatisfy({ $0.fehler != nil }) { throw abbruch }
            return r
        }
        if bestaetigt.isEmpty { throw abbruch ?? Fehler("Der Server antwortet nicht mehr.") }
        return ids.map { i in
            if bestaetigt.contains(i) { return Ergebnis(id: i, nach: merke[i]) }
            if ungewiss.contains(i) { return Ergebnis(id: i, fehler: L("ist vielleicht schon entfernt, bitte das Album neu laden"), nach: "?" + (merke[i] ?? "")) }
            return Ergebnis(id: i, fehler: grund[i] ?? L("blieb im Album, weil die Verbindung abriss"))
        }
    }

    /// Was zurück ins Album soll, samt der Fotos mit ungewissem Ausgang
    static func zurueck(_ s: Sicherung) -> [String] {
        s.entfernt + (s.verschoben ?? [:]).filter { $0.value.hasPrefix("?") }.keys.filter { !s.entfernt.contains($0) }.sorted()
    }
    static func pruefe(offen: Int, da: Int, _ name: String) throws {
        if offen > 0 { throw Fehler("\(anzahl(offen, "Foto kam", "Fotos kamen")) nicht ins Album zurück. Versuche es noch einmal.") }
        if da == 0 { throw Fehler("Diese Fotos gibt es in \(name) nicht mehr. Sie wurden dort inzwischen gelöscht.") }
    }
}
