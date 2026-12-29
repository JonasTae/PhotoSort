import CoreGraphics
import CryptoKit
import FileProvider
import Foundation
import Network

/// Jeder hinzugefügte Ordner erscheint wie ein Album. Aussortierte Fotos kommen in den Unterordner "Aussortiert",
/// sie werden nie überschrieben und nur gelöscht, wenn das ausdrücklich gewählt ist. Zurückholen legt sie wieder an ihren alten Platz.
final class Ordner: Quelle, @unchecked Sendable {
    private static let gedreht = L("Bei JPEG-Dateien ändert sich nur die Angabe zur Ausrichtung in der Datei, die Bildqualität bleibt gleich. Andere Dateien bleiben unverändert und sind nur hier gedreht.")
    private static let mitDabei = L("Das gilt auch für RAW-Dateien, Live-Photo-Videos und Bearbeitungen (XMP und AAE), die zu einem Foto gehören.")
    private static let aussortieren = L("Aussortierte Fotos kommen in den Unterordner „Aussortiert“. Gelöscht werden sie nur, wenn du das beim Anwenden ausdrücklich wählst.") + " " + mitDabei
    private static let dazu = L("Es kommt als neue Datei neben das ursprüngliche Foto.")
    private static let weitere: [Aktion: String] = [
        .papierkorb: L("Die Dateien kommen in den Papierkorb deines Mac. Zurückholen kannst du sie nur dort, solange du ihn nicht leerst. Netzlaufwerke haben oft keinen Papierkorb, dann bleiben die Fotos, wo sie sind.") + " " + mitDabei,
        .loeschen: L("Die Dateien werden sofort gelöscht, ohne Umweg über den Papierkorb. Das lässt sich nicht rückgängig machen.") + " " + mitDabei]
    /// Austauschbar, damit Tests nichts in den echten Papierkorb legen
    static var inPapierkorb: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    static let steckbrief = Steckbrief(name: L("Ordner"), symbol: "folder", unter: L("Mac, Netzlaufwerk oder Cloud-Ordner"),
        text: L("Vergleicht Fotos aus einem Ordner, auf Wunsch mit Unterordnern. Das geht auch mit iCloud Drive, Google Drive, Dropbox und OneDrive, wenn sie im Finder erscheinen, und mit Netzlaufwerken. Fotos, die nur online liegen, lädt dein Mac beim Öffnen. Jeder Ordner erscheint wie ein Album."),
        aktion: .ordner, wo: L("Im Ordner"), grenze: aussortieren, drehen: gedreht, neu: dazu, ordner: true, weitere: weitere)
    static let synology = Steckbrief(name: "Synology", symbol: "externaldrive.connected.to.line.below", unter: L("Fotoordner auf dem NAS"),
        text: L("""
        Verbinde zuerst den Fotoordner mit deinem Mac:
        1. Klicke im Finder oben auf „Gehe zu“ und dann auf „Mit Server verbinden“.
        2. Gib smb:// und die Adresse deines NAS ein, zum Beispiel smb://192.168.178.20. Melde dich mit deinem Synology-Konto an.
        3. Nimm „home“ für deine eigenen Fotos oder „photo“ für die gemeinsamen.
        4. Wähle hier den Ordner „Photos“ in „home“ oder den Ordner „photo“, gern auch einen Unterordner.
        """), aktion: .ordner, wo: L("Auf dem NAS"),
        grenze: L("Du siehst hier nur Ordner. Alben aus Synology Photos erscheinen nicht. \(aussortieren) Synology Photos kann die aussortierten dort weiter anzeigen."), drehen: gedreht, neu: dazu, ordner: true, weitere: weitere)
    static let qnap = Steckbrief(name: "QNAP", symbol: "externaldrive.connected.to.line.below", unter: L("Fotoordner auf dem NAS"),
        text: L("""
        Verbinde zuerst den Fotoordner mit deinem Mac:
        1. Klicke im Finder oben auf „Gehe zu“ und dann auf „Mit Server verbinden“.
        2. Gib smb:// und die Adresse deines NAS ein, zum Beispiel smb://192.168.178.20. Melde dich mit deinem QNAP-Konto an.
        3. Nimm „Multimedia“ für die gemeinsamen Fotos oder „home“ für deine private Sammlung.
        4. Wähle hier diesen Ordner oder einen Unterordner.
        """), aktion: .ordner, wo: L("Auf dem NAS"),
        grenze: L("Du siehst hier nur Ordner. Alben aus QuMagie erscheinen nicht. \(aussortieren) QuMagie kann die aussortierten dort weiter anzeigen."), drehen: gedreht, neu: dazu, ordner: true, weitere: weitere)

    let id: QuellenID                    // .ordner, .synology oder .qnap
    let parallel = 4
    let liste: [String: EinstellungenDatei.OrdnerEintrag]
    private let daten = Ablage.daten
    init(_ liste: [String: EinstellungenDatei.OrdnerEintrag], _ id: QuellenID = .ordner) { self.liste = liste; self.id = id }

    /// Je nach Sprache. Nicht durchsucht werden beide, auch in Unterordnern, damit nach einem Wechsel nichts Aussortiertes wieder auftaucht.
    static var aussortiert: String { L("Aussortiert") }
    static let aussortiertNamen: Set = ["Aussortiert", "Rejected"]
    private static let endungen: Set = ["jpg", "jpeg", "png", "webp", "heic", "heif", "avif", "tif", "tiff", "bmp", "gif"]
    private static let pakete = [".photoslibrary", ".aplibrary", ".photolibrary", ".lrdata", ".lrcat-data", ".app"]
    static func paket(_ name: String) -> Bool { let n = name.lowercased(); return pakete.contains { n.hasSuffix($0) } }

    /// Was Synology, QNAP und Windows selbst anlegen: Vorschaubilder, Papierkörbe und Schnappschüsse. Namen mit Punkt am Anfang fallen ohnehin weg, etwa ".@__thumb".
    private static let systemordner: Set = ["@eadir", "#recycle", "#snapshot", "@recycle", "@recently-snapshot", "@__thumb", "$recycle.bin", "system volume information"]

    /// `online`: Der Inhalt liegt nicht auf dem Mac. `platzhalter`: Statt der Datei liegt hier nur ".Name.icloud", so machte es iCloud Drive früher.
    struct Datei { var pfad: String; var rel: String; var bytes: Int; var zeit: Int; var online = false; var platzhalter = false }

    private static func sha(_ s: String, _ n: Int) -> String {
        String(Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(n))
    }
    /// Bleibt gleich, solange Ort und Inhalt gleich sind. Ein bearbeitetes Foto gilt als neu.
    static func kennung(_ rel: String, _ bytes: Int, _ zeit: Int) -> String { sha("\(rel)|\(bytes)|\(zeit)", 24) }
    static func albumKennung(_ pfad: String, _ art: QuellenID = .ordner) -> String { "\(art.rawValue)_" + sha(pfad, 20) }

    // MARK: Dateien finden

    private static func stand(_ pfad: String) -> stat? { var s = stat(); return lstat(pfad, &s) == 0 ? s : nil }
    /// nil, wenn es die Datei sicher nicht gibt. Antwortet das Laufwerk nicht, ist das ein Fehler.
    private static func datei(_ wurzel: String, _ rel: String) throws -> Datei? {
        let p = wurzel + "/" + rel
        if let s = stand(p) { return Datei(pfad: p, rel: rel, bytes: Int(s.st_size), zeit: s.st_mtimespec.tv_sec, online: Cloud.hier.nurOnline(p, s)) }
        guard errno == ENOENT || errno == ENOTDIR else { throw Cloud.posix(errno) }
        let q = platzhalter(p)
        guard let s = stand(q) else { if errno == ENOENT || errno == ENOTDIR { return nil }; throw Cloud.posix(errno) }
        // Im Platzhalter steht, wie groß die Datei ist
        let d = (try? Data(contentsOf: URL(fileURLWithPath: q))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        return Datei(pfad: p, rel: rel, bytes: d?["NSURLFileSizeKey"] as? Int ?? 0, zeit: s.st_mtimespec.tv_sec, online: true, platzhalter: true)
    }
    private static func platzhalter(_ p: String) -> String { let n = p as NSString; return n.deletingLastPathComponent + "/." + n.lastPathComponent + ".icloud" }

    /// Alle Bilddateien. Verstecktes, Verknüpfungen, Kataloge, Systemordner und "Aussortiert" bleiben weg. Ruft `f` auf, bis es false liefert.
    /// Fotos werden dabei nie geladen. Mit `laden: false` auch keine Ordnerinhalte: Was fehlt, wird übergangen, und das Ergebnis ist false.
    @discardableResult
    static func dateien(_ wurzel: String, unterordner: Bool, laden: Bool = true, _ f: (Datei) throws -> Bool) throws -> Bool {
        try Cloud.mitLaden(laden) {
            guard let anfang = stand(wurzel) else { throw Fehler("Der Ordner \(wurzel) ist nicht erreichbar.") }
            let weg = Fehler("Die Verbindung zum Ordner \(wurzel) ist abgebrochen. Versuche es noch einmal.")
            var offen = [""], alles = true
            while let rel = offen.popLast() {
                let hier = rel.isEmpty ? wurzel : wurzel + "/" + rel
                if !laden, let s = stand(hier), Cloud.hier.nurOnline(hier, s) { alles = false; continue }
                let namen: [String]
                do { namen = try FileManager.default.contentsOfDirectory(atPath: hier).sorted() } catch {
                    let code = Cloud.code(error)
                    if code == EDEADLK, !laden { alles = false; continue }
                    if rel.isEmpty { throw Fehler("Der Ordner \(wurzel) ist nicht erreichbar.") }
                    if [EACCES, EPERM, ENOENT, ENOTDIR].contains(code) { continue }       // darf man nicht lesen oder ist gerade verschwunden
                    if laden { throw weg }
                    alles = false; continue
                }
                let da = Set(namen)
                for var n in namen {
                    if n.hasPrefix(".") {
                        guard n.hasSuffix(".icloud"), n.count > 8 else { continue }
                        n = String(n.dropFirst().dropLast(7))
                        if da.contains(n) || !endungen.contains((n as NSString).pathExtension.lowercased()) { continue }
                        if let d = try? datei(wurzel, rel.isEmpty ? n : rel + "/" + n), d.platzhalter, try !f(d) { return alles }
                        continue
                    }
                    let r = rel.isEmpty ? n : rel + "/" + n, p = wurzel + "/" + r
                    guard let s = stand(p) else {
                        // Eine einzelne Datei kann gerade verschwinden. Sonst fehlten Fotos, ohne dass es jemand merkt.
                        if errno != ENOENT { if laden { throw weg }; alles = false }
                        continue
                    }
                    if s.st_mode & S_IFMT == S_IFDIR {
                        if unterordner, !paket(n), !systemordner.contains(n.lowercased()), !aussortiertNamen.contains(n) { offen.append(r) }
                    } else if s.st_mode & S_IFMT == S_IFREG, endungen.contains((n as NSString).pathExtension.lowercased()) {
                        if try !f(Datei(pfad: p, rel: r, bytes: Int(s.st_size), zeit: s.st_mtimespec.tv_sec, online: Cloud.hier.nurOnline(p, s))) { return alles }
                    }
                }
            }
            // Ein getrenntes Netzlaufwerk sieht sonst aus wie ein leerer Ordner
            guard let ende = stand(wurzel), ende.st_dev == anfang.st_dev else { throw weg }
            return alles
        }
    }

    /// Prüft einen neuen Ordner und liefert Kennung und Eintrag
    static func pruefe(_ url: URL, unterordner: Bool, art: QuellenID = .ordner) throws -> (String, EinstellungenDatei.OrdnerEintrag) {
        guard let echt = realpath(url.path, nil) else { throw Fehler("Diesen Ordner gibt es nicht, oder er ist nicht erreichbar.") }
        let p = String(cString: echt); free(echt)
        if p.split(separator: "/").contains(where: { paket(String($0)) }) { throw Fehler("Das ist die Mediathek eines anderen Programms. Alben aus der Fotos-App öffnest du über die Bildquelle Fotos-App.") }
        if p == Ablage.wurzel.path || p.hasPrefix(Ablage.wurzel.path + "/") { throw Fehler("In diesem Ordner liegen die Arbeitsdaten von PhotoSort.") }
        func hat(_ unter: Bool) throws -> Bool { var da = false; try dateien(p, unterordner: unter) { _ in da = true; return false }; return da }
        if try !hat(unterordner) {
            if !unterordner, try hat(true) { throw Fehler("Hier liegen Fotos nur in Unterordnern. Schalte „Mit Unterordnern“ ein.") }
            throw Fehler("In diesem Ordner sind keine Fotos.")
        }
        return (albumKennung(p, art), .init(pfad: p, unterordner: unterordner, art: art == .ordner ? nil : art))
    }

    /// Für hineingezogene Ordner. `beides`: Fotos liegen direkt darin und auch in Unterordnern, dann entscheidet der Mensch.
    static func blick(_ url: URL) throws -> (id: String, eintrag: EinstellungenDatei.OrdnerEintrag, beides: Bool) {
        let (id, e) = try pruefe(url, unterordner: true)
        var direkt = false, tiefer = false
        try dateien(e.pfad, unterordner: false) { _ in direkt = true; return false }
        try dateien(e.pfad, unterordner: true) { d in tiefer = d.rel.contains("/"); return !tiefer }
        return (id, .init(pfad: e.pfad, unterordner: tiefer), direkt && tiefer)
    }

    private func eintrag(_ album: String) throws -> EinstellungenDatei.OrdnerEintrag {
        guard let e = liste[album] else { throw Fehler("Dieser Ordner steht nicht mehr in der Liste.") }
        return e
    }

    // MARK: Alben

    static var frist = 8.0                                       // so lange darf die Übersicht auf ein Laufwerk warten
    private static let haengt = Kasten<Set<String>>([])          // Ordner, bei denen noch eine frühere Abfrage feststeckt
    private struct Blick { var n = 0, neu: Datei?, lokal: Datei?, alles = false, da = true, fertig = false }

    /// Läuft bei jedem Start: lädt nie etwas aus der Cloud und wartet nie lange auf ein Netzlaufwerk
    func alben() throws -> [AlbumInfo] {
        let gruppe = DispatchGroup(), halt = Kasten(false)
        let blicke = liste.map { aid, e in
            let k = Kasten(Blick())
            if Self.haengt.wert.contains(e.pfad) { k.aendere { $0.da = false }; return (aid, e, k) }
            gruppe.enter()
            Thread.detachNewThread {                             // eigener Faden, weil er hängen bleiben kann
                var alles = false, da = true
                do {
                    alles = try Self.dateien(e.pfad, unterordner: e.unterordner, laden: false) { d in
                        k.aendere { b in
                            b.n += 1
                            if d.zeit > b.neu?.zeit ?? .min { b.neu = d }
                            if !d.online, d.zeit > b.lokal?.zeit ?? .min { b.lokal = d }
                        }
                        return !halt.wert
                    }
                } catch { da = false }
                k.aendere { $0.alles = alles && !halt.wert; $0.da = da; $0.fertig = true; Self.haengt.aendere { _ = $0.remove(e.pfad) } }
                gruppe.leave()
            }
            return (aid, e, k)
        }
        if gruppe.wait(timeout: .now() + Self.frist) == .timedOut {
            halt.aendere { $0 = true }
            for (_, e, k) in blicke { k.aendere { b in if !b.fertig { b.da = b.n > 0; Self.haengt.aendere { _ = $0.insert(e.pfad) } } } }
        }
        return blicke.map { aid, e, k in
            let b = k.wert
            // Unvollständig gezählt: Dann gilt mindestens, was beim letzten Öffnen da war
            let n = b.alles ? b.n : max(b.n, gemerkt(aid)?.fotos.count ?? 0)
            return AlbumInfo(id: aid, quelle: id, name: (e.pfad as NSString).lastPathComponent, anzahl: n, titelbild: (b.lokal ?? b.neu)?.pfad,
                             geaendert: b.neu.map { Zeit.iso(Date(timeIntervalSince1970: Double($0.zeit))) }, ort: e.pfad, erreichbar: b.da)
        }
    }
    private func gemerkt(_ album: String) -> AlbumDatei? { try? JSONDatei.lies(AlbumDatei.self, daten.appendingPathComponent(album).appendingPathComponent("album.json")) }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let p = album.titelbild else { throw Fehler("Kein Titelbild.") }
        let bild = Kasten<CGImage?>(nil)
        try Self.nebenher(1, 1, geduld: Self.frist, { _ in }) { [self] _ in
            try Cloud.mitLaden(false) {
                var u: URL? = URL(fileURLWithPath: p)
                if let s = Self.stand(p), !Cloud.hier.nurOnline(p, s) {} else {
                    // Liegt nur online: lieber das Vorschaubild vom letzten Öffnen
                    u = try gemerkt(album.id)?.fotos.first { f in f.pfad.map { p.hasSuffix("/" + $0) } ?? false }.flatMap { try Bereich(album.id).bild($0.id) }
                }
                let b = u.flatMap { Bilddatei.klein($0, 480) }; bild.aendere { $0 = b }
            }
        }
        guard let b = bild.wert else { throw Fehler("Kein Titelbild.") }
        return b
    }

    // MARK: Fotos

    /// Erledigt `n` Aufgaben in mehreren Fäden. Hier wird nur gewartet und gemeldet: So lässt sich auch dann abbrechen, wenn ein Download
    /// oder ein Laufwerk hängt. Wirft eine Aufgabe, endet alles. Geht `geduld` Sekunden lang nichts voran, ist das ein Fehler.
    private static func nebenher(_ n: Int, _ faeden: Int, geduld: Double?, _ melde: (Int) throws -> Void, _ f: @escaping @Sendable (Int) throws -> Void) throws {
        if n == 0 { return }
        let q = OperationQueue(), fertig = Kasten(0), fehler = Kasten<Error?>(nil), ruf = DispatchSemaphore(value: 0)
        q.maxConcurrentOperationCount = faeden; q.qualityOfService = .userInitiated
        q.addOperations((0..<n).map { i in
            BlockOperation {
                do { if fehler.wert == nil { try autoreleasepool { try f(i) }; fertig.aendere { $0 += 1 } } }
                catch { fehler.aendere { if $0 == nil { $0 = error } } }
                ruf.signal()
            }
        }, waitUntilFinished: false)
        defer { q.cancelAllOperations() }
        var bisher = -1, seit = Date()
        while true {
            if let e = fehler.wert { throw e }
            let k = fertig.wert
            if k != bisher { bisher = k; seit = .now }
            try melde(k)
            if k == n { return }
            if let g = geduld, -seit.timeIntervalSinceNow > g { throw Fehler("Der Ordner antwortet nicht. Prüfe die Verbindung und versuche es noch einmal.") }
            _ = ruf.wait(timeout: .now() + 0.1)
        }
    }

    private let cloudWeg = Kasten<Error?>(nil)                   // nach dem ersten Ausfall nicht für jedes Foto einzeln warten
    /// Holt eine Datei aus der Cloud, falls sie nur dort liegt
    private func hole(_ d: Datei) throws {
        guard d.online else { return }
        if let e = cloudWeg.wert { throw e }
        do { try Self.nebenher(1, 1, geduld: Cloud.hier.geduld, { _ in }) { _ in try Cloud.hier.laden(d.pfad) } }
        catch { let e = Cloud.deute(error); if e.alle { cloudWeg.aendere { $0 = e } }; throw e }
    }

    /// Netzlaufwerke, FAT und Cloud-Programme runden Zeiten verschieden. Dort gilt ein Foto auch bei zwei Sekunden Abstand als dasselbe.
    private static func ungenau(_ wurzel: String) -> Bool {
        if wurzel.contains("/Library/CloudStorage/") || wurzel.contains("/Library/Mobile Documents/") { return true }
        var s = statfs(); guard statfs(wurzel, &s) == 0 else { return false }
        let art = withUnsafeBytes(of: &s.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return !["apfs", "hfs"].contains(art)
    }
    /// Kennungen, unter denen diese Datei schon bekannt sein kann, die genaue zuerst
    private static func kennungen(_ d: Datei, _ ungenau: Bool) -> [String] { (ungenau ? [0, -1, 1, -2, 2] : [0]).map { kennung(d.rel, d.bytes, d.zeit + $0) } }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let e = try eintrag(album.id), liste = Kasten<[Datei]>([])
        try Self.nebenher(1, 1, geduld: nil, { _ in try melde(L("Album wird abgefragt"), 0, 0) }) { _ in
            var l: [Datei] = []
            try Self.dateien(e.pfad, unterordner: e.unterordner) { l.append($0); return true }
            liste.aendere { $0 = l }
        }
        let ungenau = Self.ungenau(e.pfad)
        let platzhalter = Dictionary(alt.values.compactMap { f in f.pfad.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
        // Bekannte Fotos behalten ihre Kennung und werden nicht noch einmal gelesen, außer es hat beim letzten Mal nicht geklappt.
        // Vom Platzhalter kennt man nur Ort und Größe.
        func bekannt(_ d: Datei) -> Foto? {
            if d.platzhalter { return platzhalter[d.rel].flatMap { $0.bytes == d.bytes && $0.breite != nil ? $0 : nil } }
            return Self.kennungen(d, ungenau).lazy.compactMap { alt[$0] }.first { $0.breite != nil }
        }

        // Neue Fotos, die nur online liegen, müssen auf den Mac: Ohne Aufnahmezeit gibt es keine Serien
        let online = liste.wert.indices.filter { liste.wert[$0].online && bekannt(liste.wert[$0]) == nil }
        if !online.isEmpty {
            let c = Cloud.hier, bedarf = online.reduce(0) { $0 + liste.wert[$1].bytes }
            guard c.internet() else { throw Cloud.ohneNetz }
            if let frei = c.platz(e.pfad), frei > 0, bedarf > frei {
                throw Fehler("Diese Fotos liegen nur in der Cloud und brauchen \(Int64(bedarf).formatted(.byteCount(style: .file))). Auf deinem Mac ist dafür zu wenig Platz. Wähle einen kleineren Ordner.")
            }
            do {
                try Self.nebenher(online.count, parallel, geduld: c.geduld, { try melde(L("Fotos werden aus der Cloud geladen"), $0, online.count) }) { i in
                    let d = liste.wert[online[i]]
                    do {
                        try c.laden(d.pfad)
                        if let neu = try Self.datei(e.pfad, d.rel) { liste.aendere { $0[online[i]] = neu } }
                    } catch { let f = Cloud.deute(error); if f.alle { throw f } }       // ein einzelnes fehlt später mit Hinweis
                }
            } catch let f as Fehler { throw c.internet() ? Cloud.deute(f) : Cloud.ohneNetz }       // nichts ging mehr voran
        }

        let gefunden = liste.wert, fertig = Kasten([Foto?](repeating: nil, count: gefunden.count))
        for (i, d) in gefunden.enumerated() { if let f = bekannt(d) { fertig.aendere { $0[i] = f } } }
        let neue = gefunden.indices.filter { fertig.wert[$0] == nil }
        try Self.nebenher(neue.count, parallel, geduld: Cloud.hier.geduld, { try melde(L("Fotos werden aufgelistet"), $0, neue.count) }) { n in
            let i = neue[n], d = gefunden[i], a = d.online ? Bilddatei.Angaben() : Bilddatei.lies(URL(fileURLWithPath: d.pfad))
            let f = Foto(id: Self.kennung(d.rel, d.bytes, d.zeit), name: (d.rel as NSString).lastPathComponent, zeit: a.zeit ?? Zeit.iso(Date(timeIntervalSince1970: Double(d.zeit))),
                         breite: a.breite, hoehe: a.hoehe, bytes: d.bytes, pfad: d.rel)
            fertig.aendere { $0[i] = f }
        }
        return fertig.wert.compactMap { $0 }
    }

    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        let w = try eintrag(album).pfad, d: Datei?
        do { d = try Self.datei(w, foto.pfad ?? "") } catch { throw Fehler("Die Datei \(Cloud.kurz(error)).") }
        guard let d else { throw Fehler("Die Datei gibt es nicht mehr.") }
        try hole(d)
        guard let b = Bilddatei.klein(URL(fileURLWithPath: d.pfad), 1600) else { throw Fehler("Die Datei ist nicht lesbar.") }
        return (try Bilddatei.jpeg(b), "jpg")
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        let n = fehler.count
        return L("\(anzahl(n, "Datei ließ", "Dateien ließen")) sich nicht lesen und \(n == 1 ? L("fehlt") : L("fehlen")) hier: \(fehler.prefix(3).map(\.name).joined(separator: ", "))\(n > 3 ? " …" : "")")
    }

    // MARK: Verschieben und Drehen

    static func freierName(_ pfad: String) -> String {
        let s = pfad as NSString, end = s.pathExtension, stamm = s.deletingPathExtension
        var frei = pfad, n = 2
        while stand(frei) != nil || stand(platzhalter(frei)) != nil { frei = "\(stamm) (\(n))" + (end.isEmpty ? "" : ".\(end)"); n += 1 }
        return frei
    }
    /// Verschiebt, ohne je etwas zu überschreiben. Nur Umbenennen im selben Laufwerk, nie Kopieren und Löschen.
    private static func verschiebe(_ von: String, _ nach: String) throws -> String {
        try FileManager.default.createDirectory(atPath: (nach as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard let vorher = stand(von) else { throw Cloud.posix(errno) }
        for _ in 0..<100 {
            let frei = freierName(nach)
            if renamex_np(von, frei, UInt32(RENAME_EXCL)) == 0 { return frei }
            var grund = errno
            if grund == EEXIST { continue }
            if grund == ENOTSUP || grund == EINVAL {
                // FAT und manche Netzlaufwerke können das nicht. Dann den Namen mit einer eigenen leeren Datei belegen und nur diese ersetzen.
                let fd = open(frei, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
                if fd < 0 { if errno == EEXIST { continue }; throw Cloud.posix(errno) }
                close(fd)
                if rename(von, frei) == 0 { return frei }
                grund = errno
                if stand(von) != nil, stand(frei)?.st_size == 0 { unlink(frei) }
            }
            // Bricht die Verbindung ab, kann es trotzdem geklappt haben
            if stand(von) == nil, errno == ENOENT, let s = stand(frei), s.st_size == vorher.st_size { return frei }
            throw Cloud.posix(grund)
        }
        throw Fehler("ließ sich nicht verschieben, weil der Name belegt ist")
    }

    /// Liefert die Datei nur, wenn sie noch dieselbe ist wie beim Öffnen des Albums
    private func unveraendert(_ f: Foto, _ w: String, _ ungenau: Bool) throws -> Datei {
        guard let d = try Self.datei(w, f.pfad ?? "") else { throw Fehler("gibt es nicht mehr") }
        guard d.platzhalter ? d.bytes == f.bytes : Self.kennungen(d, ungenau).contains(f.id) else { throw Fehler("wurde inzwischen geändert") }
        return d
    }
    private func erreichbar(_ p: String) throws {
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &d), d.boolValue else { throw Fehler("Der Ordner \(p) ist nicht erreichbar.") }
    }
    /// Bearbeitet Foto für Foto. Ist die Verbindung weg, warten die übrigen nicht einzeln, sondern gelten gleich als nicht bearbeitet.
    private func jedes(_ fotos: [Foto], _ f: (Int, Foto) throws -> Ergebnis) -> [Ergebnis] {
        var weg: String?
        return fotos.enumerated().map { i, foto in
            if let w = weg { return Ergebnis(id: foto.id, fehler: w) }
            do { return try f(i, foto) } catch {
                let t = Cloud.kurz(error)
                if error is Abgebrochen || Cloud.leitung.contains(Cloud.code(error)) || (error as? Cloud.Ladefehler)?.alle == true { weg = t }
                return Ergebnis(id: foto.id, fehler: t)
            }
        }
    }

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let w = try eintrag(album).pfad; try erreichbar(w)
        let ungenau = Self.ungenau(w), suche = Begleitsuche(w, hole)
        return Cloud.mitLaden(true) {
            jedes(fotos) { _, f in
                let rel = f.pfad ?? ""; var d = try unveraendert(f, w, ungenau)
                if d.platzhalter { try hole(d); d = try unveraendert(f, w, ungenau) }       // nie den Platzhalter selbst verschieben
                guard !d.platzhalter else { throw Fehler("ließ sich nicht aus der Cloud laden") }
                let dabei = try suche.finde(f, d, endgueltig: false)
                let nach = String(try Self.verschiebe(d.pfad, "\(w)/\(Self.aussortiert)/\(rel)").dropFirst(w.count + 1))
                suche.weg(rel)
                let (mit, rest) = mitnehmen(dabei, w, suche) { b in String(try Self.verschiebe(b.pfad, "\(w)/\(Self.daneben(b.rel, rel, nach))").dropFirst(w.count + 1)) }
                return Ergebnis(id: f.id, nach: nach, begleiter: mit.isEmpty ? nil : mit, rest: rest.isEmpty ? nil : rest)
            }
        }
    }

    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] {
        if art == .ordner { return try entfernen(album, fotos) }
        guard art == .papierkorb || art == .loeschen else { throw Fehler("„\(art.name)“ geht bei Ordnern nicht.") }
        let w = try eintrag(album).pfad; try erreichbar(w)
        let ungenau = Self.ungenau(w), suche = Begleitsuche(w, hole)
        func entferne(_ d: Datei) throws {
            if art == .loeschen { if unlink(d.pfad) != 0 { throw Cloud.posix(errno) } }     // nur diese eine Datei, nie ein Ordner
            else {
                do { try Self.inPapierkorb(URL(fileURLWithPath: d.pfad)) }
                catch CocoaError.featureUnsupported { throw Fehler("bleibt im Ordner, weil dieses Laufwerk keinen Papierkorb hat") }
            }
            if Self.stand(d.pfad) != nil { throw Fehler("ist noch im Ordner") }
        }
        return Cloud.mitLaden(true) {
            jedes(fotos) { _, f in
                var d = try unveraendert(f, w, ungenau)
                if d.platzhalter { try hole(d); d = try unveraendert(f, w, ungenau) }
                guard !d.platzhalter else { throw Fehler("ließ sich nicht aus der Cloud laden") }
                let dabei = try suche.finde(f, d, endgueltig: art == .loeschen)
                try entferne(d); suche.weg(d.rel)
                let (_, rest) = mitnehmen(dabei, w, suche) { b in try entferne(b); return "" }
                return Ergebnis(id: f.id, rest: rest.isEmpty ? nil : rest)
            }
        }
    }

    // MARK: Begleitdateien

    /// Findet Dateien, die mit einem Foto umziehen: RAW derselben Aufnahme, das Video eines Live Photos und Bearbeitungen (XMP und AAE).
    /// Ein gleicher Name allein genügt nicht, denn hier wird auch gelöscht. Im Zweifel bleibt eine Datei liegen.
    private final class Begleitsuche {
        private static let raws: Set = ["cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "ori", "rw2", "rwl", "pef", "srw", "3fr", "fff", "iiq", "erf", "dcr", "mos", "mrw", "dng"]
        private static let videos: Set = ["mov", "mp4"], angaben: Set = ["xmp", "aae"]
        private let w: String
        private var inhalt: [String: Set<String>] = [:]                 // je Ordner nur einmal lesen, Netzlaufwerke sind langsam
        private let hole: (Datei) throws -> Void
        init(_ w: String, _ hole: @escaping (Datei) throws -> Void) { self.w = w; self.hole = hole }

        private static func endung(_ n: String) -> String { (n as NSString).pathExtension.lowercased() }
        private static func stamm(_ n: String) -> String { (n as NSString).deletingPathExtension }
        private func namen(_ ort: String) throws -> Set<String> {
            if let n = inhalt[ort] { return n }
            let n = Set(try FileManager.default.contentsOfDirectory(atPath: ort.isEmpty ? w : w + "/" + ort).compactMap { n -> String? in
                if !n.hasPrefix(".") { return n }
                return n.hasSuffix(".icloud") && n.count > 8 ? String(n.dropFirst().dropLast(7)) : nil
            })
            inhalt[ort] = n; return n
        }
        /// Muss nach jedem Verschieben oder Löschen kommen: Ist das letzte Foto dieses Namens weg, gehen die Begleiter mit
        func weg(_ rel: String) { let r = rel as NSString; inhalt[r.deletingLastPathComponent]?.remove(r.lastPathComponent) }

        func finde(_ f: Foto, _ d: Datei, endgueltig: Bool) throws -> [Datei] {
            let r = d.rel as NSString, ort = r.deletingLastPathComponent, name = r.lastPathComponent, s = Self.stamm(name), alle = try namen(ort)
            func dateien(_ n: [String]) -> [Datei] {
                n.sorted().compactMap { n in
                    guard let b = try? Ordner.datei(w, ort.isEmpty ? n : ort + "/" + n) else { return nil }
                    return b.platzhalter || Ordner.stand(b.pfad).map { $0.st_mode & S_IFMT == S_IFREG } == true ? b : nil
                }
            }
            func angabenZu(_ n: String) -> [String] { alle.filter { Self.endung($0) == "xmp" && Self.stamm($0) == n } }       // bild.jpg.xmp gehört nur zu bild.jpg
            let eigene = dateien(angabenZu(name)), gleiche = alle.filter { $0 != name && Self.stamm($0) == s }
            // Teilt sich noch ein anderes Foto den Namen, gehört ihm vielleicht der Rest
            if gleiche.contains(where: { Ordner.endungen.contains(Self.endung($0)) }) { return eigene }
            let raws = dateien(gleiche.filter { Self.raws.contains(Self.endung($0)) }), videos = dateien(gleiche.filter { Self.videos.contains(Self.endung($0)) })
            let mit = raws.filter { gleicheAufnahme(f, $0, endgueltig) } + videos.filter { liveVideo(d, $0, endgueltig) }
            // Bearbeitungen gehen nur mit, wenn sie zu nichts gehören können, was hier bleibt
            let rand = mit.count == raws.count + videos.count ? dateien(gleiche.filter { Self.angaben.contains(Self.endung($0)) }) : []
            return eigene + mit + mit.flatMap { dateien(angabenZu(($0.rel as NSString).lastPathComponent)) } + rand
        }

        /// Was nur online liegt, müsste zum Prüfen geladen werden. Lässt es sich zurückholen, genügt dort der Name.
        private func gleicheAufnahme(_ f: Foto, _ raw: Datei, _ endgueltig: Bool) -> Bool {
            if raw.online { if !endgueltig { return true }; if (try? hole(raw)) == nil { return false } }
            // Beide Zeiten ohne Zone, weil sie oft nur in einer der Dateien steht
            guard let a = Zeit.lies(String(f.zeit.prefix(19))), let b = Bilddatei.lies(URL(fileURLWithPath: raw.pfad)).zeit.flatMap({ Zeit.lies(String($0.prefix(19))) }) else { return false }
            return abs(a.timeIntervalSince(b)) <= 5
        }
        /// Foto und Video eines Live Photos tragen dieselbe Kennung. Im Video steht sie als lesbarer Text.
        private func liveVideo(_ foto: Datei, _ video: Datei, _ endgueltig: Bool) -> Bool {
            if foto.online || video.online {
                if !endgueltig { return true }
                for d in [foto, video] { if (try? hole(d)) == nil { return false } }
            }
            guard let k = Bilddatei.liveKennung(URL(fileURLWithPath: foto.pfad)), let s = Ordner.stand(video.pfad), s.st_size < 200 << 20,
                  let v = try? Data(contentsOf: URL(fileURLWithPath: video.pfad)) else { return false }
            return v.range(of: Data(k.utf8)) != nil
        }
    }
    /// Der Ort neben einem umgezogenen Foto, mit demselben Namen wie dieses. Alle Orte gelten innerhalb des Ordners.
    private static func daneben(_ begleiter: String, _ foto: String, _ neu: String) -> String {
        (neu as NSString).deletingPathExtension + begleiter.dropFirst((foto as NSString).deletingPathExtension.count)
    }
    /// Das Foto selbst ist schon weg. Was jetzt nicht klappt, macht es nicht rückgängig, sondern wird nur gemeldet.
    private func mitnehmen(_ dateien: [Datei], _ w: String, _ suche: Begleitsuche, _ f: (Datei) throws -> String) -> ([String: String], rest: [String]) {
        var mit: [String: String] = [:], rest: [String] = []
        for var d in dateien {
            do {
                if d.platzhalter { try hole(d); d = try Self.datei(w, d.rel) ?? d }
                guard !d.platzhalter else { throw Fehler("ließ sich nicht aus der Cloud laden") }
                mit[d.rel] = try f(d); suche.weg(d.rel)
            } catch { rest.append("\((d.rel as NSString).lastPathComponent) \(Cloud.kurz(error))") }
        }
        return (mit, rest)
    }

    // MARK: Neue Fotos

    func original(_ foto: Foto, _ album: String, in ordner: URL) throws -> URL {
        let w = try eintrag(album).pfad, rel = foto.pfad ?? ""; try erreichbar(w)
        return try Cloud.mitLaden(true) {
            // Aussortierte Fotos liegen im Unterordner. Die Kennung zeigt, ob es wirklich dieselbe Datei ist.
            for ort in [rel] + Self.aussortiertNamen.map({ "\($0)/\(rel)" }) {
                guard var d = try Self.datei(w, ort) else { continue }
                try hole(d); d.rel = rel
                if Self.stand(d.pfad) != nil, d.platzhalter || Self.kennungen(d, Self.ungenau(w)).contains(foto.id) { return URL(fileURLWithPath: d.pfad) }
            }
            throw Fehler("„\(foto.name)“ gibt es nicht mehr oder wurde inzwischen geändert.")
        }
    }
    func hinzufuegen(_ album: String, _ datei: URL, zu foto: Foto) throws -> String {
        let w = try eintrag(album).pfad, ort = ((foto.pfad ?? "") as NSString).deletingLastPathComponent; try erreichbar(w)
        let hier = ort.isEmpty ? w : w + "/" + ort, tmp = "\(hier)/.photosort-\(UUID().uuidString).tmp"
        // Erst vollständig unter verstecktem Namen, dann umbenennen. Überschrieben wird nie etwas.
        defer { unlink(tmp) }
        do {
            try FileManager.default.copyItem(atPath: datei.path, toPath: tmp)
            let da = try Self.verschiebe(tmp, "\(hier)/\(datei.lastPathComponent)")
            guard let d = try Self.datei(w, String(da.dropFirst(w.count + 1))) else { throw Fehler("ist nicht angekommen") }
            return Self.kennung(d.rel, d.bytes, d.zeit)
        } catch { throw Fehler("Das neue Foto ließ sich nicht in den Ordner legen. Es \(Cloud.kurz(error)).") }
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let w = try eintrag(s.album_id).pfad; try erreichbar(w)
        var n = 0, fehler: [String] = []
        for fid in s.entfernt {
            guard let rel = s.pfade?[fid] else { continue }
            let jetzt = s.verschoben?[fid] ?? "Aussortiert/\(rel)"       // alte Sicherungen ohne Angabe kennen nur den deutschen Namen
            let mit = (s.begleiter?[fid] ?? [:]).sorted { $0.key < $1.key }; var dran = jetzt
            do {
                try Cloud.mitLaden(true) {
                    func zurueck(_ von: String, _ nach: String) throws -> String? {
                        dran = von
                        guard let d = try Self.datei(w, von) else { return nil }        // schon zurückgeholt oder von Hand weggeräumt
                        if d.platzhalter { try hole(d) }
                        if Self.stand(d.pfad) == nil { throw Fehler("ließ sich nicht aus der Cloud laden") }
                        return String(try Self.verschiebe(d.pfad, w + "/" + nach).dropFirst(w.count + 1))
                    }
                    let da = try zurueck(jetzt, rel); if da != nil { n += 1 }
                    for (alt, hier) in mit { _ = try zurueck(hier, Self.daneben(alt, rel, da ?? rel)) }
                }
                Cloud.mitLaden(false) {
                    var o = (w + "/" + jetzt as NSString).deletingLastPathComponent       // leere Ordner in "Aussortiert" aufräumen
                    while o.count > w.count, rmdir(o) == 0 { o = (o as NSString).deletingLastPathComponent }
                }
            } catch {
                fehler.append("\((dran as NSString).lastPathComponent) \(Cloud.kurz(error))")
                if Cloud.leitung.contains(Cloud.code(error)) { break }
            }
        }
        if let e = fehler.first { throw Fehler("\(anzahl(fehler.count, "Foto ließ", "Fotos ließen")) sich nicht zurücklegen (\(e)). Versuche es noch einmal.") }
        try erreichbar(w)                                        // ein getrenntes Laufwerk sieht sonst aus, als wäre alles zurückgeholt
        return n
    }

    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] {
        let w = try eintrag(album).pfad; try erreichbar(w)
        let ungenau = Self.ungenau(w)
        return jedes(fotos.map(\.0)) { i, f in
            try melde(L("Originale werden gedreht"), i, fotos.count)
            var d = try unveraendert(f, w, ungenau)
            if d.online {
                guard ["jpg", "jpeg"].contains((d.pfad as NSString).pathExtension.lowercased()) else { throw Fehler("geht verlustfrei nur bei JPEG-Dateien") }
                try hole(d); d = try unveraendert(f, w, ungenau)
            }
            try Bilddatei.dreheJPEG(URL(fileURLWithPath: d.pfad), grad: fotos[i].grad)
            guard let neu = try Self.datei(w, d.rel) else { throw Fehler("gibt es nicht mehr") }
            return Ergebnis(id: f.id, neu: Self.kennung(neu.rel, neu.bytes, neu.zeit), bytes: neu.bytes)
        }
    }
}

/// Dateien, die nur online liegen: iCloud Drive, Google Drive, Dropbox und OneDrive zeigen sie im Finder, der Inhalt kommt erst beim Lesen
/// (Apple TN3150, „Getting ready for dataless files“). Alles, was davon abhängt, steckt hier und lässt sich für Tests austauschen.
struct Cloud: Sendable {
    static var hier = Cloud()

    /// Fragt nur die Dateiangaben ab und lädt nichts
    var nurOnline: @Sendable (_ pfad: String, _ s: stat) -> Bool = { _, s in s.st_flags & UInt32(SF_DATALESS) != 0 }
    /// Wartet, bis der Inhalt auf dem Mac ist
    var laden: @Sendable (_ pfad: String) throws -> Void = { pfad in
        var aussen: NSError?, innen: Error?
        // Die Koordination lädt die Datei und meldet verständliche Fehler. Sie ersetzt auch einen alten Platzhalter durch die Datei.
        NSFileCoordinator().coordinate(readingItemAt: URL(fileURLWithPath: pfad), options: .withoutChanges, error: &aussen) { u in
            do { try Cloud.mitLaden(true) { try Cloud.anlesen(u.path) } } catch { innen = error }
        }
        if let e = aussen ?? innen { throw e }
    }
    var internet: @Sendable () -> Bool = {
        let m = NWPathMonitor(), da = Kasten(true), ruf = DispatchSemaphore(value: 0)
        m.pathUpdateHandler = { p in da.aendere { $0 = p.status != .unsatisfied }; ruf.signal() }
        m.start(queue: .global(qos: .userInitiated)); defer { m.cancel() }
        _ = ruf.wait(timeout: .now() + 1)
        return da.wert
    }
    /// Freier Platz in Bytes, samt dem, was macOS bei Bedarf freigibt
    var platz: @Sendable (_ pfad: String) -> Int? = { p in
        (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage.map { Int($0) }
    }
    var geduld = 180.0                                           // Sekunden ohne ein einziges fertiges Foto

    /// Legt für diesen Faden fest, ob macOS beim Zugriff etwas aus der Cloud laden darf. Mit false meldet es stattdessen EDEADLK.
    static func mitLaden<T>(_ ja: Bool, _ f: () throws -> T) rethrows -> T {
        let vorher = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, ja ? IOPOL_MATERIALIZE_DATALESS_FILES_ON : IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, max(0, vorher)) }
        return try f()
    }
    private static func anlesen(_ pfad: String) throws {
        let fd = open(pfad, O_RDONLY); guard fd >= 0 else { throw posix(errno) }
        defer { close(fd) }
        var puffer = [UInt8](repeating: 0, count: 1 << 20), s = stat()
        // Meist ist schon alles da. Sonst ganz lesen, weil manche Anbieter nur den verlangten Teil laden.
        repeat {
            let n = read(fd, &puffer, puffer.count)
            if n < 0 { throw posix(errno) }
            if n == 0 { return }
        } while fstat(fd, &s) == 0 && s.st_flags & UInt32(SF_DATALESS) != 0
    }

    // MARK: Fehler

    /// `alle`: betrifft nicht nur dieses eine Foto
    struct Ladefehler: LocalizedError { var text: String, alle: Bool; var errorDescription: String? { text } }
    static let ohneNetz = Ladefehler(text: L("Einige Fotos liegen nur in der Cloud und ließen sich nicht laden. Prüfe deine Internetverbindung und versuche es noch einmal."), alle: true)
    static let leitung: Set<Int32> = [ETIMEDOUT, ENOTCONN, ECONNRESET, ECONNABORTED, EPIPE, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, EIO, ENODEV, ENXIO, ESTALE]

    static func posix(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
    private static func kette(_ e: Error) -> [NSError] {
        var l = [e as NSError]
        while l.count < 8, let n = l.last?.userInfo[NSUnderlyingErrorKey] as? NSError { l.append(n) }
        return l
    }
    /// Der Fehler des Betriebssystems hinter einer Meldung, sonst 0
    static func code(_ e: Error) -> Int32 { kette(e).first { $0.domain == NSPOSIXErrorDomain }.map { Int32($0.code) } ?? 0 }

    static func deute(_ e: Error) -> Ladefehler {
        if let l = e as? Ladefehler { return l }
        if e is Fehler { return Ladefehler(text: L("Das Laden aus der Cloud kommt nicht voran. Prüfe deine Internetverbindung und das Cloud-Programm und versuche es noch einmal."), alle: true) }
        let l = kette(e), c = code(e)
        func hat(_ bereich: String, _ codes: [Int]) -> Bool { l.contains { $0.domain == bereich && codes.contains($0.code) } }
        if c == ENOSPC || c == EDQUOT || hat(NSCocoaErrorDomain, [NSFileWriteOutOfSpaceError]) {
            return Ladefehler(text: L("Auf deinem Mac ist zu wenig Platz, um die Fotos aus der Cloud zu laden."), alle: true)
        }
        if leitung.contains(c) || l.contains(where: { $0.domain == NSURLErrorDomain }) || hat(NSFileProviderErrorDomain, [NSFileProviderError.serverUnreachable.rawValue])
            || hat(NSCocoaErrorDomain, [NSUbiquitousFileUbiquityServerNotAvailable]) { return ohneNetz }
        if c == EDEADLK || hat(NSFileProviderErrorDomain, [NSFileProviderError.notAuthenticated, .providerNotFound, .domainDisabled, .providerDomainTemporarilyUnavailable, .providerDomainNotFound, .applicationExtensionNotFound].map(\.rawValue)) {
            return Ladefehler(text: L("Einige Fotos liegen nur in der Cloud, und das Cloud-Programm antwortet nicht. Öffne es, prüfe die Anmeldung und versuche es noch einmal."), alle: true)
        }
        return Ladefehler(text: L("Das Foto ließ sich nicht aus der Cloud laden."), alle: false)
    }
    /// Kurz, für eine Liste hinter dem Dateinamen
    static func kurz(_ e: Error) -> String {
        if e is Ladefehler { return L("ließ sich nicht aus der Cloud laden") }
        if e is Abgebrochen { return L("wurde nicht mehr bearbeitet") }
        if let f = e as? Fehler { return f.text }
        let c = code(e)
        if leitung.contains(c) { return L("ist gerade nicht erreichbar") }
        switch c {
        case EXDEV: return L("liegt auf einem anderen Laufwerk als der Ordner „\(Ordner.aussortiert)“")
        case EACCES, EPERM, EROFS: return L("ist schreibgeschützt")
        case ENOSPC, EDQUOT: return L("passt nicht mehr auf das Laufwerk")
        case ENOENT: return L("gibt es nicht mehr")
        default: return L("ließ sich nicht ändern (\(e.localizedDescription))")
        }
    }
}
