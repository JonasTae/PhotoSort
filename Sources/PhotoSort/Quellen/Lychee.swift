import CoreGraphics
import Foundation

/// Lychee ab Version 7.1 über die Schnittstelle /api/v2. Erst seit dieser Version kommen Alben und Fotos seitenweise.
/// Fotos können in mehreren Alben liegen. Herausgenommen wird mit Photo::move und from_id, das löst nur die eine Zuordnung.
/// Photo::delete würde Fotos wirklich löschen und wird nie benutzt.
final class Lychee: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "Lychee", symbol: "server.rack", unter: L("Eigene Fotogalerie"),
        text: L("Verbindet sich mit deiner Lychee-Galerie und zeigt deren Alben."), aktion: .album, wo: L("In Lychee"), bleibt: L("In deiner Lychee-Galerie"),
        grenze: L("PhotoSort löscht in Lychee nichts. Liegt ein Foto noch in anderen Alben, bleibt es dort. Liegt es nur in diesem einen Album, findest du es danach unter „Unsortiert“. Alben, die andere mit dir teilen, kannst du nur ansehen. Tag-Alben und intelligente Alben erscheinen hier nicht, weil Lychee sie selbst füllt."),
        vorher: L("Fotos, die nur in diesem Album liegen, findest du danach unter „Unsortiert“. Beim Zurückholen können in neueren Versionen Farbmarkierungen und Sichtungsstatus fehlen."),
        formular: Formular(anleitung: L("Öffne in Lychee dein Profil und klicke dort auf „API-Token …“. Mit „Token zurücksetzen“ entsteht ein neues Token. Kopiere es gleich, denn Lychee zeigt es nur einmal. Ein älteres Token gilt danach nicht mehr."),
            felder: [.init(art: .adresse, name: L("Adresse der Galerie"), beispiel: "https://fotos.example.org"), .init(art: .schluessel, name: L("API-Token"))],
            hinweis: L("Nötig ist Lychee 7.1 oder neuer. Entfernen kannst du Fotos aus Alben, die dir gehören. Dein Benutzer muss dafür Fotos bearbeiten dürfen.")))

    let id = QuellenID.lychee
    let parallel = 4
    /// `bildnetz` kennt das Token nicht: Bilder liegen manchmal bei einem anderen Dienst
    private let netz: Netz, bildnetz: Netz, schluessel: String
    private let bilder = Kasten<[String: Galerie.Bild]>([:]), titel = Kasten<[String: String]>([:])
    private let erneuert = Kasten<[String: Date]>([:])

    init(_ zugang: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) {
        schluessel = zugang.schluessel.replacing(#/^Bearer\s+/#, with: "")
        netz = Netz("Lychee", zugang.url, kopf: ["Authorization": "Bearer \(schluessel)"]); bildnetz = Netz("Lychee", zugang.url)
    }

    /// Lychee verlangt den Inhaltstyp auch bei GET
    private static let kopf = ["Accept": "application/json", "Content-Type": "application/json"]

    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        var z = z
        if let r = z.url.range(of: #"/gallery(/.*)?$"#, options: .regularExpression) { z.url.removeSubrange(r) }        // aus dem Browser kopiert
        z.url = try Galerie.ziel(Netz("Lychee", z.url), "/api/v2/Version", kopf: kopf)
        _ = try Lychee(z, gemerkt: { _ in }).alben()
        return z
    }

    // MARK: Anfragen

    private func ruf(_ methode: String, _ pfad: String, _ daten: [String: Any]? = nil) throws -> Any? {
        do { return try netz.json(methode, "/api/v2" + pfad, daten, kopf: Self.kopf) } catch let e as Netz.Status {
            switch e.code {
            case _ where e.code == 401 || e.code == 400 && e.text.localizedCaseInsensitiveContains("token"):
                throw Galerie.Abgelehnt(code: 401, text: L("Lychee kennt dieses API-Token nicht. Erzeuge in deinem Profil ein neues und trage es hier ein."))
            case 403: throw Galerie.Abgelehnt(code: 403, text: L("Lychee erlaubt das mit diesem Benutzer nicht. Er braucht das Recht, Fotos in diesem Album zu bearbeiten."))
            case 404 where e.text.contains("route") || (try? JSONSerialization.jsonObject(with: e.daten)) == nil: throw Fehler("Unter dieser Adresse antwortet kein Lychee ab Version 7.1. Prüfe die Adresse und die Version.")
            case 400..<500: throw Galerie.Abgelehnt(code: e.code, text: L("Lychee lehnt die Anfrage ab (\(e.code)). \(e.text)"))
            default: throw Fehler("Lychee meldet einen Fehler (\(e.code)). Versuche es später noch einmal.")
            }
        }
    }
    private func objekt(_ pfad: String) throws -> [String: Any] {
        guard let o = try ruf("GET", pfad) as? [String: Any] else { throw Fehler("Unter dieser Adresse antwortet kein Lychee.") }
        return o
    }
    /// Prüft Version und Token und liefert den Benutzernamen
    private func benutzer() throws -> String {
        let v = try objekt("/Version")["version"] as? String ?? ""       // leer, wenn der Server sie verbirgt
        let t = v.split(separator: ".").compactMap { Int($0.prefix { $0.isNumber }) }
        if t.count > 1, (t[0], t[1]) < (7, 1) { throw Fehler("Dein Lychee (Version \(v)) ist zu alt. Nötig ist Version 7.1 oder neuer.") }
        let u = try objekt("/Auth::user")
        guard u["id"] is NSNumber || u["id"] is String else { throw Fehler("Lychee hat das API-Token nicht angenommen. Prüfe das Token. Stimmt es, reicht vielleicht der Webserver die Kopfzeile „Authorization“ nicht an Lychee weiter.") }
        return u["username"] as? String ?? ""
    }

    // MARK: Alben und Fotos

    func alben() throws -> [AlbumInfo] {
        let ich = try benutzer(), wurzel = try objekt("/Albums")
        func liste(_ k: String) -> [[String: Any]] { wurzel[k] as? [[String: Any]] ?? [] }
        guard wurzel["albums"] is [Any] else { throw Fehler("Unter dieser Adresse antwortet kein Lychee ab Version 7.1. Prüfe die Adresse und die Version.") }
        typealias Knoten = (a: [String: Any], pfad: String, geteilt: Bool)
        var r: [String: AlbumInfo] = [:]
        // Angeheftete Alben zuletzt: Liegen sie in einem anderen Album, ist ihr voller Name dann schon bekannt
        for wurzeln in [liste("albums").map { ($0, "", false) } + liste("shared_albums").map { ($0, "", true) }, liste("pinned_albums").map { ($0, "", false) }] as [[Knoten]] {
            var ebene = wurzeln
            while !ebene.isEmpty {
                var tiefer: [Knoten] = []
                for (a, pfad, geteilt) in ebene {
                    guard let aid = a["id"] as? String, Kennung.gueltig(aid), r[aid] == nil, a["is_tag_album"] as? Bool != true, a["is_person_album"] as? Bool != true, a["is_locked"] as? Bool != true else { continue }
                    let name = pfad + (a["title"] as? String ?? "?"), recht = a["rights"] as? [String: Any] ?? [:], bild = a["thumb"] as? [String: Any]
                    // Nur wer das Album besitzt, darf Fotos sicher wieder zurücklegen. Übertragen dürfen es genau Besitzer und Administratoren.
                    let meins = recht["can_transfer"] as? Bool == true || (!ich.isEmpty && a["owner"] as? String == ich)
                    if let t = bild?["id"] as? String, let u = (bild?["thumb2x"] ?? bild?["thumb"]) as? String ?? bild?["thumb"] as? String { titel.aendere { $0[t] = u } }
                    r[aid] = AlbumInfo(id: Kennung.album(.lychee, netz.basis, aid), quelle: .lychee, name: name, anzahl: (a["num_photos"] as? NSNumber)?.intValue ?? 0, titelbild: bild?["id"] as? String,
                                       geteilt: geteilt, aenderbar: meins && recht["can_edit"] as? Bool == true && recht["can_move_content"] as? Bool != false)
                    if a["has_subalbum"] as? Bool == true { tiefer += try unteralben(aid).map { ($0, name + " / ", geteilt) } }
                }
                ebene = tiefer
            }
        }
        return r.values.filter { $0.anzahl > 0 }
    }
    private func unteralben(_ aid: String) throws -> [[String: Any]] {
        var r: [[String: Any]] = [], seite = 1
        while true {
            let a: [String: Any]
            // Mit Passwort gesperrte Alben bleiben außen vor
            do { a = try objekt("/Album::albums?album_id=\(aid)&page=\(seite)") } catch let e as Galerie.Abgelehnt where e.code == 403 { return r }
            r += a["data"] as? [[String: Any]] ?? []
            if seite >= (a["last_page"] as? NSNumber)?.intValue ?? 1 { return r }
            seite += 1
        }
    }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let t = album.titelbild, let u = titel.wert[t] else { throw Fehler("Kein Titelbild.") }
        return try Immich.bild(lade(u).daten)
    }

    /// Alle Einträge eines Albums. Bei gleichen Werten in der Sortierung kann ein Foto auf zwei Seiten stehen und ein anderes fehlen, dann hilft ein zweiter Durchgang.
    private func inhalt(_ aid: String, _ melde: (Int, Int) throws -> Void = { _, _ in }) throws -> [String: [String: Any]] {
        var r: [String: [String: Any]] = [:]
        for _ in 0..<4 {
            var seite = 1, gesamt = 0
            while true {
                // Der letzte Wert verhindert eine Antwort aus einem Zwischenspeicher
                let a = try objekt("/Album::photos?album_id=\(aid)&page=\(seite)&t=\(UUID().uuidString)")
                guard let liste = a["photos"] as? [[String: Any]] else { throw Fehler("Lychee hat keine Fotoliste geliefert.") }
                for f in liste { if let i = f["id"] as? String { r[i] = f } }
                gesamt = (a["total"] as? NSNumber)?.intValue ?? r.count
                try melde(min(r.count, gesamt), gesamt)
                if seite >= (a["last_page"] as? NSNumber)?.intValue ?? 1 { break }
                seite += 1
            }
            if r.count >= gesamt { return r }
        }
        throw Fehler("Lychee liefert die Fotos dieses Albums nicht vollständig. Versuche es noch einmal.")
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        _ = try benutzer()
        return try merke(inhalt(Kennung.imServer(album.id)) { try melde(L("Fotos werden aufgelistet"), $0, $1) }).sorted { $0.id < $1.id }
    }
    @discardableResult private func merke(_ inhalt: [String: [String: Any]]) -> [Foto] {
        inhalt.compactMap { i, f in
            let typ = (f["mime_type"] ?? f["type"]) as? String ?? "", vorab = f["precomputed"] as? [String: Any]
            guard Kennung.gueltig(i), typ.hasPrefix("image/"), vorab?["is_video"] as? Bool != true else { return nil }
            let g = f["size_variants"] as? [String: Any] ?? [:]
            func groesse(_ k: String) -> (url: String?, breite: Int, hoehe: Int)? {
                guard let v = g[k] as? [String: Any], let b = (v["width"] as? NSNumber)?.intValue, let h = (v["height"] as? NSNumber)?.intValue, b > 0, h > 0 else { return nil }
                return (v["url"] as? String, b, h)
            }
            let o = groesse("original")
            let b = Galerie.Bild(original: o?.url, breite: o?.breite, hoehe: o?.hoehe, groessen: ["medium2x", "medium", "small2x", "small"].compactMap { k in groesse(k).flatMap { v in v.url.map { ($0, v.breite, v.hoehe) } } })
            bilder.aendere { $0[i] = b }
            // Ortszeit der Aufnahme mit Zone, etwa 2024-05-01T12:00:03+02:00
            let z = String((f["taken_at"] as? String ?? "").prefix(19))
            return Foto(id: i, name: f["title"] as? String ?? "", zeit: Zeit.lies(z) == nil ? "" : z, breite: b.breite, hoehe: b.hoehe, bytes: nil)
        }
    }

    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        func hole() throws -> (Data, endung: String) {
            try Galerie.erstes(bilder.wert[foto.id]?.adressen ?? []) { try Galerie.vorschau(lade($0).daten) }
        }
        do { return try hole() } catch {
            // Bildadressen können nach kurzer Zeit ablaufen
            guard try erneuere(album) else { throw error }
            return try hole()
        }
    }
    /// Holt frische Bildadressen, höchstens einmal je Minute. false: nichts Neues zu erwarten
    private func erneuere(_ album: String) throws -> Bool {
        let beginn = Date.now
        return try erneuert.aendere { e in
            if let d = e[album], d > beginn { return true }          // ein anderer Faden war gerade schneller
            if let d = e[album], beginn.timeIntervalSince(d) < 60 { return false }
            merke(try inhalt(Kennung.imServer(album))); e[album] = .now
            return true
        }
    }
    private func lade(_ adresse: String) throws -> Netz.Antwort {
        guard let hier = URL(string: netz.basis), let u = URL(string: adresse, relativeTo: hier)?.absoluteURL else { throw Fehler("Lychee nennt keine gültige Bildadresse.") }
        // Das Token geht nur an den eigenen Server
        let eigen = (u.scheme, u.host, u.port) == (hier.scheme, hier.host, hier.port)
        return try (eigen ? netz : bildnetz).hole("GET", u.absoluteString, zeit: 120)
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von Lychee. „Album neu laden“ versucht es noch einmal.")
    }

    // MARK: Entfernen und Zurückholen

    private static let stern = "stern"

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let aid = Kennung.imServer(album)
        _ = try benutzer()
        // Neuere Versionen merken sich Favoriten je Album, sie gingen mit der Zuordnung verloren
        let markiert = try inhalt(aid).filter { $0.value["is_highlighted"] as? Bool == true }.mapValues { _ in Self.stern }
        return try Galerie.entferne(fotos.map(\.id), merke: markiert, bleibt: L("blieb im Album, obwohl Lychee keinen Fehler gemeldet hat"),
                                    nimm: { _ = try ruf("POST", "/Photo::move", ["photo_ids": $0, "album_id": NSNull(), "from_id": aid]) }, inhalt: { Set(try inhalt(aid).keys) })
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let aid = Kennung.imServer(s.album_id), ids = Galerie.zurueck(s)
        _ = try benutzer()
        let vorher: [String: [String: Any]]
        do { vorher = try inhalt(aid) } catch let e as Galerie.Abgelehnt where e.code == 404 { throw Fehler("Dieses Album gibt es in Lychee nicht mehr.") }
        var geloescht = Set<String>()
        func lege(_ block: [String]) throws { _ = try ruf("POST", "/Photo::move", ["photo_ids": block, "album_id": aid, "from_id": NSNull()]) }
        for block in Galerie.bloecke(ids.filter { vorher[$0] == nil }) {
            do { try lege(block) } catch let e as Galerie.Abgelehnt where e.code == 404 {
                // Mindestens ein Foto wurde inzwischen gelöscht
                for i in block { do { try lege([i]) } catch let e as Galerie.Abgelehnt where e.code == 404 { geloescht.insert(i) } }
            }
        }
        let danach = try inhalt(aid), da = ids.filter { danach[$0] != nil }
        try Galerie.pruefe(offen: ids.count { danach[$0] == nil && !geloescht.contains($0) }, da: da.count, "Lychee")
        // Die Fotos sind zurück, ein fehlender Favorit soll das nicht scheitern lassen
        let ohne = da.filter { s.verschoben?[$0]?.hasSuffix(Self.stern) == true && danach[$0]?["is_highlighted"] as? Bool == false }
        for block in Galerie.bloecke(ohne) { _ = try? ruf("POST", "/Photo::highlight", ["photo_ids": block, "album_id": aid, "is_highlighted": true]) }
        return da.count
    }
}
