import CoreGraphics
import Foundation
import ImageIO

final class Immich: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "Immich", symbol: "server.rack", unter: L("Eigener Fotoserver"),
        text: L("Verbindet sich mit deinem Immich-Server und zeigt dessen Alben."), aktion: .album, wo: L("In Immich"), bleibt: L("In deiner Immich-Bibliothek"),
        drehen: L("Immich merkt sich die Drehung als Bearbeitung. Die Originaldatei bleibt unverändert, und du kannst es dort rückgängig machen. Der API-Schlüssel braucht dafür zusätzlich asset.edit.get, asset.edit.create und asset.edit.delete."),
        neu: L("Es kommt als neues Foto in Immich und in dieses Album. Der API-Schlüssel braucht dafür zusätzlich asset.download und asset.upload."),
        formular: Formular(anleitung: L("Den API-Schlüssel erstellst du in Immich unter Profilbild, „Kontoeinstellungen“, „API-Schlüssel“."),
            felder: [.init(art: .adresse, name: L("Serveradresse"), beispiel: "http://192.168.178.50:2283"), .init(art: .schluessel, name: L("API-Schlüssel"))],
            hinweis: L("Nötige Rechte: album.read, asset.read, asset.view, albumAsset.delete, albumAsset.create. Zum Drehen der Originale zusätzlich asset.edit.get, asset.edit.create und asset.edit.delete. Zum Archivieren zusätzlich asset.update, für den Papierkorb und zum Löschen asset.delete. Um Fotos mit offenen Augen zu sichern, zusätzlich asset.download und asset.upload.")),
        weitere: [.archiv: L("Archivierte Fotos verschwinden aus der Zeitleiste und aus diesem Album. In Immich findest du sie unter „Archiv“, und über das Menü „Album“ kannst du sie zurückholen."),
                  .papierkorb: L("Gelöschte Fotos verschwinden aus deiner ganzen Immich-Bibliothek und aus allen Alben. Immich leert den Papierkorb von selbst, normalerweise nach 30 Tagen. Bis dahin kannst du sie über das Menü „Album“ zurückholen."),
                  .loeschen: L("Immich löscht die Originaldateien sofort und nimmt sie aus allen Alben. Das lässt sich nicht rückgängig machen.")])

    static let zeitbrief: Steckbrief = {
        var s = steckbrief; s.aktion = .archiv
        s.neu = L("Es kommt als neues Foto in Immich. Der API-Schlüssel braucht dafür zusätzlich asset.download und asset.upload.")
        s.weitere[.archiv] = L("Archivierte Fotos verschwinden aus der Zeitleiste, bleiben aber erhalten. In Immich findest du sie unter „Archiv“, und über das Menü „Album“ kannst du sie zurückholen. Der API-Schlüssel braucht dafür asset.update.")
        return s
    }()

    convenience init(_ z: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) { self.init(url: z.url, schluessel: z.schluessel) }

    let id = QuellenID.immich
    let parallel = 6
    let url: String
    private let schluessel: String
    private let sitzung: URLSession

    init(url: String, schluessel: String) {
        self.url = url; self.schluessel = schluessel
        let k = URLSessionConfiguration.ephemeral
        k.httpMaximumConnectionsPerHost = 8; k.timeoutIntervalForRequest = 60; k.waitsForConnectivity = false
        sitzung = URLSession(configuration: k)
    }

    struct HTTPFehler: LocalizedError {
        var code: Int, text: String
        var errorDescription: String? {
            code == 401 || code == 403 ? L("Immich lehnt den API-Schlüssel ab. Prüfe Schlüssel und Rechte.") : L("Immich meldet einen Fehler (\(code)). \(text)")
        }
    }

    private func roh(_ methode: String, _ pfad: String, _ daten: Any? = nil, zeit: Double = 60, koerper: (Data, typ: String)? = nil) throws -> (Data, String) {
        guard let u = URL(string: url + "/api" + pfad), u.host != nil else { throw Fehler("Die Adresse von Immich stimmt nicht.") }
        var a = URLRequest(url: u, timeoutInterval: zeit)
        a.httpMethod = methode
        a.setValue(schluessel, forHTTPHeaderField: "x-api-key")
        if let k = koerper { a.httpBody = k.0; a.setValue(k.typ, forHTTPHeaderField: "Content-Type") }
        if let daten { a.httpBody = try JSONSerialization.data(withJSONObject: daten); a.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let warten = DispatchSemaphore(value: 0), antwort = Kasten<(Data?, URLResponse?, Error?)>((nil, nil, nil))
        sitzung.dataTask(with: a) { d, r, e in antwort.aendere { $0 = (d, r, e) }; warten.signal() }.resume()
        warten.wait()
        let (d, r, e) = antwort.wert
        if let e { throw Fehler("Immich ist unter \(url) nicht erreichbar. \(e.localizedDescription)") }
        guard let h = r as? HTTPURLResponse, let d else { throw Fehler("Immich antwortet nicht.") }
        guard (200..<300).contains(h.statusCode) else {
            let t = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["message"]
            throw HTTPFehler(code: h.statusCode, text: (t as? String) ?? "")
        }
        return (d, h.value(forHTTPHeaderField: "Content-Type") ?? "")
    }
    private func json(_ methode: String, _ pfad: String, _ daten: Any? = nil) throws -> Any? {
        let (d, _) = try roh(methode, pfad, daten)
        if d.isEmpty { return nil }
        guard let o = try? JSONSerialization.jsonObject(with: d) else { throw Fehler("Unter dieser Adresse antwortet kein Immich.") }
        return o
    }

    func alben() throws -> [AlbumInfo] {
        var r: [String: AlbumInfo] = [:]
        for pfad in ["/albums", "/albums?shared=true"] {
            do {
                guard let liste = try json("GET", pfad) as? [[String: Any]] else { throw Fehler("Unter dieser Adresse antwortet kein Immich.") }
                for a in liste {
                    guard let id = a["id"] as? String, id.wholeMatch(of: #/[0-9A-Za-z-]+/#) != nil else { continue }   // wird Ordnername
                    r[id] = AlbumInfo(id: id, quelle: .immich, name: a["albumName"] as? String ?? "?", anzahl: a["assetCount"] as? Int ?? 0,
                                      titelbild: a["albumThumbnailAssetId"] as? String, geaendert: (a["updatedAt"] ?? a["lastModifiedAssetTimestamp"]) as? String,
                                      geteilt: a["shared"] as? Bool ?? false)
                }
            } catch { if pfad == "/albums" { throw error } }
        }
        return Array(r.values)
    }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let v = album.titelbild else { throw Fehler("Kein Titelbild.") }
        return try Self.bild(roh("GET", "/assets/\(v)/thumbnail?size=thumbnail").0)
    }
    static func bild(_ d: Data) throws -> CGImage {
        guard let q = CGImageSourceCreateWithData(d as CFData, nil), let b = CGImageSourceCreateImageAtIndex(q, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw Fehler("Das Bild ist nicht lesbar.") }
        return b
    }

    private func eintrag(_ a: [String: Any]) -> Foto? {
        guard let id = a["id"] as? String, id.wholeMatch(of: #/[0-9A-Za-z-]+/#) != nil else { return nil }
        let x = a["exifInfo"] as? [String: Any] ?? [:]
        func text(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func zahl(_ v: Any?) -> Int? { (v as? NSNumber).map(\.intValue).flatMap { $0 == 0 ? nil : $0 } }
        return Foto(id: id, name: a["originalFileName"] as? String ?? "",
                    zeit: text(x["dateTimeOriginal"]) ?? text(a["localDateTime"]) ?? text(a["fileCreatedAt"]) ?? "",
                    breite: zahl(a["width"]) ?? zahl(x["exifImageWidth"]), hoehe: zahl(a["height"]) ?? zahl(x["exifImageHeight"]), bytes: zahl(x["fileSizeInByte"]), favorit: a["isFavorite"] as? Bool == true ? true : nil,
                    stand: text(a["thumbhash"]))          // Immich rechnet ihn neu, sobald die Vorschau eines bearbeiteten Fotos fertig ist
    }
    func favoriten(_ fotos: [Foto]) throws -> Set<String> {
        let r = Kasten(Set<String>()), weg = Kasten<Error?>(nil)
        PhotoSort.parallel(fotos.map(\.id), 8) { i in
            if weg.wert != nil { return }
            do { if (try self.json("GET", "/assets/\(i)") as? [String: Any])?["isFavorite"] as? Bool == true { r.aendere { $0.insert(i) } } }
            catch let e as HTTPFehler where e.code == 400 || e.code == 404 {} catch { weg.aendere { $0 = error } }       // was es nicht mehr gibt, ist kein Favorit
        }
        if let e = weg.wert { throw e }
        return r.wert
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        var liste: [[String: Any]] = []
        func suche(_ wonach: [String: Any]) throws {
            var seite = 1
            while seite > 0 {
                let r = try json("POST", "/search/metadata", wonach.merging(["page": seite, "size": 500, "withExif": true]) { x, _ in x }) as? [String: Any]
                let block = r?["assets"] as? [String: Any] ?? [:]
                liste += block["items"] as? [[String: Any]] ?? []
                seite = (block["nextPage"] as? String).flatMap(Int.init) ?? (block["nextPage"] as? Int) ?? 0
                try melde(L("Fotos werden aufgelistet"), liste.count, max(liste.count, album.anzahl))
            }
        }
        if let z = Zeitraum(album.id) {
            let iso = ISO8601DateFormatter(), g = z.grenzen()
            var wonach = ["type": "IMAGE", "takenAfter": iso.string(from: g.von)]; if let b = g.bis { wonach["takenBefore"] = iso.string(from: b) }
            try suche(wonach)
            // Nur was in der Zeitleiste steht: nichts Archiviertes, Ausgeblendetes oder Gesperrtes
            liste.removeAll { $0["isArchived"] as? Bool == true || ($0["visibility"] as? String).map { $0 != "timeline" } == true }
        } else {
            let a = try json("GET", "/albums/\(album.id)") as? [String: Any] ?? [:]
            liste = a["assets"] as? [[String: Any]] ?? []
            // Neuere Immich-Versionen liefern den Inhalt nur über die Suche
            if liste.count < a["assetCount"] as? Int ?? liste.count { liste = []; try suche(["albumIds": [album.id]]) }
        }
        var fotos = liste.filter { $0["type"] as? String == "IMAGE" && $0["isTrashed"] as? Bool != true }.compactMap(eintrag)
        // Die Auflösung fehlt in manchen Versionen in der Albumliste, dann einzeln nachladen
        var ohne: [Int] = []
        for i in fotos.indices where fotos[i].breite == nil || fotos[i].hoehe == nil {
            if let v = alt[fotos[i].id], v.breite != nil, v.hoehe != nil { (fotos[i].breite, fotos[i].hoehe, fotos[i].bytes) = (v.breite, v.hoehe, v.bytes) } else { ohne.append(i) }
        }
        if !ohne.isEmpty {
            // In Schüben, damit melde nur hier aufgerufen wird
            let neu = Kasten<[Int: Foto]>([:]), ids = fotos.map(\.id)
            for k in stride(from: 0, to: ohne.count, by: 32) {
                try melde(L("Auflösungen werden gelesen"), k, ohne.count)
                PhotoSort.parallel(Array(ohne[k..<min(k + 32, ohne.count)]), 8) { i in
                    if let o = try? self.json("GET", "/assets/\(ids[i])") as? [String: Any], let f = self.eintrag(o) { neu.aendere { $0[i] = f } }
                }
            }
            for (i, f) in neu.wert { (fotos[i].breite, fotos[i].hoehe, fotos[i].bytes) = (f.breite, f.hoehe, f.bytes ?? fotos[i].bytes) }
        }
        return fotos
    }

    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        let pfad = "/assets/\(foto.id)/thumbnail?size=preview"
        var (d, typ): (Data, String)
        do { (d, typ) = try roh("GET", pfad + "&edited=true", zeit: 120) }      // so, wie Immich das Foto selbst zeigt
        catch let e as HTTPFehler where e.code / 100 == 4 { (d, typ) = try roh("GET", pfad, zeit: 120) }
        return (d, typ.contains("webp") ? "webp" : typ.contains("png") ? "png" : "jpg")
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von Immich. „Album neu laden“ versucht es noch einmal.")
    }

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let ids = fotos.map(\.id)
        let r = try json("DELETE", "/albums/\(album)/assets", ["ids": ids]) as? [[String: Any]] ?? []
        if r.isEmpty { return ids.map { Ergebnis(id: $0) } }
        return r.compactMap { e in (e["id"] as? String).map { Ergebnis(id: $0, fehler: e["success"] as? Bool == true ? nil : e["error"] as? String ?? "abgelehnt") } }
    }

    // MARK: Archiv, Papierkorb und Löschen

    private func rechte<T>(_ recht: String, _ f: () throws -> T) throws -> T {
        do { return try f() } catch let e as HTTPFehler where e.code == 401 || e.code == 403 { throw Fehler("Dem API-Schlüssel fehlt das Recht \(recht). Ergänze es in Immich und versuche es noch einmal.") }
    }
    /// Lehnt Immich eine Liste ab, weil ein einzelnes Foto fehlt oder jemand anderem gehört, geht es Foto für Foto weiter. Liefert, was nicht ging.
    private func einzelnFallsNoetig(_ ids: [String], _ f: ([String]) throws -> Void) throws -> [String: String] {
        do { try f(ids); return [:] } catch let e as HTTPFehler where e.code == 400 || e.code == 404 {
            if ids.count == 1 { return [ids[0]: L("wurde von Immich abgelehnt, vielleicht gehört es jemand anderem")] }
            var r: [String: String] = [:]
            for i in ids { do { try f([i]) } catch let e as HTTPFehler where e.code == 400 || e.code == 404 { r[i] = L("wurde von Immich abgelehnt, vielleicht gehört es jemand anderem") } }
            return r
        }
    }
    /// Welche dieser Fotos im Archiv sind. Was sich nicht lesen lässt, fehlt.
    private func archivierte(_ ids: [String]) -> Set<String> {
        let r = Kasten(Set<String>())
        PhotoSort.parallel(ids, 8) { i in
            if let o = try? self.json("GET", "/assets/\(i)") as? [String: Any], o["visibility"] as? String == "archive" || o["isArchived"] as? Bool == true { r.aendere { $0.insert(i) } }
        }
        return r.wert
    }
    /// Bis Version 1.132 hieß die Angabe isArchived, seitdem visibility. Ab Version 4 heißt die Anfrage PATCH statt PUT.
    /// Unbekannte Angaben kann Immich stillschweigend übergehen, deshalb zählt nur, was danach wirklich gilt.
    private func archiviere(_ ids: [String], _ an: Bool) throws -> [String: String] {
        var offen = ids, grund: [String: String] = [:]
        for angabe in [["visibility": an ? "archive" : "timeline"], ["isArchived": an]] as [[String: Any]] where !offen.isEmpty {
            grund = try rechte("asset.update") {
                try einzelnFallsNoetig(offen) { l in
                    let d = angabe.merging(["ids": l]) { a, _ in a }
                    do { _ = try json("PUT", "/assets", d) } catch let e as HTTPFehler where e.code == 404 || e.code == 405 { _ = try json("PATCH", "/assets", d) }
                }
            }
            let jetzt = archivierte(offen); offen = offen.filter { jetzt.contains($0) != an }
        }
        return Dictionary(uniqueKeysWithValues: offen.map { ($0, grund[$0] ?? L("wurde von Immich nicht geändert")) })
    }

    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] {
        let ids = fotos.map(\.id)
        switch art {
        case .album: return try entfernen(album, fotos)
        case .archiv:
            let schon = archivierte(ids)                    // war vorher archiviert und bleibt es auch beim Zurückholen
            var fehler = try archiviere(ids.filter { !schon.contains($0) }, true)
            let dran = fotos.filter { fehler[$0.id] == nil }
            if !dran.isEmpty, Zeitraum(album) == nil { for e in try entfernen(album, dran) { if e.fehler != nil { fehler[e.id] = L("ist archiviert, aber noch im Album") } } }
            return ids.map { Ergebnis(id: $0, fehler: fehler[$0], nach: schon.contains($0) ? "archiv" : nil) }
        case .papierkorb, .loeschen:
            if art == .papierkorb {
                // Ohne Papierkorb würde Immich bei derselben Anfrage sofort endgültig löschen
                guard let an = (try json("GET", "/server/features") as? [String: Any])?["trash"] as? Bool else { throw Unveraendert(text: L("Immich verrät nicht, ob der Papierkorb eingeschaltet ist. Es wurde nichts verändert.")) }
                guard an else { throw Unveraendert(text: L("In deinem Immich ist der Papierkorb ausgeschaltet, die Fotos wären sofort endgültig weg. Es wurde nichts verändert.")) }
            }
            let fehler = try rechte("asset.delete") { try einzelnFallsNoetig(ids) { _ = try json("DELETE", "/assets", ["ids": $0, "force": art == .loeschen]) } }
            return ids.map { Ergebnis(id: $0, fehler: fehler[$0]) }
        default: throw Fehler("„\(art.name)“ geht bei Immich nicht.")
        }
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        if s.art == .archiv {
            let fehler = try archiviere(s.entfernt.filter { s.verschoben?[$0] == nil }, false)
            if !fehler.isEmpty { throw Fehler("\(anzahl(fehler.count, "Foto ließ", "Fotos ließen")) sich nicht aus dem Archiv holen. Vielleicht gibt es sie in Immich nicht mehr.") }
        } else if s.art == .papierkorb {
            let weg = try rechte("asset.delete") { try einzelnFallsNoetig(s.entfernt) { _ = try json("POST", "/trash/restore/assets", ["ids": $0]) } }
            let da = s.entfernt.filter { weg[$0] == nil }
            if !da.isEmpty, Zeitraum(s.album_id) == nil { _ = try json("PUT", "/albums/\(s.album_id)/assets", ["ids": da]) }
            if !weg.isEmpty { throw Fehler("\(anzahl(weg.count, "Foto gibt", "Fotos gibt")) es in Immich nicht mehr, vielleicht wurde der Papierkorb geleert.\(da.isEmpty ? "" : L(" Die übrigen \(da.count) sind wieder da. Wähle „Album neu laden“."))") }
            return da.count
        }
        if Zeitraum(s.album_id) == nil { _ = try json("PUT", "/albums/\(s.album_id)/assets", ["ids": s.entfernt]) }
        return s.entfernt.count
    }

    // MARK: Aussortierte Fotos und neue Fotos

    /// Entfernte Fotos sind noch in der Bibliothek, solange sie dort niemand gelöscht hat
    func angaben(_ s: Sicherung) throws -> [Foto]? {
        let da = Kasten<[String: Foto]>([:]), weg = Kasten<Error?>(nil)
        PhotoSort.parallel(s.entfernt, 8) { i in
            if weg.wert != nil { return }
            do {
                guard let o = try self.json("GET", "/assets/\(i)") as? [String: Any], s.art == .papierkorb || o["isTrashed"] as? Bool != true, let f = self.eintrag(o) else { return }
                da.aendere { $0[i] = f }
            } catch let e as HTTPFehler where e.code == 400 || e.code == 404 {} catch { weg.aendere { $0 = error } }
        }
        if let e = weg.wert { throw e }
        return s.entfernt.compactMap { da.wert[$0] }
    }

    func original(_ foto: Foto, _ album: String, in ordner: URL) throws -> URL {
        let pfad = "/assets/\(foto.id)/original"
        let d = try rechte("asset.download") {
            do { return try roh("GET", pfad + "?edited=true", zeit: 300).0 }               // so gedreht, wie Immich es zeigt
            catch let e as HTTPFehler where e.code == 400 || e.code == 404 { return try roh("GET", pfad, zeit: 300).0 }
        }
        let u = ordner.appendingPathComponent(foto.id + "." + ((foto.name as NSString).pathExtension.isEmpty ? "jpg" : (foto.name as NSString).pathExtension))
        try d.write(to: u); return u
    }

    func hinzufuegen(_ album: String, _ datei: URL, zu foto: Foto) throws -> String {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let zeit = iso.string(from: Zeit.lies(foto.zeit) ?? .now), bild = try Data(contentsOf: datei), name = datei.lastPathComponent.replacingOccurrences(of: "\"", with: "_")
        func sende(_ felder: [(String, String)]) throws -> [String: Any] {
            let grenze = "PhotoSort-\(UUID().uuidString)"
            var d = Data()
            for (k, w) in felder { d += Data("--\(grenze)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(w)\r\n".utf8) }
            d += Data("--\(grenze)\r\nContent-Disposition: form-data; name=\"assetData\"; filename=\"\(name)\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8) + bild + Data("\r\n--\(grenze)--\r\n".utf8)
            let (a, _) = try roh("POST", "/assets", zeit: 300, koerper: (d, typ: "multipart/form-data; boundary=\(grenze)"))
            return (try? JSONSerialization.jsonObject(with: a)) as? [String: Any] ?? [:]
        }
        let zeiten = [("fileCreatedAt", zeit), ("fileModifiedAt", zeit)]
        let r = try rechte("asset.upload") {
            // Bisherige Versionen verlangen eine Gerätekennung, neuere kennen sie nicht mehr
            do { return try sende([("deviceAssetId", "photosort-\(UUID().uuidString)"), ("deviceId", "PhotoSort")] + zeiten) }
            catch let e as HTTPFehler where e.code == 400 { return try sende(zeiten) }
        }
        guard let id = r["id"] as? String, id.wholeMatch(of: #/[0-9A-Za-z-]+/#) != nil else { throw Fehler("Immich hat das neue Foto nicht angenommen.") }
        let e = Zeitraum(album) != nil ? nil : (try rechte("albumAsset.create") { try json("PUT", "/albums/\(album)/assets", ["ids": [id]]) } as? [[String: Any]])?.first
        if e?["success"] as? Bool == false, e?["error"] as? String != "duplicate" { throw Fehler("Das neue Foto ist in Immich, ließ sich aber nicht ins Album legen. Du findest es dort in der Zeitleiste.") }
        // Aufnahmezeit und Vorschaubild rechnet Immich erst nach dem Hochladen aus
        let neu = Foto(id: id, name: name, zeit: foto.zeit)
        for _ in 0..<60 {
            let o = try? json("GET", "/assets/\(id)") as? [String: Any]
            if (o?["exifInfo"] as? [String: Any])?["fileSizeInByte"] is NSNumber, (try? vorschau(neu, album)) != nil { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return id
    }

    /// Immich (ab 2.5) merkt sich die Drehung als Bearbeitung. Die Originaldatei bleibt, wie sie ist.
    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] {
        var r: [Ergebnis] = []
        for (i, (f, grad)) in fotos.enumerated() {
            let pfad = "/assets/\(f.id)/edits"
            do {
                let schon = (try json("GET", pfad) as? [String: Any])?["edits"] as? [[String: Any]] ?? []
                if schon.contains(where: { $0["action"] as? String != "rotate" }) { throw Fehler("ist in Immich schon zugeschnitten oder gespiegelt, bitte dort drehen") }
                let summe = schon.reduce(grad) { $0 + ((($1["parameters"] as? [String: Any])?["angle"] as? NSNumber)?.intValue ?? 0) } % 360
                if summe != 0 { _ = try json("PUT", pfad, ["edits": [["action": "rotate", "parameters": ["angle": summe]]]]) } else { _ = try json("DELETE", pfad) }
                r.append(Ergebnis(id: f.id))
            } catch let e as HTTPFehler where e.code == 401 || e.code == 403 {
                if r.contains(where: { $0.fehler == nil }) { r.append(Ergebnis(id: f.id, fehler: L("wurde von Immich abgelehnt"))); continue }
                throw Fehler("Dem API-Schlüssel fehlen Rechte. Er braucht zum Drehen zusätzlich asset.edit.get, asset.edit.create und asset.edit.delete.")
            } catch { r.append(Ergebnis(id: f.id, fehler: meldung(error))) }
            try? melde(L("Originale werden gedreht"), i + 1, fotos.count)
        }
        return r
    }
}
