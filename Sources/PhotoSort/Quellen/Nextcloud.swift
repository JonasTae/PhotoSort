import CoreGraphics
import Foundation
import ImageIO

/// Alben der Nextcloud-App „Fotos“ über WebDAV. Ein Album enthält nur Verweise: DELETE auf die Album-Adresse nimmt den Verweis weg,
/// COPY aus files/ legt ihn wieder an. Dieselbe Anfrage auf eine Adresse unter files/ würde die Datei löschen, deshalb `nurAlbumFoto`.
final class Nextcloud: ServerQuelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: "Nextcloud", symbol: "cloud", unter: L("Eigene Cloud"),
        text: L("Verbindet sich mit deiner Nextcloud und zeigt die Alben der App „Fotos“."), aktion: .album, wo: L("In Nextcloud"), bleibt: L("In deinen Nextcloud-Dateien"),
        grenze: L("Fotos, die andere in ein gemeinsames Album gelegt haben, bleiben immer im Album, denn du könntest sie nicht zurückholen. Dasselbe gilt für Fotos, die ein Filter ins Album bringt."),
        formular: Formular(anleitung: L("Gib die Adresse ein, unter der du Nextcloud im Browser öffnest. Danach meldest du dich im Browser an und erlaubst den Zugriff."),
            felder: [.init(art: .adresse, name: L("Serveradresse"), beispiel: "https://cloud.example.de")],
            hinweis: L("Nötig sind Nextcloud 25 oder neuer und die App „Fotos“. Nextcloud legt für PhotoSort ein eigenes App-Passwort an. Es bleibt dort bestehen, auch wenn du den Zugang hier entfernst. Du widerrufst es in den Nextcloud-Einstellungen unter „Sicherheit“, „Geräte & Sitzungen“."),
            knopf: L("Im Browser anmelden")))

    let id = QuellenID.nextcloud
    let parallel = 4
    private let netz: Netz
    private let nutzer = Kasten<String?>(nil), pfade = Kasten<[String: [String]]>([:])

    init(_ z: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void) {
        // Mit OCS-APIRequest verlangt Nextcloud trotz Sitzungscookie kein CSRF-Token
        netz = Netz("Nextcloud", z.url, kopf: ["Authorization": Netz.basic(z.nutzer, z.schluessel), "OCS-APIRequest": "true", "User-Agent": "PhotoSort"])
    }

    // MARK: Anmelden (Login Flow v2)

    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        let basis = try finde(z.url), n = Netz("Nextcloud", basis, kopf: ["User-Agent": "PhotoSort"], zeit: 30)
        guard weiter() else { throw Abgebrochen() }
        guard let a = try n.json("POST", "/index.php/login/v2") as? [String: Any], let p = a["poll"] as? [String: Any],
              let token = p["token"] as? String, let endpunkt = p["endpoint"] as? String, let login = a["login"] as? String
        else { throw Fehler("Diese Nextcloud bietet die Anmeldung im Browser nicht an.") }
        let frage = try eigene(endpunkt, basis)
        guard let seite = URL(string: try eigene(login, basis)) else { throw Fehler("Nextcloud nennt keine gültige Anmeldeseite.") }
        zeige(seite, nil)

        let ende = Date.now.addingTimeInterval(20 * 60)     // so lange gilt das Token
        var fehlschlaege = 0
        while true {
            for _ in 0..<10 { guard weiter() else { throw Abgebrochen() }; Thread.sleep(forTimeInterval: 0.1) }
            guard Date.now < ende else { throw Fehler("Die Anmeldung wurde nicht rechtzeitig bestätigt. Bitte versuche es noch einmal.") }
            let antwort: Netz.Antwort
            do { antwort = try n.formular("POST", frage, [("token", token)]); fehlschlaege = 0 }
            catch let e as Netz.Status where e.code == 404 { fehlschlaege = 0; continue }      // noch nicht bestätigt
            catch { fehlschlaege += 1; if fehlschlaege >= 20 { throw error }; continue }        // kurze Aussetzer überstehen
            guard let o = (try? JSONSerialization.jsonObject(with: antwort.daten)) as? [String: Any],
                  let server = o["server"] as? String, let name = o["loginName"] as? String, let passwort = o["appPassword"] as? String, !passwort.isEmpty
            else { throw Fehler("Nextcloud hat die Anmeldung unverständlich beantwortet. Bitte versuche es noch einmal.") }
            // Den Pfad kennt Nextcloud hinter manchen Proxys nicht richtig. Unter dem der Eingabe hat es eben geantwortet.
            var u = URLComponents(string: try eigene(server, basis, mitPfad: false))!
            u.percentEncodedPath = URLComponents(string: basis)!.percentEncodedPath; u.query = nil; u.fragment = nil
            let fertig = Zugang(url: u.string!, nutzer: name, schluessel: passwort)
            let q = Nextcloud(fertig, gemerkt: { _ in })
            _ = try q.liste("albums", ["d:resourcetype"], tiefe: 0)                             // prüft Zugang, Kennung und die App „Fotos“
            return fertig
        }
    }

    /// Sucht Nextcloud unter der eingegebenen Adresse, auch wenn eine ganze Seitenadresse kopiert wurde. Bei http zuerst verschlüsselt versuchen.
    private static func finde(_ eingabe: String) throws -> String {
        var orte = [eingabe]
        if let m = eingabe.firstMatch(of: #/^(https?://[^/]+(?:/.*?)?)/(?:index\.php|remote\.php|status\.php|login|apps|settings)(?:[/?#].*)?$/#) { orte.append(String(m.1)) }
        var erster: Error?
        for ort in orte {
            if ort.hasPrefix("http://"), URL(string: ort)?.port == nil, let r = try? pruefe("https" + ort.dropFirst(4), zeit: 8) { return try alt(r) }
            do { return try alt(pruefe(ort, zeit: 30)) } catch { erster = erster ?? error }
        }
        throw erster!
    }
    private static func alt(_ r: (basis: String, version: Int)) throws -> String {
        if r.version < 25 { throw Fehler("Auf diesem Server läuft Nextcloud \(r.version). Alben gibt es erst ab Nextcloud 25. Bitte aktualisiere den Server.") }
        return r.basis
    }
    private static func pruefe(_ adresse: String, zeit: Double) throws -> (basis: String, version: Int) {
        let falsch = Fehler("Unter dieser Adresse antwortet keine Nextcloud. Gib die Adresse so ein, wie du sie im Browser öffnest."), a: Netz.Antwort
        do { a = try Netz("Nextcloud", adresse, kopf: ["User-Agent": "PhotoSort"], zeit: zeit).hole("GET", "/status.php") } catch is Netz.Status { throw falsch }
        guard let o = (try? JSONSerialization.jsonObject(with: a.daten)) as? [String: Any], o["installed"] as? Bool == true, let v = o["version"] as? String,
              let version = v.split(separator: ".").first.flatMap({ Int($0) }), var u = a.http.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }), u.path.hasSuffix("/status.php") else { throw falsch }
        guard u.host?.lowercased() == URL(string: adresse)?.host?.lowercased() else { throw Fehler("Der Server leitet zu \(u.host ?? L("einer anderen Adresse")) weiter. Wenn das deine Nextcloud ist, gib diese Adresse ein.") }
        if adresse.hasPrefix("https://"), u.scheme != "https" { throw Fehler("Der Server leitet auf eine unverschlüsselte Adresse um. PhotoSort meldet sich dort nicht an.") }
        if o["maintenance"] as? Bool == true { throw Fehler("Diese Nextcloud ist gerade im Wartungsmodus. Versuche es später noch einmal.") }
        u.percentEncodedPath = String(u.percentEncodedPath.dropLast("/status.php".count)); u.query = nil; u.fragment = nil
        return (u.string!, version)
    }
    /// Eine vom Server genannte Adresse, nur auf demselben Rechner und nie schlechter verschlüsselt als die Eingabe.
    /// Hinter einem Proxy nennt Nextcloud oft http oder einen anderen Port. Dann gilt, worüber es schon erreichbar war.
    static func eigene(_ genannt: String, _ basis: String, mitPfad: Bool = true) throws -> String {
        guard let b = URLComponents(string: basis), var u = URLComponents(string: genannt), let s = u.scheme?.lowercased(), ["http", "https"].contains(s),
              let h = u.host, !h.isEmpty, u.user == nil, u.password == nil else { throw Fehler("Nextcloud nennt für die Anmeldung keine gültige Adresse.") }
        guard h.lowercased() == b.host?.lowercased() else { throw Fehler("Nextcloud nennt für die Anmeldung eine andere Adresse, nämlich \(h). Wenn das deine Nextcloud ist, gib diese Adresse ein.") }
        if mitPfad, !u.path.hasPrefix(b.path + "/") || u.path.contains("/..") { throw Fehler("Nextcloud nennt für die Anmeldung eine Adresse außerhalb deiner Nextcloud.") }
        if !(s == "https" && b.scheme == "http") { u.scheme = b.scheme; u.port = b.port }
        return u.string!
    }

    // MARK: Anfragen

    private func hole(_ methode: String, _ pfad: String, kopf: [String: String] = [:], daten: Data? = nil, typ: String? = nil, zeit: Double = 120) throws -> Netz.Antwort {
        do { return try netz.hole(methode, pfad, kopf: kopf, daten: daten, typ: typ, zeit: zeit) } catch let e as Netz.Status {
            switch e.code {
            case 401: throw Fehler("Nextcloud lehnt die Anmeldung ab. Vielleicht wurde das App-Passwort widerrufen. Melde dich in den Einstellungen neu an.")
            case 429: throw Fehler("Nextcloud nimmt gerade keine weiteren Anfragen an. Warte ein paar Minuten und versuche es noch einmal.")
            case 503: throw Fehler("Nextcloud ist gerade nicht bereit, vielleicht wegen einer Wartung. Versuche es später noch einmal.")
            default: throw e
            }
        }
    }
    /// Kennung in den Pfaden. Sie kann anders heißen als der Anmeldename, etwa bei der Anmeldung mit E-Mail-Adresse.
    private func kennung() throws -> String {
        if let n = nutzer.wert { return n }
        let a = try hole("GET", "/ocs/v2.php/cloud/user?format=json", kopf: ["Accept": "application/json"])
        guard let o = (try? JSONSerialization.jsonObject(with: a.daten)) as? [String: Any], let d = (o["ocs"] as? [String: Any])?["data"] as? [String: Any],
              let n = d["id"] as? String, Self.sauber([n]) else { throw Fehler("Nextcloud verrät deine Nutzerkennung nicht. Prüfe die Adresse.") }
        nutzer.aendere { $0 = n }; return n
    }

    /// Pfade unter remote.php/dav stehen im Programm als unkodierte Teile, erst hier werden sie kodiert.
    private static func davPfad(_ teile: [String]) -> String { "/remote.php/dav/" + teile.map(Netz.kodiert).joined(separator: "/") }
    static func teile(_ href: String) -> [String]? {
        var p = Substring(href)
        if let r = p.range(of: "/remote.php/dav/") { p = p[r.upperBound...] }       // der Server kann einen Unterpfad davorsetzen
        let t = p.split(separator: "/").map { $0.removingPercentEncoding }
        return t.contains(nil) ? nil : t.compactMap { $0 }
    }
    private static func sauber(_ teile: [String]) -> Bool { teile.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } } }

    /// Lässt nur photos/<ich>/(albums|sharedalbums)/<Album>/<Nummer>-<Name> durch: nie files/, nie ein ganzes Album.
    static func nurAlbumFoto(_ t: [String], nutzer: String) throws {
        guard t.count == 5, sauber(t), t[0] == "photos", t[1] == nutzer, t[2] == "albums" || t[2] == "sharedalbums", t[4].wholeMatch(of: #/[0-9]+-.+/#) != nil
        else { throw Fehler("Zur Sicherheit abgebrochen: Diese Adresse gehört zu keinem Foto in einem Album.") }
    }

    private func dav(_ methode: String, _ teile: [String], kopf: [String: String] = [:], _ xml: String? = nil) throws -> Netz.Antwort {
        if methode == "DELETE" { try Self.nurAlbumFoto(teile, nutzer: kennung()) }
        let pfad = Self.davPfad(teile)
        let a = try hole(methode, pfad, kopf: kopf, daten: xml.map { Data($0.utf8) }, typ: xml == nil ? nil : "application/xml; charset=utf-8", zeit: 300)
        // Vor jedem Entfernen wird das Album gelesen. Eine Umleitung fällt so auf, bevor etwas verändert wird.
        guard a.http.url?.path(percentEncoded: true) == URL(string: netz.basis + pfad)?.path(percentEncoded: true) else { throw Fehler("Der Server leitet Anfragen um. Melde dich mit der Adresse an, unter der du Nextcloud im Browser siehst.") }
        return a
    }

    private static let raeume = "xmlns:d=\"DAV:\" xmlns:oc=\"http://owncloud.org/ns\" xmlns:nc=\"http://nextcloud.org/ns\""
    private func propfind(_ teile: [String], _ felder: [String], tiefe: Int) throws -> [Eintrag] {
        try Self.multistatus(dav("PROPFIND", teile, kopf: ["Depth": "\(tiefe)"], "<?xml version=\"1.0\"?><d:propfind \(Self.raeume)><d:prop>\(felder.map { "<\($0)/>" }.joined())</d:prop></d:propfind>").daten)
    }

    // MARK: XML

    struct Kaputt: LocalizedError { var errorDescription: String? { L("Nextcloud hat unvollständig geantwortet. Versuche es noch einmal.") } }
    final class Knoten { let name: String; var text = "", kinder: [Knoten] = []; init(_ n: String) { name = n }
        func kind(_ n: String) -> Knoten? { kinder.first { $0.name == n } } }
    struct Eintrag {
        var teile: [String], werte: [String: Knoten]
        func text(_ f: String) -> String? { werte[f].flatMap { let t = $0.text.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t } }
        var nummer: String? { text("oc:fileid").flatMap { $0.wholeMatch(of: #/[0-9]+/#) != nil ? $0 : nil } }
        var vonHand: Bool { (text("nc:photos-album-file-origin") ?? "user") == "user" }        // sonst über einen Filter im Album (ab Nextcloud 32)
        var bild: Bool { let t = text("d:getcontenttype") ?? ""; return t.hasPrefix("image/") && !t.contains("svg") && text("nc:hidden") != "true" }
    }
    private final class Leser: NSObject, XMLParserDelegate {
        let wurzel = Knoten(""); lazy var stapel = [wurzel]
        func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let vor = ["DAV:": "d:", "http://owncloud.org/ns": "oc:", "http://nextcloud.org/ns": "nc:"][namespaceURI ?? ""] ?? ""
            let k = Knoten(vor + n); stapel.last!.kinder.append(k); stapel.append(k)
        }
        func parser(_ p: XMLParser, didEndElement: String, namespaceURI: String?, qualifiedName: String?) { stapel.removeLast() }
        func parser(_ p: XMLParser, foundCharacters s: String) { stapel.last!.text += s }
        func parser(_ p: XMLParser, foundCDATA d: Data) { stapel.last!.text += String(decoding: d, as: UTF8.self) }
    }
    /// Liest nur Eigenschaften mit Status 2xx. Einträge, die der Server selbst als Fehler meldet, fehlen im Ergebnis.
    static func multistatus(_ d: Data) throws -> [Eintrag] {
        guard d.range(of: Data("<!DOCTYPE".utf8)) == nil, d.range(of: Data("<!ENTITY".utf8)) == nil else { throw Kaputt() }     // schickt Nextcloud nie
        let p = XMLParser(data: d), l = Leser()
        p.shouldProcessNamespaces = true; p.shouldResolveExternalEntities = false; p.delegate = l
        guard p.parse(), let w = l.wurzel.kind("d:multistatus") else { throw Kaputt() }
        func gut(_ k: Knoten) -> Bool { k.kind("d:status").map { $0.text.split(separator: " ").dropFirst().first?.hasPrefix("2") == true } ?? true }
        return w.kinder.compactMap { r in
            guard r.name == "d:response", gut(r), let h = r.kind("d:href"), let t = teile(h.text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            let felder = r.kinder.filter { $0.name == "d:propstat" && gut($0) }.flatMap { $0.kind("d:prop")?.kinder ?? [] }
            return Eintrag(teile: t, werte: Dictionary(felder.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }))
        }
    }

    // MARK: Alben

    /// `art` ist albums (eigene) oder sharedalbums (mit mir geteilte)
    private func liste(_ art: String, _ felder: [String], tiefe: Int = 1) throws -> [Eintrag] {
        let oben = ["photos", try kennung(), art]
        do { return try propfind(oben, felder, tiefe: tiefe).filter { $0.teile.count == 4 && Array($0.teile.prefix(3)) == oben && Self.sauber($0.teile) } }
        catch let e as Netz.Status where [403, 404, 405].contains(e.code) {
            throw Fehler("In dieser Nextcloud fehlt die App „Fotos“ mit ihren Alben, oder sie ist für dein Konto abgeschaltet. Alben gibt es ab Nextcloud 25.")
        }
    }
    private func merke(_ teile: [String]) -> String {
        let k = Kennung.album(.nextcloud, netz.basis, Kennung.kurz(teile.dropFirst().joined(separator: "/"), 20))
        pfade.aendere { $0[k] = teile }; return k
    }
    private func pfad(_ album: String) throws -> [String] {
        if pfade.wert[album] == nil { for art in ["albums", "sharedalbums"] { try liste(art, ["d:resourcetype"]).forEach { _ = merke($0.teile) } } }
        guard let p = pfade.wert[album] else { throw Fehler("Dieses Album gibt es in Nextcloud nicht mehr. Vielleicht wurde es dort umbenannt oder gelöscht.") }
        return p
    }
    /// Alles im Album nach Dateinummer
    private func inhalt(_ album: [String], _ felder: [String]) throws -> [String: Eintrag] {
        do {
            let l = try propfind(album, ["oc:fileid"] + felder, tiefe: 1).filter { $0.teile.count == 5 && Array($0.teile.prefix(4)) == album }
            return Dictionary(l.compactMap { e in e.nummer.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
        } catch let e as Netz.Status where e.code == 404 { throw Fehler("Dieses Album gibt es in Nextcloud nicht mehr. Vielleicht wurde es dort umbenannt oder gelöscht.") }
    }

    func alben() throws -> [AlbumInfo] {
        var r: [AlbumInfo] = []
        for art in ["albums", "sharedalbums"] {
            let l: [Eintrag]
            do { l = try liste(art, ["nc:nbItems", "nc:last-photo", "nc:original-name", "nc:filters"] + (art == "albums" ? ["nc:collaborators"] : [])) }
            catch let e as Netz.Status { if art == "albums" { throw e }; continue }
            let oft = Dictionary(grouping: l, by: \.teile).mapValues(\.count), pruefen = Kasten<[[String]: Bool]>([:])
            // In geteilten Alben und in Alben mit Filter lohnt sich das Aussortieren nur, wenn eigene, von Hand hinzugefügte Fotos darin sind
            let offen = l.filter { oft[$0.teile] == 1 && (art == "sharedalbums" || Self.gefiltert($0)) }.map(\.teile)
            let alt = offen.isEmpty || ((try? Self.pruefe(netz.basis, zeit: 30).version) ?? 0) < 30
            PhotoSort.parallel(offen, 4) { t in let e = (try? self.hatEigene(t, suchen: alt)) ?? false; pruefen.aendere { $0[t] = e } }
            for (t, e) in Dictionary(l.map { ($0.teile, $0) }, uniquingKeysWith: { a, _ in a }) {
                // Zwei Alben mit gleichem Namen teilen sich eine Adresse. Dann ist unklar, welches sich ändern würde.
                r.append(AlbumInfo(id: merke(t), quelle: .nextcloud, name: e.text("nc:original-name") ?? t[3], anzahl: e.text("nc:nbItems").flatMap { Int($0) } ?? 0,
                                   titelbild: e.text("nc:last-photo").flatMap { Int($0) ?? 0 > 0 ? $0 : nil }, geteilt: art == "sharedalbums" || e.werte["nc:collaborators"]?.kinder.isEmpty == false,
                                   aenderbar: oft[t] == 1 && pruefen.wert[t] ?? true))
            }
        }
        return r
    }
    private static func gefiltert(_ e: Eintrag) -> Bool { !["", "{}", "[]", "null"].contains(e.text("nc:filters") ?? "") }
    /// Ab Nextcloud 29 steht der Pfad gleich dabei, und zwar nur bei eigenen Dateien. Davor muss die Suche helfen.
    private func hatEigene(_ album: [String], suchen: Bool) throws -> Bool {
        let l = try inhalt(album, ["d:getcontenttype", "nc:photos-album-file-origin", "nc:photos-collection-file-original-filename"]).filter { $0.value.vonHand && $0.value.bild }
        if l.values.contains(where: { $0.text("nc:photos-collection-file-original-filename") != nil }) { return true }
        return try suchen && !orte(Array(l.keys)).isEmpty
    }

    /// Wo die eigenen Dateien liegen. Nur sie lassen sich wieder ins Album legen: Nextcloud lehnt beim Kopieren fremde Dateien ab (copyIntoAlbum).
    private func orte(_ nummern: [String], hinweise: [String: [String]] = [:]) throws -> [String: [String]] {
        let ich = try kennung(); var r: [String: [String]] = [:]
        func nimm(_ l: [Eintrag]) {
            for e in l { if let n = e.nummer, e.text("oc:owner-id") == ich, e.teile.count > 2, e.teile[0] == "files", e.teile[1] == ich, Self.sauber(e.teile), r[n] == nil { r[n] = e.teile } }
        }
        let ids = Array(Set(nummern)).sorted()
        for i in stride(from: 0, to: ids.count, by: 50) {               // Nextcloud erlaubt höchstens 100 Bedingungen, der Suchort steht unkodiert da
            let gleich = ids[i..<min(i + 50, ids.count)].map { "<d:eq><d:prop><oc:fileid/></d:prop><d:literal>\($0)</d:literal></d:eq>" }
            do {
                nimm(try Self.multistatus(dav("SEARCH", [], "<?xml version=\"1.0\"?><d:searchrequest \(Self.raeume)><d:basicsearch><d:select><d:prop><oc:fileid/><oc:owner-id/></d:prop></d:select>"
                    + "<d:from><d:scope><d:href>/files/\(ich.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</d:href><d:depth>infinity</d:depth></d:scope></d:from>"
                    + "<d:where>\(gleich.count == 1 ? gleich[0] : "<d:or>\(gleich.joined())</d:or>")</d:where></d:basicsearch></d:searchrequest>").daten))
            } catch is Netz.Status {}                                   // dann bleiben die Hinweise
        }
        for n in ids where r[n] == nil {
            guard let h = hinweise[n] else { continue }
            do { nimm(try propfind(h, ["oc:fileid", "oc:owner-id"], tiefe: 0).filter { $0.nummer == n }) } catch is Netz.Status {}
        }
        return r
    }

    // MARK: Fotos

    static func nummer(_ foto: String) -> String { String(foto.prefix { $0 != "-" }) }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let p = try pfad(album.id)
        try melde(L("Fotos werden aufgelistet"), 0, album.anzahl)
        let felder = ["nc:file-name", "nc:hidden", "d:getcontenttype", "d:getcontentlength", "d:getlastmodified", "nc:metadata-photos-size", "nc:file-metadata-size", "nc:metadata-photos-original_date_time"]
        let l: [String: Eintrag]
        // Verirrte Zeichen in EXIF-Texten können das XML unlesbar machen, dann ohne diese Angaben
        do { l = try inhalt(p, felder + ["nc:metadata-photos-exif"]) } catch is Kaputt { l = try inhalt(p, felder) }
        try melde(L("Fotos werden aufgelistet"), l.count, album.anzahl)
        return l.filter(\.value.bild).map { nr, e -> Foto in
            let geaendert = e.text("d:getlastmodified").flatMap { Self.http.date(from: $0) }.map { Int($0.timeIntervalSince1970) } ?? 0
            // Die Nummer bleibt gleich, wenn jemand die Datei bearbeitet. Mit der Dateizeit zählt sie dann als neues Foto.
            var f = Foto(id: "\(nr)-\(max(0, geaendert))", name: e.text("nc:file-name") ?? String(e.teile[4].dropFirst(nr.count + 1)), zeit: Self.zeit(e, geaendert),
                         bytes: e.text("d:getcontentlength").flatMap { Int($0) }, pfad: e.teile.joined(separator: "/"))
            (f.breite, f.hoehe) = Self.groesse(e)
            if f.breite == nil { (f.breite, f.hoehe) = (alt[f.id]?.breite, alt[f.id]?.hoehe) }
            return f
        }.sorted { ($0.zeit, $0.id) < ($1.zeit, $1.id) }
    }
    private static func form(_ f: String) -> DateFormatter { let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = TimeZone(secondsFromGMT: 0); d.dateFormat = f; return d }
    private static let http = form("EEE, dd MMM yyyy HH:mm:ss zzz"), iso = form("yyyy-MM-dd'T'HH:mm:ss")

    /// Zuerst die Ortszeit aus den EXIF-Daten, dann die von Nextcloud ermittelte Zeit, dann die Dateizeit
    static func zeit(_ e: Eintrag, _ geaendert: Int) -> String {
        if let m = e.werte["nc:metadata-photos-exif"]?.kind("DateTimeOriginal")?.text.wholeMatch(of: #/\s*(\d{4}):(\d\d):(\d\d) (\d\d:\d\d:\d\d)\s*/#) {
            let t = "\(m.1)-\(m.2)-\(m.3)T\(m.4)"
            if Zeit.lies(t) != nil { return t }
        }
        // Ohne EXIF stammt der Wert aus dem Dateinamen (Ortszeit, als UTC gelesen) oder ist die Dateizeit
        if let s = e.text("nc:metadata-photos-original_date_time").flatMap({ Int($0) }), s > 0, s != geaendert { return iso.string(from: Date(timeIntervalSince1970: Double(s))) }
        return geaendert > 0 ? iso.string(from: Date(timeIntervalSince1970: Double(geaendert))) + "Z" : ""
    }
    /// Ab Nextcloud 28 schon nach EXIF-Drehung, davor als JSON ohne Drehung
    private static func groesse(_ e: Eintrag) -> (Int?, Int?) {
        var b: Int?, h: Int?
        if let k = e.werte["nc:metadata-photos-size"] { (b, h) = (k.kind("width").flatMap { Int($0.text) }, k.kind("height").flatMap { Int($0.text) }) }
        else if let t = e.text("nc:file-metadata-size"), let o = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] { (b, h) = ((o["width"] as? NSNumber)?.intValue, (o["height"] as? NSNumber)?.intValue) }
        guard let b, let h, b > 0, h > 0 else { return (nil, nil) }
        return (b, h)
    }

    /// Der Kern kennt nur Dateien, die ich selbst sehe. Fremde Fotos aus gemeinsamen Alben liefert die App „Fotos“.
    private func bild(_ nr: String, _ seite: Int, _ stand: String = "0") throws -> Data? {
        for pfad in ["/index.php/core/preview?fileId=\(nr)&x=\(seite)&y=\(seite)&a=1&forceIcon=0&c=\(stand)", "/index.php/apps/photos/api/v1/preview/\(nr)?x=\(seite)&y=\(seite)&c=\(stand)"] {
            do { let a = try hole("GET", pfad); if Self.masse(a.daten) != nil { return a.daten } } catch is Netz.Status {}
        }
        return nil
    }
    private static func masse(_ d: Data) -> (lang: Int, typ: String, gedreht: Bool)? {
        guard let q = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let t = CGImageSourceGetType(q) as String?,
              let e = CGImageSourceCopyPropertiesAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), nil) as? [CFString: Any],
              let b = e[kCGImagePropertyPixelWidth] as? Int, let h = e[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (max(b, h), t, (e[kCGImagePropertyOrientation] as? Int ?? 1) != 1)
    }
    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let n = album.titelbild, let d = try bild(n, 512) else { throw Fehler("Kein Titelbild.") }
        return try Immich.bild(d)
    }
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        let t = foto.id.split(separator: "-"), v = try bild(String(t[0]), 2048, String(t.last!))
        // Manche Server erzeugen nur winzige Vorschaubilder, dann lieber das Original
        if let v, let m = Self.masse(v), m.lang >= min(1000, max(foto.breite ?? 0, foto.hoehe ?? 0)) { return try Self.passend(v) }
        do {
            guard let p = foto.pfad?.split(separator: "/").map(String.init) else { throw Fehler("Das Foto ist nicht mehr da.") }
            try Self.nurAlbumFoto(p, nutzer: kennung())
            return try Self.passend(dav("GET", p).daten)
        } catch { if let v { return try Self.passend(v) }; throw error }
    }
    /// Nextcloud rundet Vorschaugrößen auf Viererpotenzen auf, aus 2048 werden bis zu 4096 Pixel
    private static func passend(_ d: Data) throws -> (Data, endung: String) {
        guard let m = masse(d) else { throw Fehler("Nextcloud kann davon kein Vorschaubild erzeugen, und das Original ist nicht lesbar.") }
        if m.lang <= 2048, !m.gedreht, let e = ["public.jpeg": "jpg", "public.png": "png", "org.webmproject.webp": "webp"][m.typ] { return (d, e) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: u) }
        try d.write(to: u)
        guard let k = Bilddatei.klein(u, 2048) else { throw Fehler("Das Bild ist nicht lesbar.") }
        return (try Bilddatei.jpeg(k), "jpg")
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Vorschaubild kam", "Vorschaubilder kamen")) nicht von Nextcloud. „Album neu laden“ versucht es noch einmal.")
    }

    // MARK: Entfernen und Zurückholen

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let p = try pfad(album), drin = try inhalt(p, ["nc:photos-album-file-origin", "nc:photos-collection-file-original-filename"]), ich = try kennung()
        // Vorher klären, wo die Dateien liegen. Was sich nicht zurückholen ließe, bleibt im Album.
        let da = fotos.map { Self.nummer($0.id) }.filter { drin[$0]?.vonHand == true }
        let ort = try orte(da, hinweise: Dictionary(da.compactMap { n in drin[n]!.text("nc:photos-collection-file-original-filename").map { (n, ["files", ich] + $0.split(separator: "/").map(String.init)) } }, uniquingKeysWith: { a, _ in a }))
        var r: [Ergebnis] = [], halt: String?, sicher = 0, pruefen: [Int: String?] = [:]           // Stelle in r -> Meldung, falls es noch im Album ist
        for f in fotos {
            let n = Self.nummer(f.id)
            var e = Ergebnis(id: f.id, nach: ort[n]?.joined(separator: "/"))
            defer { r.append(e) }
            guard let x = drin[n] else { continue }                                             // nicht mehr im Album
            guard x.vonHand else { e.fehler = L("kommt durch einen Filter ins Album und lässt sich nicht einzeln entfernen"); continue }
            guard ort[n] != nil else { e.fehler = L("gehört jemand anderem oder fehlt in deinen Dateien. Es ließe sich nicht zurückholen und bleibt deshalb im Album"); continue }
            if let halt { e.fehler = halt; continue }
            do {
                guard x.teile[4].hasPrefix(n + "-") else { throw Fehler("Nextcloud nennt für dieses Foto eine unpassende Adresse.") }
                _ = try dav("DELETE", x.teile); sicher += 1; pruefen[r.count] = .some(nil)
            } catch let s as Netz.Status { pruefen[r.count] = meldung(s) }
            catch { halt = meldung(error); pruefen[r.count] = halt }                            // unklar, ob es noch ankam
        }
        if pruefen.isEmpty { return r }
        var noch: [String: Eintrag]?
        for i in 0..<3 where noch == nil { if i > 0 { Thread.sleep(forTimeInterval: 0.7) }; noch = try? inhalt(p, []) }
        if noch == nil, sicher == 0 { throw Fehler(fertig: halt ?? L("Nextcloud antwortet nicht mehr. Lade das Album neu und prüfe, was noch darin ist.")) }
        // Ohne Kontrolle gilt ein unklares Foto als entfernt: So steht es in der Sicherung, und Zurückholen schadet nie
        for (i, text) in pruefen where noch?[Self.nummer(r[i].id)] != nil { r[i].fehler = text ?? L("ist noch im Album, vielleicht durch einen Filter") }
        return r
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let p = try pfad(s.album_id), alle = Set(s.entfernt.map(Self.nummer)), drin = try inhalt(p, []), fehlt = alle.filter { drin[$0] == nil }
        var grund = ""
        if !fehlt.isEmpty {
            let hinweise = Dictionary((s.verschoben ?? [:]).map { (Self.nummer($0.key), $0.value.split(separator: "/").map(String.init)) }, uniquingKeysWith: { a, _ in a })
            let ort = try orte(Array(fehlt), hinweise: hinweise)            // findet auch umbenannte und verschobene Dateien
            for n in fehlt.sorted() {
                guard let quelle = ort[n] else { grund = L("Manche Dateien gibt es in deiner Nextcloud nicht mehr. Schau dort im Papierkorb nach."); continue }
                do { _ = try dav("COPY", quelle, kopf: ["Destination": netz.basis + Self.davPfad(p + [quelle.last!]), "Overwrite": "F"]) }
                catch let e as Netz.Status { if e.code != 409, e.code != 412 { grund = meldung(e) } }       // 409: schon im Album
            }
            let jetzt = try inhalt(p, []), offen = alle.filter { jetzt[$0] == nil }.count
            if offen > 0 { throw Fehler("\(anzahl(offen, "Foto ließ", "Fotos ließen")) sich nicht zurückholen, \(alle.count - offen) von \(alle.count) sind im Album. \(grund)") }
        }
        return s.entfernt.count
    }
}
