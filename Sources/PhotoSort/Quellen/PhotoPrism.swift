import CoreGraphics
import Foundation

final class PhotoPrism: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "PhotoPrism", symbol: "server.rack", unter: L("Eigener Fotoserver"),
        text: L("Verbindet sich mit deinem PhotoPrism-Server und zeigt die Alben, die du dort selbst angelegt hast."), aktion: .album, wo: L("In PhotoPrism"), bleibt: L("In deiner PhotoPrism-Bibliothek"),
        grenze: L("Alben, die PhotoPrism über einen Suchfilter füllt, kannst du nur ansehen."),
        drehen: L("PhotoPrism ändert in der Originaldatei nur die Angabe, wie herum das Foto gehört. Die Bilddaten bleiben gleich, und du kannst es jederzeit zurückdrehen. Das geht nur bei JPEG-Fotos, nicht bei RAW, HEIC und Live Photos. In PhotoPrism muss das Bearbeiten erlaubt sein, und der Nur-Lese-Modus muss aus sein."),
        formular: Formular(anleitung: L("Du brauchst ein App-Passwort. Öffne PhotoPrism im Browser und geh zu „Einstellungen“, „Konto“, „Apps und Geräte“, „Hinzufügen“. Gib als Namen „PhotoSort“ ein, wähle die Berechtigung „Voller Zugriff“ und klick auf „Generieren“. PhotoPrism zeigt das App-Passwort nur dieses eine Mal. Kopier es deshalb gleich hierher."),
            felder: [.init(art: .adresse, name: L("Serveradresse"), beispiel: "http://192.168.178.50:2342"), .init(art: .schluessel, name: L("App-Passwort"), beispiel: "abc123-def456-ghi789-jkl012")],
            hinweis: L("Dein normales Passwort funktioniert hier nicht. Das App-Passwort geht auch, wenn du dich sonst in zwei Schritten anmeldest. Dein Konto muss Alben ändern dürfen. PhotoPrism muss mindestens vom April 2024 sein. Läuft dein PhotoPrism ganz ohne Anmeldung, gib als App-Passwort irgendein Wort ein.")),
        weitere: [.archiv: L("Archivierte Fotos verschwinden aus der Suche und aus allen Alben. In PhotoPrism findest du sie unter „Archiv“. Über das Menü „Album“ holst du sie in dieses Album zurück, in andere Alben nicht.")])

    let id = QuellenID.photoprism
    let parallel = 4
    private let url: String
    private let netz: Netz
    private let marke = Kasten<String?>(nil)        // Vorschau-Token: Es steht in jeder Antwort und gehört in die Adresse der Vorschaubilder
    private static let fremd = L("Unter dieser Adresse antwortet kein PhotoPrism.")

    init(_ z: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) {
        url = z.url
        netz = Netz("PhotoPrism", z.url, kopf: ["X-Auth-Token": z.schluessel])
    }

    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        var z = z
        // Aus dem Browser kopiert endet die Adresse oft auf /library/login oder /library/albums
        z.url.replace(#/\/library(\/.*)?$/#, with: "")
        _ = try Self(z, gemerkt: { _ in }).alben()
        return z
    }

    /// Eine Absage des Servers
    private struct Ablehnung: LocalizedError {
        var code: Int, text: String
        var errorDescription: String? {
            switch code {
            case 401: L("PhotoPrism lehnt das App-Passwort ab. Vielleicht ist es abgelaufen, oder es fehlt ein Zeichen. Dein normales Passwort geht hier nicht. Leg in PhotoPrism ein neues App-Passwort an.")
            case 403: L("PhotoPrism erlaubt das nicht. Das App-Passwort braucht die Berechtigung „Voller Zugriff“, und dein Konto muss Alben ändern dürfen.")
            case 404: L("Unter dieser Adresse antwortet kein PhotoPrism, oder das Album gibt es dort nicht mehr.")
            case 429: L("PhotoPrism nimmt nach zu vielen Fehlversuchen gerade nichts an. Warte ein paar Minuten und versuch es noch einmal.")
            default: L("PhotoPrism meldet einen Fehler (\(code)). \(text)")
            }
        }
    }

    // MARK: Anfragen

    private func frage(_ methode: String, _ pfad: String, _ daten: [String: Any]? = nil, zeit: Double? = nil) throws -> (Any, HTTPURLResponse) {
        do {
            let a = try netz.hole(methode, "/api/v1" + pfad, kopf: ["Accept": "application/json"], daten: daten.map { try JSONSerialization.data(withJSONObject: $0) },
                                  typ: daten == nil ? nil : "application/json", zeit: zeit)
            guard let o = try? JSONSerialization.jsonObject(with: a.daten) else { throw Fehler(fertig: Self.fremd) }
            if let t = a.http.value(forHTTPHeaderField: "X-Preview-Token"), !t.isEmpty { marke.aendere { $0 = t } }
            return (o, a.http)
        } catch let e as Netz.Status { throw Ablehnung(code: e.code, text: e.text) }
    }

    /// Holt ein Bild. `pfad` bekommt das Vorschau-Token.
    private func bild(_ pfad: (String) -> String) throws -> (Data, typ: String) {
        for versuch in 1...2 {
            if versuch == 2 || marke.wert == nil { marke.aendere { $0 = nil }; _ = try frage("GET", "/albums?type=album&count=1") }
            let t = marke.wert ?? "public"          // ohne Anmeldung gibt es kein Token, und PhotoPrism prüft keines
            do {
                let a = try netz.hole("GET", "/api/v1" + pfad(Netz.kodiert(t)), zeit: 120)
                // Fehlt ein Bild, schickt PhotoPrism stattdessen ein Symbol als SVG und meldet trotzdem Erfolg
                guard a.typ.hasPrefix("image/"), !a.typ.contains("svg") else { throw Fehler("PhotoPrism hat davon kein Vorschaubild.") }
                return (a.daten, a.typ)
            } catch let e as Netz.Status {
                if e.code == 403, versuch == 1 { continue }         // das Token kann sich geändert haben
                throw Ablehnung(code: e.code, text: e.text)
            }
        }
        throw Fehler("PhotoPrism hat davon kein Vorschaubild.")
    }

    // MARK: Alben und Fotos

    func alben() throws -> [AlbumInfo] {
        var r: [String: AlbumInfo] = [:], ab = 0
        while true {
            let (o, h) = try frage("GET", "/albums?type=album&count=500&offset=\(ab)")
            guard let liste = o as? [[String: Any]] else { throw Fehler(fertig: Self.fremd) }
            for a in liste {
                guard let uid = a["UID"] as? String, Kennung.gueltig(uid), a["Type"] as? String == "album" else { continue }
                let id = Kennung.album(.photoprism, url, uid), titelbild = a["Thumb"] as? String ?? ""
                r[id] = AlbumInfo(id: id, quelle: .photoprism, name: a["Title"] as? String ?? "?", anzahl: a["PhotoCount"] as? Int ?? 0,
                                  titelbild: titelbild.isEmpty ? uid : titelbild, geaendert: a["UpdatedAt"] as? String, geteilt: a["LinkCount"] as? Int ?? 0 > 0,
                                  aenderbar: (a["Filter"] as? String ?? "").isEmpty)
            }
            ab += liste.count
            if liste.isEmpty || liste.count < Self.kopf(h, "X-Limit") ?? 500 { return Array(r.values) }
        }
    }
    private static func kopf(_ h: HTTPURLResponse, _ feld: String) -> Int? { h.value(forHTTPHeaderField: feld).flatMap { Int($0) } }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        let uid = Kennung.imServer(album.id), v = album.titelbild ?? uid
        // Ein selbst gewähltes Titelbild gibt es nur über seinen Hash, sonst sucht PhotoPrism eins aus
        return try Immich.bild(bild { v == uid ? "/albums/\(uid)/t/\($0)/tile_500" : "/t/\(Netz.kodiert(v))/\($0)/tile_500" }.0)
    }

    /// Alle Einträge eines Albums, jedes Foto einmal. Gezählt und geblättert wird in Dateien, nicht in Fotos.
    private func inhalt(_ uid: String, _ stand: (Int) throws -> Void = { _ in }) throws -> [[String: Any]] {
        var r: [[String: Any]] = [], schon = Set<String>(), ab = 0
        while true {
            let (o, h) = try frage("GET", "/photos?s=\(uid)&merged=true&order=added&count=1000&offset=\(ab)", zeit: 120)
            guard let liste = o as? [[String: Any]] else { throw Fehler(fertig: Self.fremd) }
            // Trennt eine Seite die Dateien eines Fotos, kommt es zweimal. Der erste Eintrag hat die Hauptdatei.
            for p in liste { if let id = p["UID"] as? String, schon.insert(id).inserted { r.append(p) } }
            let n = Self.kopf(h, "X-Count") ?? liste.reduce(0) { $0 + max(1, ($1["Files"] as? [Any])?.count ?? 1) }
            ab += n
            try stand(r.count)
            if n == 0 || n < Self.kopf(h, "X-Limit") ?? 1000 { return r }
        }
    }

    private static func eintrag(_ p: [String: Any]) -> Foto? {
        guard let id = p["UID"] as? String, Kennung.gueltig(id), ["image", "raw", "live"].contains(p["Type"] as? String), !(p["DeletedAt"] is String),
              p["Quality"] as? Int ?? 0 >= 0 else { return nil }          // -1: kaputt oder verschwunden
        func text(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func zahl(_ v: Any?) -> Int? { (v as? Int).flatMap { $0 > 0 ? $0 : nil } }
        let dateien = p["Files"] as? [[String: Any]] ?? []
        // Die Hauptdatei zeigt PhotoPrism an. Bei RAW und HEIC ist sie ein erzeugtes JPEG, dann kommen Name und Größe vom Original.
        let haupt = dateien.first { $0["Primary"] as? Bool == true } ?? p
        let original = haupt["Root"] as? String == "/" ? haupt : dateien.first { $0["Root"] as? String == "/" && $0["Video"] as? Bool != true } ?? haupt
        let pfad = text(original["Name"]) ?? text(p["FileName"]) ?? "", frueher = text(original["OriginalName"]) ?? ""
        let name = ((frueher as NSString).pathExtension.isEmpty ? pfad : frueher) as NSString
        // Die Ortszeit der Aufnahme, an die PhotoPrism fälschlich ein Z für Weltzeit hängt
        let zeit = String((text(p["TakenAtLocal"]) ?? "").prefix(19))
        return Foto(id: id, name: name.lastPathComponent, zeit: zeit.hasPrefix("0001") ? "" : zeit, breite: zahl(haupt["Width"]), hoehe: zahl(haupt["Height"]),
                    bytes: zahl(original["Size"]), pfad: text(haupt["Hash"]) ?? text(p["Hash"]), stand: text(haupt["Hash"]) ?? text(p["Hash"]))
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        try inhalt(Kennung.imServer(album.id)) { try melde(L("Fotos werden aufgelistet"), $0, max($0, album.anzahl)) }.compactMap(Self.eintrag)
    }

    /// `Foto.pfad` ist der Hash der Hauptdatei. Er wird bei jedem Auflisten neu gelesen.
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        guard let hash = foto.pfad, Kennung.gueltig(hash) else { throw Fehler("PhotoPrism hat davon kein Vorschaubild.") }
        // Erlaubt der Server diese Größe nicht, nimmt er von selbst die nächstkleinere
        let (d, typ) = try bild { "/t/\(hash)/\($0)/fit_2048" }
        return (d, Netz.endung(typ))
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von PhotoPrism. „Album neu laden“ versucht es noch einmal. Hilft das nicht, lass PhotoPrism deine Bibliothek neu indexieren.")
    }

    // MARK: Ändern

    /// Schickt die Fotos in Päckchen: PhotoPrism nimmt höchstens 999 auf einmal, und bricht die Verbindung ab, bleibt weniger unklar. Liefert, was der Server bestätigt, und den ersten Fehler.
    private func aendere(_ methode: String, _ uid: String, _ ids: [String], _ feld: String) -> (Set<String>, Error?) {
        var ok = Set<String>()
        for ab in stride(from: 0, to: ids.count, by: 100) {
            do {
                let (o, _) = try frage(methode, "/albums/\(uid)/photos", ["photos": Array(ids[ab..<min(ab + 100, ids.count)])], zeit: 180)
                ok.formUnion(((o as? [String: Any])?[feld] as? [[String: Any]] ?? []).compactMap { $0["PhotoUID"] as? String })
            } catch { return (ok, error) }
        }
        return (ok, nil)
    }

    /// PhotoPrism merkt sich entfernte Fotos im Album als ausgeblendet. Archiviert oder gelöscht wird nichts.
    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let uid = Kennung.imServer(album), ids = fotos.map(\.id)
        var (weg, fehler) = aendere("DELETE", uid, ids, "removed")
        if !weg.isSuperset(of: ids) {
            // Vielleicht kam nur die Antwort nicht an. Entscheidend ist, was noch im Album liegt.
            do { weg.formUnion(Set(ids).subtracting(try inhalt(uid).compactMap { $0["UID"] as? String })) }
            catch { if weg.isEmpty { throw fehler ?? error } }
        }
        // Der Grund steht nur beim ersten Foto, sonst wird die Meldung sehr lang
        var grund = fehler.map { L("blieb im Album. ") + meldung($0) }
        return ids.map { i in
            if weg.contains(i) { return Ergebnis(id: i) }
            defer { grund = nil }
            return Ergebnis(id: i, fehler: grund ?? L("blieb im Album"))
        }
    }

    private func stapel(_ was: String, _ ids: [String]) throws {
        for ab in stride(from: 0, to: ids.count, by: 100) { _ = try frage("POST", "/batch/photos/\(was)", ["photos": Array(ids[ab..<min(ab + 100, ids.count)])], zeit: 180) }
    }
    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] {
        if art == .album { return try entfernen(album, fotos) }
        guard art == .archiv else { throw Fehler("„\(art.name)“ geht bei PhotoPrism nicht.") }
        let uid = Kennung.imServer(album)
        var problem: Error?
        do { try stapel("archive", fotos.map(\.id)) } catch { problem = error }
        // Maßgeblich ist, was danach noch im Album liegt: Auch nach einem Fehler kann etwas angekommen sein
        let noch: Set<String>
        do { noch = Set(try inhalt(uid).compactMap { $0["UID"] as? String }) } catch { throw problem ?? error }
        if let problem, fotos.allSatisfy({ noch.contains($0.id) }) {
            if let e = problem as? Ablehnung, e.code == 403 { throw Fehler("PhotoPrism erlaubt das Archivieren nicht. Prüfe dort, ob das Archiv eingeschaltet ist und dein Konto Fotos archivieren darf.") }
            throw problem
        }
        return fotos.map { Ergebnis(id: $0.id, fehler: noch.contains($0.id) ? L("wurde nicht archiviert") : nil) }
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let uid = Kennung.imServer(s.album_id)
        if s.art == .archiv { try stapel("restore", s.entfernt) }
        var (da, fehler) = aendere("POST", uid, s.entfernt, "added")
        if !da.isSuperset(of: s.entfernt) { da.formUnion(((try? inhalt(uid)) ?? []).compactMap { $0["UID"] as? String }) }
        let offen = s.entfernt.filter { !da.contains($0) }.count
        if offen > 0 { throw fehler ?? Fehler("\(anzahl(offen, "Foto ließ", "Fotos ließen")) sich nicht ins Album zurückholen. Vielleicht wurden sie in PhotoPrism inzwischen gelöscht.") }
        return s.entfernt.count
    }

    // MARK: Drehen

    private static let viertel = [1: 6, 6: 3, 3: 8, 8: 1, 2: 7, 7: 4, 4: 5, 5: 2]      // EXIF-Ausrichtung nach 90° nach rechts

    private func dateien(_ id: String) throws -> [[String: Any]] { (try frage("GET", "/photos/\(id)").0 as? [String: Any])?["Files"] as? [[String: Any]] ?? [] }

    /// Setzt die EXIF-Ausrichtung der Hauptdatei. PhotoPrism nimmt dafür ExifTool, das die Bilddaten nicht anfasst.
    /// Liefert einen Grund, wenn es bei diesem Foto nicht geht.
    private func drehe(_ id: String, _ grad: Int) throws -> String? {
        let alle = try dateien(id).filter { $0["Sidecar"] as? Bool != true }
        if alle.contains(where: { $0["Video"] as? Bool == true }) { return L("ist ein Live Photo, bitte in PhotoPrism drehen") }
        guard let d = alle.first(where: { $0["Primary"] as? Bool == true }), let datei = d["UID"] as? String, Kennung.gueltig(datei), d["Root"] as? String == "/",
              alle.allSatisfy({ $0["Root"] as? String != "/" || $0["FileType"] as? String == "jpg" }) else { return L("ist kein einfaches JPEG-Foto, bitte in PhotoPrism drehen") }
        func lage(_ d: [String: Any]?) -> Int { let l = d?["Orientation"] as? Int ?? 1; return Self.viertel[l] == nil ? 1 : l }
        var ziel = lage(d)
        for _ in 0..<((grad / 90 % 4 + 4) % 4) { ziel = Self.viertel[ziel]! }
        func gedreht() throws -> Bool { lage(try dateien(id).first { $0["UID"] as? String == datei }) == ziel }
        do { _ = try frage("PUT", "/photos/\(id)/files/\(datei)/orientation", ["Orientation": ziel], zeit: 180) }
        catch { if (try? gedreht()) == true { return nil }; throw error }          // nur die Antwort kam nicht an
        return try gedreht() ? nil : L("wurde von PhotoPrism nicht gedreht")
    }

    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] {
        var r: [Ergebnis] = [], halt: String?
        for (i, (f, grad)) in fotos.enumerated() {
            if let halt { r.append(Ergebnis(id: f.id, fehler: halt)); continue }
            do { r.append(Ergebnis(id: f.id, fehler: try drehe(f.id, grad))) }
            catch let e as Ablehnung where e.code == 403 {
                guard r.contains(where: { $0.fehler == nil }) else { throw Fehler("PhotoPrism erlaubt das Drehen nicht. Das App-Passwort braucht die Berechtigung „Voller Zugriff“. In PhotoPrism muss das Bearbeiten erlaubt sein, und der Nur-Lese-Modus muss aus sein.") }
                r.append(Ergebnis(id: f.id, fehler: L("wurde von PhotoPrism abgelehnt")))
            } catch {
                r.append(Ergebnis(id: f.id, fehler: L("wurde nicht gedreht. ") + meldung(error)))
                if (error as? Ablehnung).map({ $0.code == 401 || $0.code == 429 }) ?? true { halt = L("wurde nicht mehr gedreht") }     // Zugang oder Verbindung weg
            }
            do { try melde(L("Originale werden gedreht"), i + 1, fotos.count) } catch { halt = L("wurde nicht mehr gedreht") }
        }
        return r
    }
}
