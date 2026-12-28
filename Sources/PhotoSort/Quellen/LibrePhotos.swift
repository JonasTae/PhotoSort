import CoreGraphics
import Foundation
import ImageIO

/// LibrePhotos ab 1.0. Gespeichert wird nie das Passwort, sondern das Refresh-Token der Anmeldung.
final class LibrePhotos: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "LibrePhotos", symbol: "server.rack", unter: L("Eigener Fotoserver"),
        text: L("Verbindet sich mit deinem LibrePhotos-Server und zeigt die Alben, die du dort selbst angelegt hast."),
        aktion: .album, wo: L("In LibrePhotos"), bleibt: L("In deiner LibrePhotos-Bibliothek"),
        grenze: L("Automatische Alben, Orte und Personen erscheinen hier nicht. Fotos, die andere zu deinem Album beigetragen haben, bleiben unberührt und werden nicht gezeigt. In einem geteilten Album löscht LibrePhotos die Kommentare und Herzen zu einem Foto, wenn es das Album verlässt."),
        vorher: L("Ist das Album geteilt, löscht LibrePhotos dabei die Kommentare und Herzen dieser Fotos."),
        formular: Formular(anleitung: L("Nimm die Adresse, unter der du LibrePhotos im Browser öffnest, und melde dich mit demselben Benutzernamen und Passwort an wie dort."),
            felder: [.init(art: .adresse, name: L("Serveradresse"), beispiel: "http://192.168.178.50:3000"), .init(art: .nutzer, name: L("Benutzername")), .init(art: .schluessel, name: L("Passwort"))],
            hinweis: L("Dein Passwort wird nicht gespeichert, nur die Anmeldung. Ab LibrePhotos 1.9 verlängert sie sich, solange du PhotoSort mindestens einmal im Monat benutzt. Bei älteren Versionen musst du dich nach 7 bis 30 Tagen neu anmelden.")))

    let id = QuellenID.librephotos
    let parallel = 4
    private let netz: Netz
    private let gemerkt: @Sendable (Zugang) -> Void
    // Alles hier drunter nur mit `schloss` anfassen
    private let schloss = NSLock()
    private var zugang: Zugang
    private var zugriff: (token: String, bis: Date)?
    private var abgelaufen = false

    init(_ zugang: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) {
        self.zugang = zugang; self.gemerkt = gemerkt
        netz = Netz("LibrePhotos", zugang.url)
    }

    // MARK: Anmelden

    private static let neuAnmelden = L("Deine Anmeldung bei LibrePhotos ist abgelaufen. Melde dich neu an: Öffne „Zugang“ und gib dein Passwort ein.")

    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        // Bleibt das Passwortfeld leer, kommt hier das gespeicherte Refresh-Token an
        var neu = z
        if inhalt(z.schluessel)?["token_type"] as? String != "refresh" { neu.schluessel = try token(z) }
        let fertig = Kasten(neu)
        _ = try LibrePhotos(neu, gemerkt: { n in fertig.aendere { $0 = n } }).alben()
        return fertig.wert
    }

    /// Passwort gegen ein Refresh-Token tauschen. Ältere Versionen übergehen die beiden Wünsche (`remember_me` ab 1.5, `renewable` ab 1.9).
    private static func token(_ z: Zugang) throws -> String {
        do {
            let r = try Netz("LibrePhotos", z.url).json("POST", "/api/auth/token/obtain/", ["username": z.nutzer, "password": z.schluessel, "remember_me": true, "renewable": true]) as? [String: Any]
            guard let t = r?["refresh"] as? String, !t.isEmpty else { throw Fehler("Unter dieser Adresse antwortet kein LibrePhotos.") }
            return t
        } catch let e as Netz.Status {
            switch e.code {
            case 400, 401, 403: throw Fehler("LibrePhotos lehnt die Anmeldung ab. Prüfe Benutzername und Passwort.")
            case 429: throw Fehler("Zu viele Versuche. Warte eine Minute und versuche es dann noch einmal.")
            case 404, 405: throw Fehler("Unter dieser Adresse antwortet kein LibrePhotos. Prüfe die Adresse, auch ob sie mit https beginnen muss.")
            default: throw e
            }
        }
    }

    /// Der lesbare Teil eines JWT
    private static func inhalt(_ jwt: String) -> [String: Any]? {
        let t = jwt.split(separator: ".", omittingEmptySubsequences: false); guard t.count == 3 else { return nil }
        var b = t[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }

    /// Zugangstoken gelten nur 5 Minuten. `statt` ist eines, das der Server gerade abgelehnt hat. Es erneuert immer nur ein Faden, die anderen warten.
    private func token(statt: String? = nil) throws -> String {
        schloss.lock(); defer { schloss.unlock() }
        if let z = zugriff, z.token != statt, z.bis > .now { return z.token }
        if abgelaufen { throw Fehler(fertig: Self.neuAnmelden) }
        let i = Self.inhalt(zugang.schluessel) ?? [:]
        // Ab 1.9 lässt sich die Anmeldung verlängern. Einmal am Tag genügt, denn das alte Token gilt danach nicht mehr.
        let verlaengern = i["renewable"] as? Bool == true && Date.now.timeIntervalSince1970 - ((i["iat"] as? NSNumber)?.doubleValue ?? 0) > 86400
        var o: [String: Any] = ["refresh": zugang.schluessel]
        if verlaengern { o["rotate"] = true }
        func frage() throws -> [String: Any]? { try netz.json("POST", "/api/auth/token/refresh/", o) as? [String: Any] }
        let r: [String: Any]?
        do {
            // Ging die Antwort aufs Verlängern verloren, liefert der Server sie eine Minute lang noch einmal
            do { r = try frage() } catch let e as Fehler { if !verlaengern { throw e }; r = try frage() }
        } catch let e as Netz.Status {
            if e.code == 401 || e.code == 400 { abgelaufen = true; throw Fehler(fertig: Self.neuAnmelden) }
            if e.code == 429 { throw Fehler("LibrePhotos bremst gerade. Warte eine Minute und versuche es dann noch einmal.") }
            throw e
        }
        guard let t = r?["access"] as? String else { throw Fehler("Unter dieser Adresse antwortet kein LibrePhotos.") }
        if let n = r?["refresh"] as? String, !n.isEmpty, n != zugang.schluessel { zugang.schluessel = n; gemerkt(zugang) }
        // Laufzeit aus dem Token statt der Ablaufzeit, weil die Uhr des Servers anders gehen kann
        let a = Self.inhalt(t) ?? [:], dauer = ((a["exp"] as? NSNumber)?.doubleValue ?? 300) - ((a["iat"] as? NSNumber)?.doubleValue ?? 0)
        zugriff = (t, .now + ((5...86400).contains(dauer) ? dauer : 300) * 0.8)
        return t
    }

    private func mitToken<T>(_ f: ([String: String]) throws -> T, medien: Bool = false) throws -> T {
        // Bilder gibt es vor Version 1.2 nur mit dem Cookie, sonst gilt überall die Kopfzeile
        func kopf(_ t: String) -> [String: String] { medien ? ["Authorization": "Bearer \(t)", "Cookie": "jwt=\(t)"] : ["Authorization": "Bearer \(t)"] }
        let t = try token()
        do { return try f(kopf(t)) }
        catch let e as Netz.Status where e.code == 401 || (medien && e.code == 403) { return try f(kopf(token(statt: t))) }
    }
    private func json(_ methode: String, _ pfad: String, _ daten: Any? = nil) throws -> Any? {
        do { return try mitToken { try netz.json(methode, pfad, daten, kopf: $0) } }
        catch let e as Netz.Status where e.code == 401 { throw Fehler(fertig: Self.neuAnmelden) }
    }
    private func bild(_ ordner: String, _ name: String) throws -> Netz.Antwort {
        try mitToken({ try netz.hole("GET", "/media/\(ordner)/\(Netz.kodiert(name))", kopf: $0, zeit: 120) }, medien: true)
    }

    // MARK: Alben

    func alben() throws -> [AlbumInfo] {
        var r: [AlbumInfo] = [], seite = 1
        while true {
            // Die Seiten selbst zählen: Hinter einem Proxy zeigt „next“ manchmal auf eine Adresse, die von hier nicht erreichbar ist
            let o: [String: Any]
            do { o = try json("GET", "/api/albums/user/list/?page=\(seite)&page_size=1000") as? [String: Any] ?? [:] }
            catch let e as Netz.Status where e.code == 404 { throw Fehler("Unter dieser Adresse antwortet kein LibrePhotos.") }
            guard let liste = o["results"] as? [[String: Any]] else { throw Fehler("Unter dieser Adresse antwortet kein LibrePhotos.") }
            for a in liste {
                guard let id = Self.zahl(a["id"]) else { continue }
                let anzahl = Self.zahl(a["photo_count"]) ?? 0
                r.append(AlbumInfo(id: Kennung.album(.librephotos, netz.basis, String(id)), quelle: .librephotos, name: a["title"] as? String ?? "?", anzahl: anzahl,
                                   titelbild: (a["cover_photo"] as? [String: Any])?["image_hash"] as? String, geaendert: a["created_on"] as? String,
                                   geteilt: !(a["shared_to"] as? [Any] ?? []).isEmpty || a["public"] as? Bool == true,
                                   aenderbar: a["locked"] as? Bool != true))
            }
            guard o["next"] is String, !liste.isEmpty else { return r }
            seite += 1
        }
    }
    private static func zahl(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap(Int.init) }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let h = album.titelbild else { throw Fehler("Kein Titelbild.") }
        // Bei Videos ist das Quadrat ein Filmchen, das große Vorschaubild aber immer ein Bild
        if let b = try? Immich.bild(bild("square_thumbnails", h).daten) { return b }
        return try Immich.bild(bild("thumbnails_big", h).daten)
    }

    /// Ein Eintrag aus einem Album. `hash` benennt den Inhalt und wird zum Entfernen und für Bilder gebraucht, `id` zum Zurückholen.
    private struct Eintrag { var id: String, hash: String, zeit: String, bytes: Int?, seiten: Double?, video: Bool, weg: Bool, eigenes: Bool }

    private func inhalt(_ album: String) throws -> [Eintrag] {
        let a: [String: Any]
        do { a = try json("GET", "/api/albums/user/\(Kennung.imServer(album))/") as? [String: Any] ?? [:] }
        catch let e as Netz.Status where e.code == 404 { throw Fehler("Dieses Album gibt es in LibrePhotos nicht mehr.") }
        guard let gruppen = a["grouped_photos"] as? [[String: Any]] else { throw Fehler("LibrePhotos liefert den Inhalt des Albums nicht. Ist der Server vielleicht zu alt? Nötig ist Version 1.0.") }
        let ich = Self.zahl((a["owner"] as? [String: Any])?["id"])
        return gruppen.flatMap { $0["items"] as? [[String: Any]] ?? [] }.compactMap { p in
            guard let hash = p["image_hash"] as? String ?? p["url"] as? String, Kennung.gueltig(hash), let id = p["id"] as? String, Kennung.gueltig(id) else { return nil }
            // Die Uhrzeit am Ort der Aufnahme, von LibrePhotos nur zum Schein mit UTC versehen
            let d = p["date"] as? String ?? "", von = Self.zahl((p["owner"] as? [String: Any])?["id"])
            return Eintrag(id: id, hash: hash, zeit: d.count >= 19 ? String(d.prefix(19)) : "", bytes: Self.zahl(p["size"]).flatMap { $0 > 0 ? $0 : nil }, seiten: (p["aspectRatio"] as? NSNumber)?.doubleValue,
                           video: p["type"] as? String == "video", weg: p["in_trashcan"] as? Bool == true || p["removed"] as? Bool == true, eigenes: von == nil || ich == nil || von == ich)
        }
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let liste = try inhalt(album.id).filter { !$0.video && !$0.weg && $0.eigenes }
        try melde(L("Fotos werden aufgelistet"), liste.count, liste.count)
        // Dateiname und Auflösung stehen nur beim einzelnen Foto
        let neu = liste.filter { e in !(alt[e.id].map { !$0.name.isEmpty && $0.breite != nil && $0.pfad == e.hash } ?? false) }
        let da = Kasten<[String: Foto]>([:]), abbruch = Kasten<Error?>(nil), abgelehnt = Kasten<Error?>(nil)
        // In Schüben, damit `melde` nur in diesem Faden läuft und nicht aus der Hand gegeben werden muss
        for i in stride(from: 0, to: neu.count, by: 24) {
            PhotoSort.parallel(Array(neu[i..<min(i + 24, neu.count)]), 6) { e in
                if abbruch.wert != nil { return }
                // Meldet der Server für ein einzelnes Foto einen Fehler, bleibt es weg: Ohne Namen ließe es sich nicht schützen
                do { if let f = try self.einzeln(e) { da.aendere { $0[e.id] = f } } }
                catch let x as Netz.Status { abgelehnt.aendere { $0 = x } }
                catch { abbruch.aendere { $0 = $0 ?? error } }
            }
            if let e = abbruch.wert ?? (da.wert.isEmpty ? abgelehnt.wert : nil) { throw e }
            try melde(L("Angaben zu den Fotos werden gelesen"), min(i + 24, neu.count), neu.count)
        }
        return liste.compactMap { e in
            guard var f = da.wert[e.id] ?? alt[e.id] else { return nil }
            f.zeit = e.zeit; f.pfad = e.hash; f.bytes = e.bytes ?? f.bytes
            // Manche Versionen nennen die Maße der Datei, nicht die des aufrechten Bildes. Das Seitenverhältnis stimmt immer.
            if let s = e.seiten, let b = f.breite, let h = f.hoehe, b != h, s != 1, (b > h) != (s > 1) { (f.breite, f.hoehe) = (h, b) }
            return f
        }
    }
    private func einzeln(_ e: Eintrag) throws -> Foto? {
        guard let o = try json("GET", "/api/photos/\(e.id)/") as? [String: Any], o["hidden"] as? Bool != true, o["in_trashcan"] as? Bool != true else { return nil }
        // Zu einem Foto können mehrere Dateien gehören, etwa RAW und JPEG. Der Server läuft vielleicht unter Windows.
        let namen = (o["image_path"] as? [String] ?? []).compactMap { $0.split { $0 == "/" || $0 == "\\" }.last.map(String.init) }
        guard let name = namen.first(where: { !$0.lowercased().hasSuffix(".xmp") }) ?? namen.first else { return nil }
        func gut(_ v: Any?) -> Int? { Self.zahl(v).flatMap { $0 > 0 ? $0 : nil } }
        return Foto(id: e.id, name: name, zeit: e.zeit, breite: gut(o["width"]), hoehe: gut(o["height"]), bytes: gut(o["size"]))
    }

    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        let name = foto.pfad ?? foto.id
        do {
            let a = try bild("thumbnails_big", name)
            if CGImageSourceCreateWithData(a.daten as CFData, nil).map(CGImageSourceGetCount) ?? 0 > 0 { return (a.daten, Netz.endung(a.typ)) }
        } catch let e as Netz.Status where e.code == 404 {}
        // Noch kein Vorschaubild auf dem Server: das Original holen und verkleinern
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try bild("photos", name).daten.write(to: tmp)
        guard let b = Bilddatei.klein(tmp, 2048) else { throw Fehler("Das Bild ist nicht lesbar.") }
        return (try Bilddatei.jpeg(b), "jpg")
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von LibrePhotos. „Album neu laden“ versucht es noch einmal.")
    }

    // MARK: Ändern. Beides verknüpft nur Fotos mit dem Album. Der Titel ändert sich nicht, weil er nicht mitgeschickt wird.

    private func aendere(_ album: String, _ was: [String: Any]) throws {
        do { _ = try json("PATCH", "/api/albums/user/edit/\(Kennung.imServer(album))/", was) }
        catch let e as Netz.Status {
            if e.code == 400, String(decoding: e.daten, as: UTF8.self).contains("locked") { throw Fehler("Dieses Album ist in LibrePhotos gesperrt. Entsperre es dort und versuche es noch einmal.") }
            if e.code == 404 { throw Fehler("Dieses Album gibt es in LibrePhotos nicht mehr.") }
            throw e
        }
    }

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let vorher = try inhalt(album), da = Dictionary(vorher.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let gewollt = Set(fotos.map(\.id)), bleiben = Set(vorher.filter { !gewollt.contains($0.id) }.map(\.hash))
        var fehler: [String: String] = [:], raus: [String: String] = [:]
        for f in fotos {
            guard let e = da[f.id] else { continue }                                       // ist schon nicht mehr drin
            if !e.eigenes { fehler[f.id] = L("gehört jemand anderem") }                        // ließe sich nicht zurückholen
            else if bleiben.contains(e.hash) { fehler[f.id] = L("ist doppelt im Album") }      // LibrePhotos nähme auch das andere heraus
            else { raus[f.id] = e.hash }
        }
        if !raus.isEmpty {
            // Erst nachsehen, dann urteilen: Auch nach einem Fehler kann die Änderung angekommen sein
            var problem: Error?
            do { try aendere(album, ["removedPhotos": raus.values.sorted()]) } catch { problem = error }
            if let nachher = try? Set(inhalt(album).map(\.id)) {
                let noch = raus.keys.filter(nachher.contains)
                if let problem, noch.count == raus.count { throw problem }
                for i in noch { fehler[i] = L("ist noch im Album") }
            } else if let problem { throw problem }
        }
        return fotos.map { Ergebnis(id: $0.id, fehler: fehler[$0.id]) }
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        do { try aendere(s.album_id, ["photos": s.entfernt]) }
        catch let e as Netz.Status where e.code == 400 && s.entfernt.count > 1 {
            // Gibt es ein Foto nicht mehr, lehnt LibrePhotos alle ab. Dann einzeln.
            var fehlt = 0
            for i in s.entfernt { do { try aendere(s.album_id, ["photos": [i]]) } catch let e as Netz.Status where e.code == 400 { fehlt += 1 } }
            if fehlt > 0 { throw Fehler("\(anzahl(fehlt, "Foto gibt", "Fotos gibt")) es in LibrePhotos nicht mehr. Die übrigen \(s.entfernt.count - fehlt) sind wieder im Album.") }
        } catch let e as Netz.Status where e.code == 400 { throw Fehler("Dieses Foto gibt es in LibrePhotos nicht mehr.") }
        return s.entfernt.count
    }
}
