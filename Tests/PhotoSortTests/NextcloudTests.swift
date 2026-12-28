import Foundation
import Testing
@testable import PhotoSort

/// Spielt eine Nextcloud mit der App „Fotos“ nach. Antworten und Regeln wie in nextcloud/photos lib/Sabre/Album und sabre/dav:
/// DELETE auf ein Foto im Album löst nur den Verweis, DELETE unter files/ löscht wirklich, COPY nimmt nur eigene Dateien an.
private final class FalscheCloud: @unchecked Sendable {
    struct Datei { var pfad: String, besitzer = "anna b", typ = "image/jpeg", mtime = 1_752_150_000, exif: String? = nil, zeit: Int? = nil, breite = 1350, hoehe = 900, bild: URL? = nil, versteckt = false
        var name: String { (pfad as NSString).lastPathComponent } }
    struct Album { var art = "albums", name: String, drin: [Int], filter: [Int] = [], mit: [String] = [], doppelt = false }
    let ich = "anna b", login = "anna@example.de", passwort = "app-geheim"
    var dateien: [Int: Datei] = [:], alben: [Album] = []
    var version = 31, unter = "", fotosApp = true, wartung = false, exifKaputt = false, suche = true, vorschau = true
    var antwortServer: String?, antwortLogin: String?, nochNicht = 1      // Login Flow
    var sperreNach: Int?, gesperrt = false, dannAllesWeg = false, loeschungen = 0, ablehnen: Set<Int> = []
    var server: Testserver!
    var adresse: String { server.adresse + unter }
    var zugang: Zugang { Zugang(url: adresse, nutzer: login, schluessel: passwort) }
    var geloescht: [String] { server.anfragen.filter { $0.methode == "DELETE" }.map(\.pfadKlar) }
    init() throws { server = try Testserver { [unowned self] a in self.antwort(a) } }

    private func xml(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
    private func eintrag(_ teile: [String], ordner: Bool = false, _ felder: [String], _ w: [String: String]) -> String {
        let da = felder.filter { w[$0] != nil }, weg = felder.filter { w[$0] == nil }
        var s = "<d:response><d:href>\(unter)/remote.php/dav/\(teile.map(Netz.kodiert).joined(separator: "/"))\(ordner ? "/" : "")</d:href>"
        if !da.isEmpty { s += "<d:propstat><d:prop>\(da.map { "<\($0)>\(w[$0]!)</\($0)>" }.joined())</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>" }
        if !weg.isEmpty { s += "<d:propstat><d:prop>\(weg.map { "<\($0)/>" }.joined())</d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>" }
        return s + "</d:response>"
    }
    private func multi(_ s: String) -> Testserver.Antwort {
        .text("<?xml version=\"1.0\"?>\n<d:multistatus xmlns:d=\"DAV:\" xmlns:s=\"http://sabredav.org/ns\" xmlns:oc=\"http://owncloud.org/ns\" xmlns:nc=\"http://nextcloud.org/ns\">\(s)</d:multistatus>", "application/xml; charset=utf-8", 207)
    }
    private func davFehler(_ code: Int, _ t: String) -> Testserver.Antwort { .text("<?xml version=\"1.0\"?><d:error xmlns:d=\"DAV:\" xmlns:s=\"http://sabredav.org/ns\"><s:message>\(t)</s:message></d:error>", "application/xml", code) }
    private static let http: DateFormatter = { let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = .gmt; d.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"; return d }()

    private func werte(_ n: Int, _ herkunft: String) -> [String: String] {
        guard let d = dateien[n] else { return [:] }            // Datei weg: Nextcloud liefert dazu keine Angaben
        var w = ["oc:fileid": "\(n)", "nc:file-name": xml(d.name), "nc:hidden": "\(d.versteckt)", "d:getcontenttype": d.typ, "d:getcontentlength": "1000", "d:getlastmodified": Self.http.string(from: Date(timeIntervalSince1970: Double(d.mtime)))]
        if version >= 28 {
            w["nc:metadata-photos-size"] = "<width>\(d.breite)</width><height>\(d.hoehe)</height>"
            if let e = d.exif { w["nc:metadata-photos-exif"] = "<ISOSpeedRatings>100</ISOSpeedRatings><DateTimeOriginal>\(e)</DateTimeOriginal>" + (exifKaputt ? "<Text>\u{1}</Text>" : "") }
            w["nc:metadata-photos-original_date_time"] = "\(d.zeit ?? d.mtime)"
        } else { w["nc:file-metadata-size"] = "{\"width\":\(d.breite),\"height\":\(d.hoehe)}" }
        if version >= 29, d.besitzer == ich { w["nc:photos-collection-file-original-filename"] = xml(d.pfad) }
        if version >= 32 { w["nc:photos-album-file-origin"] = herkunft }
        return w
    }
    private func antwort(_ a: Testserver.Anfrage) -> Testserver.Antwort {
        guard a.pfad.hasPrefix(unter + "/") else { return .text("nicht hier", "text/html", 404) }
        let p = String(a.pfad.dropFirst(unter.count))
        switch p {
        case "/status.php": return .json(["installed": true, "maintenance": wartung, "needsDbUpgrade": false, "version": "\(version).0.4.1", "versionstring": "\(version).0.4", "edition": "", "productname": "Nextcloud"])
        case "/index.php/login/v2":
            guard a.methode == "POST" else { return .json([:], 405) }
            return .json(["poll": ["token": "tok&1", "endpoint": adresse + "/login/v2/poll"], "login": antwortLogin ?? adresse + "/login/v2/flow/xyz"])
        case "/login/v2/poll":
            guard a.formular["token"] == "tok&1" else { return .json([], 404) }
            nochNicht -= 1
            return nochNicht >= 0 ? .json([], 404) : .json(["server": antwortServer ?? adresse, "loginName": login, "appPassword": passwort])
        default: break
        }
        guard a.kopf["authorization"] == Netz.basic(login, passwort) else { return davFehler(401, "Cannot authenticate") }
        if gesperrt { return davFehler(503, "weg") }
        if p == "/ocs/v2.php/cloud/user" { return a.kopf["ocs-apirequest"] == "true" ? .json(["ocs": ["meta": ["statuscode": 200], "data": ["id": ich, "email": login]]]) : .json([:], 412) }
        if p == "/index.php/core/preview" || p.hasPrefix("/index.php/apps/photos/api/v1/preview/") {
            let kern = p.hasSuffix("/core/preview"), n = Int(kern ? a.abfrage["fileId"]! : String(p.split(separator: "/").last!))!
            guard vorschau, let d = dateien[n], !kern || (d.besitzer == ich && a.abfrage["a"] == "1"), let b = d.bild else { return .json([], 404) }
            return .bild(b)
        }
        guard p.hasPrefix("/remote.php/dav/") else { return .json([], 404) }
        return dav(a, p.dropFirst("/remote.php/dav/".count).split(separator: "/").map { String($0).removingPercentEncoding! })
    }
    private func dav(_ a: Testserver.Anfrage, _ t: [String]) -> Testserver.Antwort {
        let body = String(decoding: a.daten, as: UTF8.self)
        func felder(_ s: String) -> [String] { s.matches(of: #/<([a-z]+:[A-Za-z_-]+)\/>/#).map { String($0.1) } }
        if a.methode == "SEARCH" {
            guard suche, t.isEmpty, body.contains("<d:href>/files/anna b</d:href>") else { return davFehler(400, "scope") }
            let ids = body.matches(of: #/<d:literal>(\d+)<\/d:literal>/#).compactMap { Int($0.1) }
            guard ids.count <= 100 else { return davFehler(400, "maximum operator limit") }
            // Freigaben anderer liegen auch in den eigenen Dateien, aber mit fremdem Besitzer
            return multi(ids.compactMap { n in dateien[n].map { eintrag(["files", ich] + $0.pfad.split(separator: "/").map(String.init), ["oc:fileid", "oc:owner-id"], ["oc:fileid": "\(n)", "oc:owner-id": $0.besitzer]) } }.joined())
        }
        if t.first == "files", t.count > 2, t[1] == ich {
            guard let n = dateien.first(where: { $0.value.pfad == "/" + t.dropFirst(2).joined(separator: "/") })?.key else { return davFehler(404, "File not found") }
            switch a.methode {
            case "PROPFIND": return multi(eintrag(t, felder(body), ["oc:fileid": "\(n)", "oc:owner-id": dateien[n]!.besitzer]))
            case "DELETE": dateien[n] = nil; return Testserver.Antwort(code: 204)                          // hier wäre die Datei weg
            case "COPY":
                let z = URL(string: a.kopf["destination"]!)!.path(percentEncoded: true).dropFirst(unter.count + "/remote.php/dav/".count).split(separator: "/").map { String($0).removingPercentEncoding! }
                guard z.count == 5, let i = album(z) else { return davFehler(409, "The destination node is not found") }
                if dateien[n]!.besitzer != ich { return davFehler(403, "Can't add file to album") }
                if alben[i].drin.contains(n) || alben[i].filter.contains(n) { return davFehler(409, "File is already in the folder") }
                alben[i].drin.append(n); return Testserver.Antwort(code: 201)
            default: return davFehler(405, "?")
            }
        }
        guard fotosApp, version >= 25, t.count >= 3, t[0] == "photos", t[1] == ich, ["albums", "sharedalbums"].contains(t[2]) else { return davFehler(404, "nicht da") }
        if t.count == 3 {
            guard a.methode == "PROPFIND" else { return davFehler(403, "?") }
            let f = felder(body), selbst = eintrag(t, ordner: true, f, ["d:resourcetype": "<d:collection/>"])
            if a.kopf["depth"] == "0" { return multi(selbst) }
            return multi(selbst + alben.filter { $0.art == t[2] }.flatMap { $0.doppelt ? [$0, $0] : [$0] }.map { x in
                var w = ["d:resourcetype": "<d:collection/>", "nc:nbItems": "\(x.drin.count + x.filter.count)", "nc:last-photo": "\(x.drin.last ?? -1)", "nc:original-name": xml(x.name),
                         "nc:collaborators": x.mit.map { "<nc:collaborator><id>\($0)</id><label>\($0)</label><type>0</type></nc:collaborator>" }.joined()]
                if version >= 32 { w["nc:filters"] = x.filter.isEmpty ? "" : "{\"dateRange\":{}}" }
                return eintrag(t + [x.name], ordner: true, f, w)
            }.joined())
        }
        guard let i = album(t) else { return davFehler(404, "Album") }
        if t.count == 4 {
            if a.methode == "DELETE" { alben.remove(at: i); return Testserver.Antwort(code: 204) }          // das ganze Album wäre weg
            let f = felder(body)
            return multi(eintrag(t, ordner: true, f, [:]) + (alben[i].drin.map { ($0, "user") } + alben[i].filter.map { ($0, "filters") }).map { n, h in eintrag(t + ["\(n)-\(dateien[n]?.name ?? "weg.jpg")"], f, werte(n, h)) }.joined())
        }
        guard let n = Int(t[4].prefix { $0 != "-" }), let d = dateien[n], t[4] == "\(n)-\(d.name)", alben[i].drin.contains(n) || alben[i].filter.contains(n) else { return davFehler(404, "Foto") }
        if a.methode == "GET" { return d.bild.map { .bild($0) } ?? davFehler(404, "Bild") }
        guard a.methode == "DELETE" else { return davFehler(405, "?") }
        if ablehnen.contains(n) { return davFehler(500, "Datenbank") }
        if let s = sperreNach, loeschungen >= s { gesperrt = dannAllesWeg; return davFehler(503, "weg") }
        loeschungen += 1; alben[i].drin.removeAll { $0 == n }; return Testserver.Antwort(code: 204)
    }
    private func album(_ t: [String]) -> Int? { alben.firstIndex { $0.art == t[2] && $0.name == t[3] } }
}

extension Alle { @Suite final class NextcloudTests {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-nextcloud-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private func quelle(_ c: FalscheCloud) -> Nextcloud { Nextcloud(c.zugang, gemerkt: { _ in }) }
    private func text(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return meldung(error) } }
    private let still: Melde = { _, _, _ in }

    /// Eigene Fotos 1 bis 4 mit schwierigen Namen, 5 gehört Ben, 6 ist ein Video, 7 ein Film zu einem Live Photo
    private func cloud(_ version: Int = 31) throws -> FalscheCloud {
        let c = try FalscheCloud(); c.version = version
        c.dateien = [1: .init(pfad: "/Fotos/Ärger 100% #1.jpg", exif: "2024:05:01 12:00:03"), 2: .init(pfad: "/Fotos/a+b & c?.jpg", breite: 900, hoehe: 1200),
                     3: .init(pfad: "/IMG_20230102_030405.jpg", zeit: 1_672_628_645), 4: .init(pfad: "/Fotos/4.heic", typ: "image/heic", exif: "0000:00:00 00:00:00"),
                     5: .init(pfad: "/Von Ben/5.jpg", besitzer: "ben"), 6: .init(pfad: "/film.mp4", typ: "video/mp4"), 7: .init(pfad: "/live.mov", typ: "image/quicktime", versteckt: true)]
        c.alben = [.init(name: "Süd & Ost 50% #2", drin: [1, 2, 3, 4, 5, 6, 7], mit: ["ben"]), .init(name: "Leer", drin: []),
                   .init(art: "sharedalbums", name: "Bens Album (ben)", drin: [5]), .init(art: "sharedalbums", name: "Gemeinsam (ben)", drin: [5, 1])]
        return c
    }
    private func album(_ q: Nextcloud, _ name: String = "Süd & Ost 50% #2") throws -> AlbumInfo { try #require(try q.alben().first { $0.name == name }) }

    // MARK: Anmelden

    @Test func anmeldenImBrowser() throws {
        let c = try cloud(); c.unter = "/wolke"; c.antwortServer = c.server.adresse        // der Proxy verschweigt den Unterpfad
        let gezeigt = Kasten<URL?>(nil)
        let z = try Nextcloud.anmelden(Zugang(url: c.adresse + "/index.php/apps/photos"), zeige: { u, code in gezeigt.aendere { $0 = u }; #expect(code == nil) }, weiter: { true })
        #expect(z == c.zugang && gezeigt.wert?.absoluteString == c.adresse + "/login/v2/flow/xyz")
        #expect(c.server.anfragen.allSatisfy { $0.kopf["user-agent"] == "PhotoSort" })
        #expect(c.server.anfragen.filter { $0.pfad.hasSuffix("/poll") }.allSatisfy { $0.kopf["authorization"] == nil })
        #expect(try quelle(c).alben().count == 4)
    }
    @Test func anmeldenGehtSchief() throws {
        let c = try cloud(), los: (String) -> String = { u in self.text { _ = try Nextcloud.anmelden(Zugang(url: u), zeige: { _, _ in }, weiter: { true }) } }
        c.nochNicht = 0; c.fotosApp = false; #expect(los(c.adresse).contains("fehlt die App „Fotos“"))
        c.antwortLogin = "https://boese.example/login/v2/flow/xyz"; #expect(los(c.adresse).contains("boese.example")); c.antwortLogin = nil
        c.version = 24; #expect(los(c.adresse).contains("ab Nextcloud 25")); c.version = 31
        c.wartung = true; #expect(los(c.adresse).contains("Wartungsmodus"))
        let fremd = try Testserver { _ in .text("<html></html>", "text/html") }
        #expect(los(fremd.adresse).contains("keine Nextcloud"))
        #expect(!c.server.anfragen.contains { $0.kopf["authorization"] != nil && !$0.pfad.contains("cloud/user") && !$0.pfad.contains("/photos/") })
    }
    @Test func anmeldenAbbrechen() throws {
        let c = try cloud(), n = Kasten(0); c.nochNicht = 1000
        #expect(throws: Abgebrochen.self) { _ = try Nextcloud.anmelden(Zugang(url: c.adresse), zeige: { _, _ in }, weiter: { n.aendere { $0 += 1; return $0 } < 14 }) }
    }
    @Test func adressenBleibenBeimServer() throws {
        let f = { (a: String, b: String) in try Nextcloud.eigene(a, b) }
        #expect(try f("http://cloud.de/nc/login/v2/poll", "https://cloud.de/nc") == "https://cloud.de/nc/login/v2/poll")          // kein Rückfall auf http
        #expect(try f("https://Cloud.de/login/v2/poll", "http://cloud.de") == "https://Cloud.de/login/v2/poll")
        #expect(try f("https://cloud.de/login/v2/poll", "https://cloud.de:8443") == "https://cloud.de:8443/login/v2/poll")
        for (a, b) in [("https://cloud.de.boese.de/login", "https://cloud.de"), ("https://a@cloud.de/login", "https://cloud.de"), ("file:///login", "https://cloud.de"), ("https://cloud.de/x/login", "https://cloud.de/nc"),
                       ("https://cloud.de/nc/%2e%2e/login", "https://cloud.de/nc"), ("javascript:alert(1)", "https://cloud.de"), ("", "https://cloud.de")] { #expect(throws: Fehler.self) { _ = try f(a, b) } }
    }
    @Test func falschesPasswort() throws {
        let c = try cloud(), q = Nextcloud(Zugang(url: c.adresse, nutzer: c.login, schluessel: "falsch-geheim"), gemerkt: { _ in })
        let t = text { _ = try q.alben() }
        #expect(t.contains("lehnt die Anmeldung ab") && !t.contains("falsch-geheim"))
    }

    // MARK: Lesen

    @Test(arguments: [25, 28, 31, 32]) func alben(version: Int) throws {
        let c = try cloud(version); c.alben.append(.init(name: "Zweimal", drin: [1], doppelt: true))
        if version >= 32 { c.alben.append(.init(name: "Nur Filter", drin: [], filter: [2, 3])) }
        let l = try quelle(c).alben(), a = Dictionary(uniqueKeysWithValues: l.map { ($0.name, $0) })
        #expect(l.count == (version >= 32 ? 6 : 5) && l.allSatisfy { Kennung.gueltig($0.id) } && Set(l.map(\.id)).count == l.count)
        let s = try #require(a["Süd & Ost 50% #2"]); #expect(s.anzahl == 7 && s.titelbild == "7" && s.geteilt && s.aenderbar)
        #expect(a["Leer"]?.titelbild == nil && a["Leer"]?.geteilt == false)
        #expect(a["Bens Album (ben)"]?.aenderbar == false && a["Bens Album (ben)"]?.geteilt == true)
        #expect(a["Gemeinsam (ben)"]?.aenderbar == true && a["Zweimal"]?.aenderbar == false)
        if version >= 32 { #expect(a["Nur Filter"]?.aenderbar == false) }
        c.fotosApp = false; #expect(text { _ = try quelle(c).alben() }.contains("fehlt die App „Fotos“"))
    }
    @Test(arguments: [25, 31]) func fotos(version: Int) throws {
        let c = try cloud(version), q = quelle(c)
        let f = try q.fotos(album(q), alt: [:], melde: still), nach = Dictionary(uniqueKeysWithValues: f.map { (Nextcloud.nummer($0.id), $0) })
        #expect(Set(nach.keys) == ["1", "2", "3", "4", "5"] && f.allSatisfy { Kennung.gueltig($0.id) && $0.bytes == 1000 })
        #expect(nach["1"]?.name == "Ärger 100% #1.jpg" && nach["2"]?.name == "a+b & c?.jpg" && nach["2"]?.breite == 900 && nach["2"]?.hoehe == 1200)
        #expect(nach["1"]?.pfad == "photos/anna b/albums/Süd & Ost 50% #2/1-Ärger 100% #1.jpg")
        #expect(nach["2"]?.zeit == "2025-07-10T12:20:00Z" && nach["4"]?.zeit == "2025-07-10T12:20:00Z")
        if version >= 28 { #expect(nach["1"]?.zeit == "2024-05-01T12:00:03" && nach["3"]?.zeit == "2023-01-02T03:04:05") }
        // Die Kennung bleibt gleich, bis sich die Datei ändert
        #expect(try q.fotos(album(q), alt: [:], melde: still) == f)
        c.dateien[1]!.mtime += 60; #expect(try !q.fotos(album(q), alt: [:], melde: still).contains { $0.id == nach["1"]!.id })
        #expect(throws: Abgebrochen.self) { _ = try q.fotos(album(q), alt: [:]) { _, _, _ in throw Abgebrochen() } }
        // Unlesbare EXIF-Texte kosten nur die Aufnahmezeit
        c.exifKaputt = true; #expect(try q.fotos(album(q), alt: [:], melde: still).count == 5)
    }
    @Test func antwortenLesen() throws {
        func m(_ s: String) throws -> [Nextcloud.Eintrag] { try Nextcloud.multistatus(Data("<?xml version=\"1.0\"?><x:multistatus xmlns:x=\"DAV:\" xmlns:o=\"http://owncloud.org/ns\">\(s)</x:multistatus>".utf8)) }
        let l = try m("""
            <x:response><x:href>/nc/remote.php/dav//photos/a%20b/albums/%C3%84%2520%23/</x:href><x:propstat><x:prop><o:fileid>5</o:fileid></x:prop><x:status>HTTP/1.1 200 OK</x:status></x:propstat>
            <x:propstat><x:prop><o:owner-id>nein</o:owner-id></x:prop><x:status>HTTP/1.1 403 Forbidden</x:status></x:propstat></x:response>
            <x:response><x:href>/nc/remote.php/dav/photos/x</x:href><x:status>HTTP/1.1 507 Insufficient Storage</x:status></x:response>
            """)
        #expect(l.count == 1 && l[0].teile == ["photos", "a b", "albums", "Ä%20#"] && l[0].nummer == "5" && l[0].text("oc:owner-id") == nil)
        #expect(throws: Nextcloud.Kaputt.self) { _ = try Nextcloud.multistatus(Data("<d:multistatus xmlns:d=\"DAV:\"><d:response>".utf8)) }
        #expect(throws: Nextcloud.Kaputt.self) { _ = try Nextcloud.multistatus(Data("<!DOCTYPE x [<!ENTITY e SYSTEM \"file:///etc/hosts\">]><d:multistatus xmlns:d=\"DAV:\">&e;</d:multistatus>".utf8)) }
    }
    @Test func vorschau() throws {
        let c = try cloud(), q = quelle(c), gross = ort.appendingPathComponent("gross.jpg"), klein = ort.appendingPathComponent("klein.jpg")
        try Testbilder.schreibe(Testbilder.bild(szene: 1, variante: 0, breite: 4096, hoehe: 2731).0, gross, zeit: "2024:01:01 00:00:00", richtung: 6)
        try Testbilder.schreibe(Testbilder.bild(szene: 1, variante: 0, breite: 1024, hoehe: 683).0, klein, zeit: "2024:01:01 00:00:00")
        c.dateien[1]!.bild = klein; c.dateien[2]!.bild = gross; c.dateien[5]!.bild = klein
        let f = Dictionary(uniqueKeysWithValues: try q.fotos(album(q), alt: [:], melde: still).map { (Nextcloud.nummer($0.id), $0) }), a = try album(q)
        func masse(_ n: String) throws -> (Int?, Int?) { let (d, e) = try q.vorschau(f[n]!, a.id), u = ort.appendingPathComponent("v.\(e)"); try d.write(to: u); let x = Bilddatei.lies(u); return (x.breite, x.hoehe) }
        #expect(try masse("1") == (1024, 683) && masse("5") == (1024, 683))      // 5 gehört Ben und kommt über die App „Fotos“
        #expect(try masse("2").1 == 2048)                                      // verkleinert und aufgerichtet
        c.vorschau = false; #expect(try masse("2").1 == 2048)                    // Original aus dem Album
        #expect(throws: (any Error).self) { _ = try q.vorschau(f["3"]!, a.id) }
        c.vorschau = true; c.alben[0].drin = [1]; #expect(try q.titelbild(album(q)).width == 1024)
        #expect(throws: Fehler.self) { _ = try q.titelbild(album(q, "Leer")) }
    }

    // MARK: Entfernen und Zurückholen

    @Test func nurAlbumAdressenLassenSichEntfernen() throws {
        try Nextcloud.nurAlbumFoto(["photos", "anna b", "albums", "Süd", "12-a.jpg"], nutzer: "anna b")
        try Nextcloud.nurAlbumFoto(["photos", "anna b", "sharedalbums", "Süd (ben)", "12-a.jpg"], nutzer: "anna b")
        for t in [["files", "anna b", "Fotos", "Süd", "12-a.jpg"], ["files", "anna b", "12-a.jpg"], ["photos", "anna b", "albums", "Süd"], ["photos", "anna b", "albums", "Süd", ""], ["photos", "anna b", "albums", "Süd", "a.jpg"],
                  ["photos", "anna b", "albums", "..", "12-a.jpg"], ["photos", "anna b", "albums", "Süd", "12-/../../x"], ["photos", "ben", "albums", "Süd", "12-a.jpg"], ["photos", "anna b", "places", "Süd", "12-a.jpg"],
                  ["trashbin", "anna b", "albums", "Süd", "12-a.jpg"], ["photos", "anna b", "albums", "12-a.jpg"], []] { #expect(throws: Fehler.self) { try Nextcloud.nurAlbumFoto(t, nutzer: "anna b") } }
    }
    @Test(arguments: [25, 31, 32], [true, false]) func entfernenUndZurueckholen(version: Int, suche: Bool) throws {
        let c = try cloud(version); c.suche = suche; c.unter = "/wolke"; c.ablehnen = [3]
        if version >= 32 { c.alben[0].filter = [4]; c.alben[0].drin.removeAll { $0 == 4 } }
        let q = quelle(c), a = try album(q), f = try q.fotos(a, alt: [:], melde: still), vorher = c.dateien.count
        let r = try q.entfernen(a.id, f), e = Dictionary(uniqueKeysWithValues: r.map { (Nextcloud.nummer($0.id), $0) })
        #expect(r.count == 5 && c.dateien.count == vorher && c.alben.count == 4)
        #expect(c.geloescht.allSatisfy { $0.hasPrefix("/wolke/remote.php/dav/photos/anna b/albums/Süd & Ost 50% #2/") })
        #expect(e["5"]?.fehler?.contains("gehört jemand anderem") == true && c.alben[0].drin.contains(5))
        if version == 25, !suche {                                              // ohne bekannten Ort bleibt alles im Album
            #expect(r.allSatisfy { $0.fehler != nil } && c.geloescht.isEmpty); return
        }
        #expect(e["1"]?.fehler == nil && e["1"]?.nach == "files/anna b/Fotos/Ärger 100% #1.jpg" && e["2"]?.fehler == nil && e["3"]?.fehler != nil && c.alben[0].drin.contains(3))
        if version >= 32 { #expect(e["4"]?.fehler?.contains("Filter") == true) }

        // Mit einem neuen Objekt, wie nach einem Neustart
        let weg = r.filter { $0.fehler == nil }, s = Sicherung(album_id: a.id, album: a.name, entfernt: weg.map(\.id), verschoben: Dictionary(uniqueKeysWithValues: weg.map { ($0.id, $0.nach!) }))
        if suche { c.dateien[1]!.pfad = "/Neu/umbenannt.jpg" }                  // inzwischen verschoben
        #expect(try quelle(c).zurueckholen(s) == weg.count && quelle(c).zurueckholen(s) == weg.count)
        #expect(Set(c.alben[0].drin + c.alben[0].filter) == [1, 2, 3, 4, 5, 6, 7] && c.dateien.count == vorher)
        // Eine andere Datei am alten Platz kommt nie ins Album
        _ = try quelle(c).entfernen(a.id, [f.first { $0.name.hasPrefix("a+b") }!])
        c.dateien[2] = nil; c.dateien[99] = .init(pfad: "/Fotos/a+b & c?.jpg")
        #expect(text { _ = try quelle(c).zurueckholen(s) }.contains("Papierkorb") && !c.alben[0].drin.contains(99))
    }
    @Test(arguments: [false, true]) func verbindungReisstAb(allesWeg: Bool) throws {
        let c = try cloud(), q = quelle(c), a = try album(q), f = try q.fotos(a, alt: [:], melde: still).filter { !$0.id.hasPrefix("5-") }
        c.sperreNach = 2; c.dannAllesWeg = allesWeg
        let r = try q.entfernen(a.id, f)
        // Das dritte ist unklar. Lässt sich nachsehen, steht es als Fehler da, sonst gehört es vorsichtshalber in die Sicherung.
        #expect(r.map { $0.fehler == nil } == [true, true, allesWeg, false])
        c.gesperrt = false; c.loeschungen = 0; c.sperreNach = 0
        if allesWeg { #expect(throws: Fehler.self) { _ = try q.entfernen(a.id, f.filter { x in r.contains { $0.id == x.id && $0.fehler != nil } }) } }
        c.gesperrt = false; #expect(try q.zurueckholen(Sicherung(album_id: a.id, album: "", entfernt: r.filter { $0.fehler == nil }.map(\.id))) == (allesWeg ? 3 : 2))
        #expect(Set(c.alben[0].drin) == [1, 2, 3, 4, 5, 6, 7])
    }
    @Test func serverWeg() throws {
        var c: FalscheCloud? = try cloud(); let z = c!.zugang; c = nil
        let q = Nextcloud(z, gemerkt: { _ in })
        #expect(text { _ = try q.alben() }.contains("nicht erreichbar"))
        #expect(throws: Fehler.self) { _ = try q.entfernen("nextcloud_x_y", [Foto(id: "1-1", name: "", zeit: "")]) }
    }
    @Test func umleitungWirdNichtBefolgt() throws {
        let c = try cloud(), ziel = c.adresse
        let s = try Testserver { a in a.pfad.hasPrefix("/ocs/") ? .json(["ocs": ["data": ["id": "anna b"]]]) : Testserver.Antwort(code: 307, kopf: ["Location": ziel + a.pfad]) }
        #expect(throws: (any Error).self) { _ = try Nextcloud(Zugang(url: s.adresse, nutzer: c.login, schluessel: c.passwort), gemerkt: { _ in }).alben() }
        #expect(c.server.anfragen.allSatisfy { $0.kopf["authorization"] == nil })
    }

    @Test(arguments: [25, 31]) func ganzerAblauf(version: Int) throws {
        let c = try cloud(version), o = ort.appendingPathComponent("bilder")
        try Testbilder.ordner(o, serien: [3, 3])
        let namen = try FileManager.default.contentsOfDirectory(atPath: o.path).sorted()
        c.dateien = Dictionary(uniqueKeysWithValues: namen.enumerated().map { ($0 + 10, .init(pfad: "/Fotos/\($1)", exif: "2025:07:10 09:12:0\($0)", bild: o.appendingPathComponent($1))) })
        c.dateien[17]!.besitzer = "ben"
        c.alben = [.init(name: "Sommer", drin: Array(10..<18))]
        let q = quelle(c), a = try album(q, "Sommer"), b = try Ablauf.abgleichen(q, a, still)
        let fotos = try #require(try b.album()).fotos
        #expect(fotos.count == 8 && b.hinweis == nil && fotos.allSatisfy { b.bild($0.id) != nil })
        let r = try Ablauf.anwenden(q, b, Set(fotos.filter { ["10-", "11-", "17-"].contains(String($0.id.prefix(3))) }.map(\.id)), schutz: [])
        #expect(r.entfernt == 2 && r.fehler.count == 1 && Set(c.alben[0].drin) == Set(12..<18) && c.dateien.count == 8)
        #expect(try b.album()?.fotos.count == 6)
        let s = try #require(try FileManager.default.contentsOfDirectory(at: b.sicherungen, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
        #expect(try JSONDatei.lies(Sicherung.self, s)?.verschoben?.values.allSatisfy { $0.hasPrefix("files/anna b/Fotos/") } == true)
        #expect(try Ablauf.zurueckholen(quelle(c), b, s) == 2 && Set(c.alben[0].drin) == Set(10..<18))
        #expect(try Set(b.album()!.fotos.map(\.id)) == Set(fotos.map(\.id)))
        #expect(c.geloescht.count == 2 && c.geloescht.allSatisfy { $0.hasPrefix("/remote.php/dav/photos/anna b/albums/Sommer/") })
    }
} }
