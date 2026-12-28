import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Ein Ordner, der auch in Lightroom Classic oder digiKam liegt. Aussortierte Fotos bleiben liegen und bekommen die Markierung
/// „Abgelehnt“ in ihren XMP-Angaben: bei JPEG und TIFF in der Datei, bei RAW im Beiwagen („bild.xmp“). RAW-Dateien ändern sich nie.
final class Markierungen: Quelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: L("Lightroom und digiKam"), symbol: "tag", unter: L("Ordner mit Markierungen"),
        text: L("Öffnet einen Ordner, der auch in Lightroom Classic oder digiKam liegt. Aussortierte Fotos bleiben dort und werden als abgelehnt markiert. ")
            + L("Für RAW-Fotos schaltest du in digiKam unter „Filialdateien“ das Lesen ein und dazu Namen, die mit kommerziellen Programmen vereinbar sind."),
        aktion: .markieren, wo: L("Im Ordner"), bleibt: L("Im Ordner"),
        grenze: L("Sichere vorher deine Bearbeitungen in den Dateien, in Lightroom Classic mit „Metadaten in Datei speichern“. Sonst können sie beim Einlesen verloren gehen. ")
            + L("Danach holst du die Markierung herein: in Lightroom Classic ab Version 13.2 mit „Metadaten aus Datei lesen“, in digiKam mit „Metadaten aus Dateien neu einlesen“. ")
            + L("HEIC und PNG lassen sich nicht markieren."),
        ordner: true)

    let id = QuellenID.xmp
    let parallel = 4
    let liste: [String: EinstellungenDatei.OrdnerEintrag]
    init(_ liste: [String: EinstellungenDatei.OrdnerEintrag]) { self.liste = liste }

    // MARK: Dateien

    private enum Art { case jpeg, tiff, dng, raw, andere }
    /// RAW-Formate, die dieser Mac lesen kann
    private static let raws: Set<String> = {
        let kann = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        return Set(["cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "ori", "rw2", "rwl", "pef", "srw", "3fr", "fff", "iiq", "erf", "dcr", "mos", "mrw", "dng"]
            .filter { UTType(filenameExtension: $0).map { kann.contains($0.identifier) } ?? false }).union(["dng"])
    }()
    private static func art(_ name: String) -> Art? {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "tif", "tiff": .tiff
        case "dng": .dng
        case "png", "webp", "heic", "heif", "avif", "bmp", "gif": .andere
        case let e: raws.contains(e) ? .raw : nil
        }
    }
    private static func istRaw(_ name: String) -> Bool { let a = art(name); return a == .raw || a == .dng }
    private static func stamm(_ name: String) -> String { (name as NSString).deletingPathExtension }
    private static func stand(_ pfad: String) -> stat? { var s = stat(); return lstat(pfad, &s) == 0 ? s : nil }
    private static func sekunden(_ t: timespec) -> Double { Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }

    /// Ein Foto: eine Datei oder ein Paar aus RAW und JPEG, dann steht das JPEG vorn
    private struct Bund { var ordner: String; var name: String; var raw: String?; var namen: [String]; var rel: String { ordner.isEmpty ? name : ordner + "/" + name } }

    private static func buendel(_ ordner: String, _ namen: [String]) -> [Bund] {
        let bilder = namen.filter { art($0) != nil }
        return Dictionary(grouping: bilder, by: stamm).values.flatMap { g -> [Bund] in
            let r = g.filter(istRaw), j = g.filter { art($0) == .jpeg }, paar = r.count == 1 && j.count == 1
            return g.filter { !paar || $0 != r[0] }.map { Bund(ordner: ordner, name: $0, raw: paar && $0 == j[0] ? r[0] : nil, namen: namen) }
        }.sorted { $0.name < $1.name }
    }
    /// Sichtbare Dateien eines Ordners, dazu seine Unterordner
    private static func inhalt(_ pfad: String) -> (dateien: [String], ordner: [String])? {
        guard let alle = try? FileManager.default.contentsOfDirectory(atPath: pfad).sorted() else { return nil }
        var d: [String] = [], o: [String] = []
        for n in alle where !n.hasPrefix(".") {
            guard let s = stand(pfad + "/" + n) else { continue }
            if s.st_mode & S_IFMT == S_IFDIR { o.append(n) } else if s.st_mode & S_IFMT == S_IFREG { d.append(n) }
        }
        return (d, o)
    }
    private static func fotos(_ wurzel: String, unterordner: Bool) throws -> [Bund] {
        var offen = [""], r: [Bund] = []
        while let rel = offen.popLast() {
            guard let (dateien, ordner) = inhalt(rel.isEmpty ? wurzel : wurzel + "/" + rel) else {
                if rel.isEmpty { throw Fehler("Der Ordner \(wurzel) ist nicht erreichbar.") }
                continue
            }
            r += buendel(rel, dateien)
            if unterordner { offen += ordner.filter { !Ordner.paket($0) && !(rel.isEmpty && Ordner.aussortiertNamen.contains($0)) }.map { rel.isEmpty ? $0 : rel + "/" + $0 } }
        }
        return r
    }

    static func pruefe(_ url: URL, unterordner: Bool) throws -> (String, EinstellungenDatei.OrdnerEintrag) {
        guard let echt = realpath(url.path, nil) else { throw Fehler("Diesen Ordner gibt es nicht, oder er ist nicht erreichbar.") }
        let p = String(cString: echt); free(echt)
        if p.split(separator: "/").contains(where: { Ordner.paket(String($0)) }) { throw Fehler("Das ist der Katalog oder die Mediathek eines Programms. Wähle den Ordner, in dem die Fotos selbst liegen.") }
        if p == Ablage.wurzel.path || p.hasPrefix(Ablage.wurzel.path + "/") { throw Fehler("In diesem Ordner liegen die Arbeitsdaten von PhotoSort.") }
        if try fotos(p, unterordner: unterordner).isEmpty {
            if !unterordner, try !fotos(p, unterordner: true).isEmpty { throw Fehler("Hier liegen Fotos nur in Unterordnern. Schalte „Mit Unterordnern“ ein.") }
            throw Fehler("In diesem Ordner sind keine Fotos.")
        }
        return (Ordner.albumKennung(p, .xmp), .init(pfad: p, unterordner: unterordner, art: .xmp))
    }
    private func eintrag(_ album: String) throws -> EinstellungenDatei.OrdnerEintrag {
        guard let e = liste[album] else { throw Fehler("Dieser Ordner steht nicht mehr in der Liste.") }
        return e
    }
    private func wurzel(_ album: String) throws -> String {
        let p = try eintrag(album).pfad; var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &d), d.boolValue else { throw Fehler("Der Ordner \(p) ist nicht erreichbar.") }
        return p
    }

    // MARK: Lesen

    /// Schon abgelehnte Fotos je Album, soweit bekannt. Für die Anzahl in der Übersicht müsste sonst jede Datei gelesen werden.
    private static let abgelehnte = Kasten<[String: Set<String>]>([:])

    func alben() throws -> [AlbumInfo] {
        liste.map { aid, e in
            let alle = try? Self.fotos(e.pfad, unterordner: e.unterordner), weg = Self.abgelehnte.wert[aid] ?? []
            let da = (alle ?? []).filter { !weg.contains($0.rel) }.map { b in (b.rel, Self.stand(e.pfad + "/" + b.rel)?.st_mtimespec.tv_sec ?? 0) }
            let neu = da.max { $0.1 < $1.1 }
            return AlbumInfo(id: aid, quelle: id, name: (e.pfad as NSString).lastPathComponent, anzahl: da.count, titelbild: neu.map { e.pfad + "/" + $0.0 },
                             geaendert: neu.map { Zeit.iso(Date(timeIntervalSince1970: Double($0.1))) }, ort: e.pfad, erreichbar: alle != nil)
        }
    }
    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let p = album.titelbild, let b = Self.klein(p, 480) else { throw Fehler("Kein Titelbild.") }
        return b
    }

    /// Die Kennung hängt nicht an Größe und Änderungszeit der Datei, denn beides ändert sich beim Markieren. Ort, Aufnahmezeit, Pixelmaße
    /// und die Menge der Bilddaten bleiben dabei gleich. Ein ersetztes oder neu gespeichertes Bild bekommt so eine neue Kennung.
    private static func lies(_ rel: String, _ pfad: String) throws -> Foto {
        guard let s = stand(pfad) else { throw Fehler("gibt es nicht mehr") }
        let a = Bilddatei.lies(URL(fileURLWithPath: pfad)), n = Int(s.st_size)
        let menge = switch art(rel) { case .jpeg: (try? JPEG(Leser(pfad))).map { n - $0.bilddaten } ?? n; case .tiff: 0; default: n }
        return Foto(id: Kennung.kurz("\(rel)|\(a.zeit ?? "")|\(a.breite ?? 0)x\(a.hoehe ?? 0)|\(menge)", 24), name: (rel as NSString).lastPathComponent,
                    zeit: a.zeit ?? Zeit.iso(Date(timeIntervalSince1970: min(sekunden(s.st_mtimespec), sekunden(s.st_birthtimespec)))),
                    breite: a.breite, hoehe: a.hoehe, bytes: n, pfad: rel)
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let e = try eintrag(album.id), alle = try Self.fotos(e.pfad, unterordner: e.unterordner)
        let da = Kasten<[Int: Foto]>([:]), weg = Kasten<Set<String>>([])
        // In Portionen, damit Abbrechen schnell wirkt
        for start in stride(from: 0, to: alle.count, by: 40) {
            PhotoSort.parallel(Array(start..<min(start + 40, alle.count)), parallel) { i in
                let b = alle[i]
                if Self.abgelehnt(b, e.pfad) { weg.aendere { _ = $0.insert(b.rel) } }
                else if let f = try? Self.lies(b.rel, e.pfad + "/" + b.rel) { da.aendere { $0[i] = f } }
            }
            try melde(L("Fotos werden aufgelistet"), min(start + 40, alle.count), alle.count)
        }
        Self.abgelehnte.aendere { $0[album.id] = weg.wert }
        return da.wert.sorted { $0.key < $1.key }.map(\.value)
    }

    /// RAW-Dateien enthalten meist ein großes Vorschaubild. Es zu nehmen geht viel schneller, als die Rohdaten zu entwickeln.
    private static func klein(_ pfad: String, _ seite: Int) -> CGImage? {
        let u = URL(fileURLWithPath: pfad)
        if istRaw(pfad), let q = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let b = CGImageSourceCreateThumbnailAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), [kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
               kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: seite] as CFDictionary),
           max(b.width, b.height) >= min(seite, 1000) { return b }
        return Bilddatei.klein(u, seite)
    }
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        guard let b = Self.klein(try eintrag(album).pfad + "/" + (foto.pfad ?? ""), 1600) else { throw Fehler("Die Datei ist nicht lesbar.") }
        return (try Bilddatei.jpeg(b), "jpg")
    }
    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        let n = fehler.count
        return L("\(anzahl(n, "Datei ließ", "Dateien ließen")) sich nicht lesen und \(n == 1 ? L("fehlt") : L("fehlen")) hier: \(fehler.prefix(3).map(\.name).joined(separator: ", "))\(n > 3 ? " …" : "")")
    }

    // MARK: Wo die Markierung steht

    /// Beiwagen „bild.xmp“ (Lightroom, Bridge) und „bild.cr2.xmp“ (digiKam, darktable), soweit vorhanden
    private static func beiwagen(_ name: String, _ namen: [String]) -> (kurz: String?, lang: String?) {
        func finde(_ s: String) -> String? { namen.first { stamm($0) == s && ($0 as NSString).pathExtension.lowercased() == "xmp" } }
        return (finde(stamm(name)), finde(name))
    }
    /// Adobe vermerkt im Beiwagen, zu welcher Endung er gehört. Ohne Vermerk gilt er für alle.
    private static func gehoert(_ x: XMP, _ name: String) -> Bool {
        x.funde[.endung].map { $0.wert.lowercased() == (name as NSString).pathExtension.lowercased() } ?? true
    }
    /// Lightroom beachtet den Beiwagen einer DNG-Datei nur, wenn er neuer ist als die Datei selbst
    private static func veraltet(_ beiwagen: String, _ datei: String) -> Bool {
        guard let b = stand(beiwagen), let d = stand(datei) else { return false }
        return sekunden(b.st_mtimespec) < sekunden(d.st_mtimespec)
    }
    private static func eingebettet(_ pfad: String) throws -> XMP? {
        switch art(pfad) {
        case .jpeg: try JPEG(Leser(pfad)).paket.map(XMP.init)
        case .tiff, .dng: try TIFF(Leser(pfad)).paket.map(XMP.init)
        default: nil
        }
    }

    /// Ist das Foto schon abgelehnt? Bei Paaren zählt das RAW zuerst, weil Lightroom sich danach richtet.
    private static func abgelehnt(_ b: Bund, _ wurzel: String) -> Bool {
        let ordner = b.ordner.isEmpty ? wurzel : wurzel + "/" + b.ordner
        for n in [b.raw, b.name].compactMap({ $0 }) {
            let p = ordner + "/" + n, (kurz, lang) = beiwagen(n, b.namen)
            let fremd = !istRaw(n) && b.namen.contains { istRaw($0) && stamm($0) == stamm(n) }
            func daneben(_ name: String?) -> Bool? {
                guard let q = name.map({ ordner + "/" + $0 }), !(art(n) == .dng && veraltet(q, p)), let d = try? Data(contentsOf: URL(fileURLWithPath: q)),
                      let x = try? XMP([UInt8](d)), gehoert(x, n) else { return nil }
                return x.abgelehnt
            }
            let innen = { (try? eingebettet(p))?.abgelehnt }
            // In JPEG und TIFF zählt für Lightroom nur die Datei
            if let a = istRaw(n) ? daneben(kurz) ?? daneben(lang) ?? innen() : innen() ?? daneben(lang) ?? (fremd ? nil : daneben(kurz)) { return a }
        }
        return false
    }

    // MARK: Markieren und zurückholen

    /// Was vorher in einer Datei stand. Landet als JSON in der Sicherung.
    private struct Merker: Codable {
        var datei: String                   // Ort im Ordner
        var neu: Bool                       // Beiwagen oder XMP-Block gab es vorher nicht
        var bild: String                    // zu welchem Bild ein Beiwagen gehört
        var vorher: [String: String]        // fehlende Felder gab es nicht
    }
    private struct Schritt { var pfad: String; var alt: Inhalt?; var neu: [UInt8]?; var zeit: Date?; var merker: Merker }

    private static func plan(_ wurzel: String, _ b: Bund) throws -> [Schritt] {
        let vorn = b.ordner.isEmpty ? "" : b.ordner + "/"
        var r: [Schritt] = []
        for n in [b.name, b.raw].compactMap({ $0 }) {
            let p = wurzel + "/" + vorn + n, a = art(n), (kurz, lang) = beiwagen(n, b.namen)
            let raws = b.namen.filter { istRaw($0) && stamm($0) == stamm(n) }
            let meta = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil).flatMap { CGImageSourceCopyMetadataAtIndex($0, 0, nil) }
            // Sterne bleiben stehen, auch wenn sie nur in den EXIF-Angaben oder im RAW stehen
            let sterne = meta.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "xmp:Rating" as CFString) as String? }.flatMap(Double.init).map { $0 > 0 } ?? false
            func schritt(_ name: String, _ alt: Inhalt?, _ neu: Bool, _ x: XMP, _ packe: ([UInt8]) throws -> [UInt8]) throws {
                let m = try x.markiert(sterne: sterne)
                r.append(Schritt(pfad: wurzel + "/" + vorn + name, alt: alt, neu: try packe(m.b),
                                 merker: Merker(datei: vorn + name, neu: neu, bild: vorn + n, vorher: Dictionary(uniqueKeysWithValues: x.funde.filter { XMP.Feld.marken.contains($0.key) }.map { ($0.key.rawValue, $0.value.wert) }))))
            }
            func vorhanden(_ name: String) throws {
                let i = try Inhalt(wurzel + "/" + vorn + name), x = try XMP(i.b)
                guard gehoert(x, n) else { throw Fehler("hat einen Beiwagen, der zu einer anderen Datei gehört") }
                if a == .dng, name == kurz {
                    guard !veraltet(wurzel + "/" + vorn + name, p), x.funde[.pruefsumme] == nil else { throw Fehler("hat neben den Angaben in der Datei einen abweichenden Beiwagen") }
                }
                try schritt(name, i, false, x) { $0 }
            }
            switch a {
            case .jpeg:
                let i = try Inhalt(p), j = try JPEG(Leser(i.b))
                try schritt(n, i, j.paket == nil, try j.paket.map(XMP.init) ?? XMP.leer(nil)) { try j.ersetze(i.b, $0) }
            case .tiff:
                let i = try Inhalt(p), t = try TIFF(Leser(i.b))
                try schritt(n, i, t.paket == nil, try t.paket.map(XMP.init) ?? XMP.leer(nil)) { try t.ersetze(i.b, $0) }
            case .raw, .dng:
                guard raws.count == 1 else { throw Fehler("teilt sich den Beiwagen mit einer anderen RAW-Datei gleichen Namens") }
                if let kurz { try vorhanden(kurz) }
                else { try schritt(stamm(n) + ".xmp", nil, true, try keim(p)) { $0 } }
            default: throw Fehler("ist kein JPEG, TIFF oder RAW und lässt sich nicht sicher markieren")
            }
            // Beiwagen von digiKam und darktable gehen dort vor, also nie auf altem Stand lassen
            if let lang { try vorhanden(lang) }
            if raws.isEmpty, let kurz { try vorhanden(kurz) }
        }
        return r
    }
    /// Anfang eines neuen Beiwagens. Bei DNG mit allem, was schon in der Datei steht, denn der Beiwagen tritt an dessen Stelle.
    private static func keim(_ pfad: String) throws -> XMP {
        if art(pfad) == .dng, let x = try eingebettet(pfad) {
            guard gehoert(x, pfad) else { throw Fehler("hat ungewöhnliche XMP-Angaben") }
            return x
        }
        return try XMP.leer((pfad as NSString).pathExtension.uppercased())
    }

    /// Schreibt alles oder nichts. Ließ sich etwas nicht zurücknehmen, kommt es als Rest zurück.
    private static func schreibe(_ schritte: [Schritt]) throws -> [Schritt] {
        for (i, s) in schritte.enumerated() {
            do { try Inhalt.schreibe(s.neu, s.pfad, statt: s.alt, zeit: s.zeit) } catch {
                let rest = schritte[..<i].reversed().filter { t in
                    do { try Inhalt.schreibe(t.alt?.b, t.pfad, statt: try Inhalt(t.pfad), zeit: t.alt?.zeit); return false } catch { return true }
                }
                if rest.isEmpty { throw error }
                return rest
            }
        }
        return schritte
    }

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let w = try wurzel(album); var ordner: [String: [Bund]] = [:]
        return fotos.map { f in
            autoreleasepool {
                do {
                    let rel = f.pfad ?? "", o = (rel as NSString).deletingLastPathComponent
                    guard try Self.lies(rel, w + "/" + rel).id == f.id else { throw Fehler("wurde inzwischen geändert") }
                    if ordner[o] == nil { ordner[o] = Self.buendel(o, Self.inhalt(o.isEmpty ? w : w + "/" + o)?.dateien ?? []) }
                    guard let b = ordner[o]?.first(where: { $0.rel == rel }) else { throw Fehler("gibt es nicht mehr") }
                    let getan = try Self.schreibe(try Self.plan(w, b))
                    Self.abgelehnte.aendere { _ = $0[album, default: []].insert(rel) }
                    return Ergebnis(id: f.id, nach: String(decoding: try JSONEncoder().encode(getan.map(\.merker)), as: UTF8.self))
                } catch { return Ergebnis(id: f.id, fehler: meldung(error)) }
            }
        }
    }

    /// nil, wenn nichts zu tun ist
    private static func zurueck(_ wurzel: String, _ m: Merker) throws -> Schritt? {
        let p = wurzel + "/" + m.datei, bild = wurzel + "/" + m.bild
        guard stand(p) != nil else { return nil }                       // von Hand weggeräumt
        let i = try Inhalt(p), vorher = Dictionary(uniqueKeysWithValues: m.vorher.compactMap { k, v in XMP.Feld(rawValue: k).map { ($0, v) } })
        func schritt(_ neu: [UInt8]?, _ zeit: Date? = nil) -> Schritt? { neu == i.b ? nil : Schritt(pfad: p, alt: i, neu: neu, zeit: zeit, merker: m) }
        switch art(m.datei) {
        case .jpeg:
            let j = try JPEG(Leser(i.b)); guard let x = try j.paket.map(XMP.init) else { return nil }
            let z = try x.zurueck(vorher)
            return schritt(z.b == x.b ? i.b : try j.ersetze(i.b, m.neu && z.b == XMP.leer(nil).b ? nil : z.b))
        case .tiff:
            let t = try TIFF(Leser(i.b)); guard let x = try t.paket.map(XMP.init) else { return nil }
            let z = try x.zurueck(vorher)
            return schritt(z.b == x.b ? i.b : try t.ersetze(i.b, z.b))
        default:
            let x = try XMP(i.b), z = try x.zurueck(vorher)
            guard art(m.bild) == .dng, veraltet(p, bild) else { return schritt(m.neu && z.b != x.b && z.b == (try? keim(bild).b) ? nil : z.b) }
            // Lightroom hat inzwischen in die DNG-Datei geschrieben. Der alte Beiwagen darf nicht neuer werden als sie.
            if try eingebettet(bild)?.abgelehnt == true { throw Fehler("die Markierung steht jetzt in der DNG-Datei selbst, bitte nimm sie in Lightroom zurück") }
            return schritt(z.b, i.zeit)
        }
    }

    func zurueckholen(_ s: Sicherung) throws -> Int {
        let w = try wurzel(s.album_id); var n = 0, fehler: [String] = []
        for fid in s.entfernt {
            guard let t = s.verschoben?[fid], let merker = try? JSONDecoder().decode([Merker].self, from: Data(t.utf8)) else { continue }
            var gut = true
            for m in merker {
                autoreleasepool {
                    do { if let a = try Self.zurueck(w, m) { try Inhalt.schreibe(a.neu, a.pfad, statt: a.alt, zeit: a.zeit) } }
                    catch { gut = false; fehler.append("\((m.datei as NSString).lastPathComponent): \(meldung(error))") }
                }
            }
            if gut, let m = merker.first, Self.stand(w + "/" + m.bild) != nil { n += 1 }
        }
        if let e = fehler.first { throw Fehler("Bei \(anzahl(fehler.count, "Datei", "Dateien")) ließ sich die Markierung nicht zurücknehmen (\(e)). Versuche es noch einmal.") }
        return n
    }
}

// MARK: - XMP

/// Ändert einzelne Felder im XMP-Text und lässt jedes andere Zeichen stehen. Ein XML-Schreiber würde den Rest umformen.
struct XMP {
    enum Feld: String, CaseIterable {
        case pick, good, label, rating, endung, pruefsumme
        static let marken: [Feld] = [.pick, .good, .label, .rating]
        var raum: String {
            switch self {
            case .pick, .good: "http://ns.adobe.com/xmp/1.0/DynamicMedia/"
            case .label: "http://www.digikam.org/ns/1.0/"
            case .rating: "http://ns.adobe.com/xap/1.0/"
            case .endung, .pruefsumme: "http://ns.adobe.com/photoshop/1.0/"
            }
        }
        var kurz: String { switch self { case .pick, .good: "xmpDM"; case .label: "digiKam"; case .rating: "xmp"; default: "photoshop" } }
        var name: String { switch self { case .pick: "pick"; case .good: "good"; case .label: "PickLabel"; case .rating: "Rating"; case .endung: "SidecarForExtension"; case .pruefsumme: "EmbeddedXMPDigest" } }
        /// So sieht „abgelehnt“ aus: pick und good für Lightroom ab 13.2 und digiKam ab 8.5, PickLabel für jedes digiKam, Rating für Bridge und darktable
        var abgelehnt: String { switch self { case .pick, .rating: "-1"; case .good: "False"; default: "1" } }
        func istAbgelehnt(_ s: String?) -> Bool { s?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == abgelehnt.lowercased() }
    }
    struct Fund { var wert: String; var ort: Range<Int>; var ganz: Range<Int> }

    static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private(set) var b: [UInt8]
    private(set) var funde: [Feld: Fund] = [:]
    private var ende = 0                    // Beginn von </rdf:RDF>
    private var praefix = "rdf", ueber = "\"\""      // rdf:about mit Anführungszeichen, muss überall gleich sein

    /// Neuer, leerer Block: für einen Beiwagen mit Endung, sonst zum Einbetten
    static func leer(_ endung: String?) throws -> XMP {
        let kern = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\" x:xmptk=\"PhotoSort\">\n <rdf:RDF xmlns:rdf=\"\(rdf)\">\n"
            + (endung.map { "  <rdf:Description rdf:about=\"\" xmlns:photoshop=\"\(Feld.endung.raum)\" photoshop:SidecarForExtension=\"\($0)\"/>\n" } ?? "  <rdf:Description rdf:about=\"\"/>\n")
            + " </rdf:RDF>\n</x:xmpmeta>\n"
        return try XMP([UInt8]((endung == nil ? "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n" + kern + "<?xpacket end=\"w\"?>" : kern).utf8))
    }

    init(_ bytes: [UInt8]) throws {
        var b = bytes
        while b.last == 0 { b.removeLast() }                            // manche Kameras füllen mit Nullen auf
        self.b = b
        guard !b.contains(0), String(validating: b, as: UTF8.self) != nil, XMLParser(data: Data(b)).parse() else { throw Self.unklar }
        try zerlege()
    }
    private static let unklar = Fehler("hat beschädigte oder ungewöhnliche XMP-Angaben")

    private mutating func zerlege() throws {
        struct Ebene { var name: String; var raeume: [String: String]; var feld: (Feld, ab: Int, inhalt: Int)? }
        var stapel: [Ebene] = [], i = 0, rdfEbene: Int?, about: String?, fertig = false
        let n = b.count, b = b
        func text(_ r: Range<Int>) -> String { String(decoding: b[r], as: UTF8.self) }
        func bis(_ s: String, _ ab: Int) throws -> Int {
            let z = Array(s.utf8); var p = ab
            while p + z.count <= n { if b[p] == z[0], b[p..<p + z.count].elementsEqual(z) { return p + z.count }; p += 1 }
            throw Self.unklar
        }
        func beginnt(_ s: String) -> Bool { let z = Array(s.utf8); return i + z.count <= n && b[i..<i + z.count].elementsEqual(z) }
        func leer(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
        func mitRand(_ ab: Int) -> Int { var p = ab; while p > 0, leer(b[p - 1]) { p -= 1 }; return p }
        func aufgeloest(_ name: String, _ r: [String: String], attribut: Bool) -> (raum: String, name: String) {
            let t = name.split(separator: ":", maxSplits: 1).map(String.init)
            return t.count == 2 ? (r[t[0]] ?? "", t[1]) : (attribut ? "" : r[""] ?? "", name)
        }
        func feld(_ q: (raum: String, name: String)) -> Feld? { Feld.allCases.first { $0.raum == q.raum && $0.name == q.name } }
        func merke(_ f: Feld, _ ort: Range<Int>, _ ganz: Range<Int>) throws {
            guard funde[f] == nil else { throw Self.unklar }
            funde[f] = Fund(wert: text(ort), ort: ort, ganz: ganz)
        }
        while i < n {
            guard b[i] == 60 else { i += 1; continue }
            if beginnt("<?") { i = try bis("?>", i); continue }
            if beginnt("<!--") { i = try bis("-->", i); if stapel.last?.feld != nil { throw Self.unklar }; continue }
            if beginnt("<![CDATA[") { i = try bis("]]>", i); if stapel.last?.feld != nil { throw Self.unklar }; continue }
            if beginnt("<!") { throw Self.unklar }                       // DOCTYPE gehört nicht in XMP
            if beginnt("</") {
                let ab = i; i = try bis(">", i)
                guard let e = stapel.popLast() else { throw Self.unklar }
                if let (f, start, inhalt) = e.feld { try merke(f, inhalt..<ab, mitRand(start)..<i) }
                if stapel.count == rdfEbene { ende = ab; praefix = e.name.contains(":") ? String(e.name.split(separator: ":")[0]) : ""; rdfEbene = nil; fertig = true }
                continue
            }
            // Anfang eines Elements
            if stapel.last?.feld != nil { throw Self.unklar }             // unsere Felder sind immer einfacher Text
            let ab = i; i += 1
            func name() -> String { let s = i; while i < n, !leer(b[i]), b[i] != 61, b[i] != 62, b[i] != 47 { i += 1 }; return text(s..<i) }
            let el = name()
            var raeume = stapel.last?.raeume ?? [:], attribute: [(name: String, ort: Range<Int>, ganz: Range<Int>)] = [], zu = false
            while true {
                let rand = i
                while i < n, leer(b[i]) { i += 1 }
                guard i < n else { throw Self.unklar }
                if b[i] == 62 { i += 1; break }
                if b[i] == 47 { zu = true; i += 1; continue }
                let a = name()
                while i < n, leer(b[i]) || b[i] == 61 { i += 1 }
                guard i < n, b[i] == 34 || b[i] == 39 else { throw Self.unklar }
                let q = b[i], s = i + 1; i += 1
                while i < n, b[i] != q { i += 1 }
                guard i < n else { throw Self.unklar }
                if a == "xmlns" { raeume[""] = text(s..<i) } else if a.hasPrefix("xmlns:") { raeume[String(a.dropFirst(6))] = text(s..<i) }
                i += 1; attribute.append((a, s..<i - 1, rand..<i))
            }
            let was = aufgeloest(el, raeume, attribut: false), tiefe = stapel.count
            var e = Ebene(name: el, raeume: raeume, feld: nil)
            if was == (Self.rdf, "RDF") {
                guard rdfEbene == nil, !fertig, !zu, el.contains(":") else { throw Self.unklar }
                rdfEbene = tiefe
            } else if let r = rdfEbene, tiefe == r + 1 {
                guard was == (Self.rdf, "Description") else { throw Self.unklar }
                for a in attribute {
                    let q = aufgeloest(a.name, raeume, attribut: true)
                    if q.name == "about", q.raum == Self.rdf || a.name == "about", about == nil { about = text(a.ort.lowerBound - 1..<a.ort.upperBound + 1) }
                    if let f = feld(q) { try merke(f, a.ort, a.ganz) }
                }
            } else if let r = rdfEbene, tiefe == r + 2, let f = feld(was) {
                guard !zu, attribute.isEmpty else { throw Self.unklar }
                e.feld = (f, ab, i)
            }
            if !zu { stapel.append(e) }
        }
        guard fertig, stapel.isEmpty else { throw Self.unklar }
        ueber = about ?? "\"\""
    }

    /// nil: dazu steht nichts drin. Lightroom räumt beim Zurücknehmen nur sein eigenes Feld auf, deshalb gilt pick zuerst.
    var abgelehnt: Bool? {
        if let p = funde[.pick] { return Feld.pick.istAbgelehnt(p.wert) }
        if let l = funde[.label] { return Feld.label.istAbgelehnt(l.wert) }
        if let g = funde[.good] { return Feld.good.istAbgelehnt(g.wert) }
        return Feld.rating.istAbgelehnt(funde[.rating]?.wert) ? true : nil
    }

    private func mit(_ aenderungen: [(Range<Int>, String)]) throws -> XMP {
        var neu = b
        for (r, t) in aenderungen.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { neu.replaceSubrange(r, with: Array(t.utf8)) }
        return try XMP(neu)
    }
    /// Fehlende Felder kommen gesammelt in einen eigenen Abschnitt, der sich spurlos wieder herausnehmen lässt
    private func abschnitt(_ felder: [Feld]) -> String {
        var raeume: [String] = []
        for f in felder where !raeume.contains(" xmlns:\(f.kurz)=\"\(f.raum)\"") { raeume.append(" xmlns:\(f.kurz)=\"\(f.raum)\"") }
        return "<\(praefix):Description \(praefix):about=\(ueber)\(raeume.joined())\(felder.map { " \($0.kurz):\($0.name)=\"\($0.abgelehnt)\"" }.joined())/>"
    }
    /// Vergebene Sterne bleiben stehen: Rating kann nur Sterne oder „abgelehnt“ enthalten
    func markiert(sterne: Bool) throws -> XMP {
        let stern = funde[.rating].map { (Double($0.wert.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1) > 0 } ?? sterne
        let felder = Feld.marken.filter { $0 != .rating || !stern }, fehlend = felder.filter { funde[$0] == nil }
        var a = felder.compactMap { f in funde[f].map { ($0.ort, f.istAbgelehnt($0.wert) ? $0.wert : f.abgelehnt) } }
        if !fehlend.isEmpty { a.append((ende..<ende, abschnitt(fehlend))) }
        let x = try mit(a)
        guard x.abgelehnt == true, felder.allSatisfy({ $0.istAbgelehnt(x.funde[$0]?.wert) }) else { throw Self.unklar }
        return x
    }
    /// Setzt nur zurück, was noch auf „abgelehnt“ steht. Hat jemand das Feld inzwischen anders gesetzt, gilt das.
    func zurueck(_ vorher: [Feld: String]) throws -> XMP {
        let neu = Feld.marken.filter { vorher[$0] == nil }
        // Der eigene Abschnitt ist noch unverändert da: ganz heraus damit
        for f in [neu, neu.filter { $0 != .rating }] where !f.isEmpty {
            let t = Array(abschnitt(f).utf8)
            if let r = b.firstRange(of: t) { return try mit([(r, "")]).zurueck(vorher) }
        }
        return try mit(Feld.marken.compactMap { f in
            guard let da = funde[f], f.istAbgelehnt(da.wert) else { return nil }
            guard let alt = vorher[f] else { return (da.ganz, "") }
            return (da.ort, alt)
        })
    }

    /// Bringt ein Paket mit Leerzeichen vor dem Ende auf genau diese Länge. nil, wenn es nicht passt.
    static func passe(_ p: [UInt8], _ laenge: Int) -> [UInt8]? {
        let ende = p.lastRange(of: Array("<?xpacket end".utf8))?.lowerBound ?? p.count
        if p.count <= laenge { return p[..<ende] + [UInt8](repeating: 32, count: laenge - p.count) + p[ende...] }
        var luft = ende; while luft > 0, [32, 9, 10, 13].contains(p[luft - 1]) { luft -= 1 }
        return ende - luft >= p.count - laenge ? Array(p[..<(ende - (p.count - laenge))] + p[ende...]) : nil
    }
}

private extension Array where Element == UInt8 {
    func firstRange(of z: [UInt8]) -> Range<Int>? { Data(self).range(of: Data(z)).map { $0.lowerBound..<$0.upperBound } }
    func lastRange(of z: [UInt8]) -> Range<Int>? { Data(self).range(of: Data(z), options: .backwards).map { $0.lowerBound..<$0.upperBound } }
}

// MARK: - JPEG und TIFF

/// Liest Ausschnitte einer Datei, ohne sie ganz zu laden
final class Leser {
    let n: Int
    private var fd: Int32 = -1, ab = 0, puffer: [UInt8]
    init(_ b: [UInt8]) { n = b.count; puffer = b }
    init(_ pfad: String) throws {
        fd = open(pfad, O_RDONLY); var s = stat()
        guard fd >= 0, fstat(fd, &s) == 0 else { if fd >= 0 { close(fd) }; throw Fehler("ist nicht lesbar") }
        n = Int(s.st_size); puffer = []
    }
    deinit { if fd >= 0 { close(fd) } }
    func lies(_ p: Int, _ anzahl: Int) throws -> [UInt8] {
        guard p >= 0, anzahl >= 0, p + anzahl <= n else { throw Fehler("ist beschädigt") }
        if p < ab || p + anzahl > ab + puffer.count {
            var neu = [UInt8](repeating: 0, count: min(n - p, max(anzahl, 1 << 16))), da = 0
            while da < neu.count {
                let k = neu.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + da, $0.count - da, off_t(p + da)) }
                guard k > 0 else { throw Fehler("ist nicht lesbar") }
                da += k
            }
            ab = p; puffer = neu
        }
        return Array(puffer[p - ab..<p - ab + anzahl])
    }
}

struct JPEG {
    private(set) var paket: [UInt8]?        // XMP ohne Vorspann
    private(set) var bilddaten = 0          // ab hier kommen die Bilddaten
    private var ort: Range<Int>?, platz = 2, mpfVorher = false
    private static let xmp = Array("http://ns.adobe.com/xap/1.0/\0".utf8), mehr = Array("http://ns.adobe.com/xmp/extension/\0".utf8)

    init(_ l: Leser) throws {
        let kaputt = Fehler("ist kein gültiges JPEG")
        guard l.n > 4, try l.lies(0, 2) == [0xFF, 0xD8] else { throw kaputt }
        var pos = 2, vorn = true, mpf = false, bild = false, erweitert: [UInt8] = []
        while true {
            let k = try l.lies(pos, 4), n = Int(k[2]) << 8 | Int(k[3])
            guard k[0] == 0xFF else { throw kaputt }
            if k[1] == 0xFF { pos += 1; continue }                      // erlaubte Füllbytes
            if k[1] == 0xDA { break }
            guard k[1] >= 0xC0, !(0xD0...0xD9).contains(k[1]), n >= 2, pos + 2 + n <= l.n else { throw kaputt }
            if (0xC0...0xCF).contains(k[1]), ![0xC4, 0xC8, 0xCC].contains(k[1]) { bild = true }
            var kopf = k[1] == 0xE0
            if k[1] == 0xE1 {
                let d = try l.lies(pos + 4, n - 2)
                if d.starts(with: [69, 120, 105, 102, 0]) { kopf = true }
                else if d.starts(with: Self.xmp) {
                    guard ort == nil else { throw Fehler("enthält XMP-Angaben doppelt") }
                    paket = Array(d.dropFirst(Self.xmp.count)); ort = pos..<pos + 2 + n; mpfVorher = mpf
                } else if d.starts(with: Self.mehr) { erweitert += d.dropFirst(Self.mehr.count + 40) }     // nach Kennung, Länge und Versatz
            }
            if k[1] == 0xE2, try l.lies(pos + 4, min(4, n - 2)) == [77, 80, 70, 0] { mpf = true }
            pos += 2 + n
            if kopf, vorn { platz = pos } else { vorn = false }
        }
        guard bild else { throw kaputt }
        bilddaten = pos
        // Lange XMP-Angaben stehen zum Teil in eigenen Blöcken. Die bleiben, wie sie sind, also darf dort keines unserer Felder stehen.
        if !erweitert.isEmpty {
            let t = String(decoding: erweitert, as: UTF8.self)
            if [":pick", ":good", ":PickLabel", "xmp:Rating"].contains(where: { t.contains($0 + "=") || t.contains($0 + ">") }) { throw Fehler("hat ungewöhnlich verteilte XMP-Angaben") }
        }
    }

    /// Tauscht nur den XMP-Block aus, nil entfernt ihn
    func ersetze(_ b: [UInt8], _ neu: [UInt8]?) throws -> [UInt8] {
        let weg = ort ?? platz..<platz, grenze = 0xFFFF - 2 - Self.xmp.count
        var r = b, block: [UInt8] = []
        if var p = try neu ?? (mpfVorher ? XMP.leer(nil).b : nil) {
            // Der Verweis auf Zusatzbilder (MPF) zählt ab seiner eigenen Stelle: Dahinter darf sich die Länge nicht ändern.
            if mpfVorher { guard let q = XMP.passe(p, paket!.count) else { throw Fehler("hat keinen Platz für die Markierung") }; p = q }
            if p.count > grenze { guard let q = XMP.passe(p, grenze) else { throw Fehler("hat keinen Platz für die Markierung") }; p = q }
            let n = p.count + 2 + Self.xmp.count
            block = [0xFF, 0xE1, UInt8(n >> 8), UInt8(n & 255)] + Self.xmp + p
        }
        r.replaceSubrange(weg, with: block)
        // Gegenprobe: Alles außerhalb des XMP-Blocks ist Byte für Byte gleich
        let ende = weg.lowerBound + block.count
        guard r[..<weg.lowerBound] == b[..<weg.lowerBound], r[ende...] == b[weg.upperBound...], (try? JPEG(Leser(r))) != nil else { throw Fehler("ließ sich nicht sicher ändern") }
        return r
    }
}

/// TIFF und das verwandte DNG. Ist im XMP-Block kein Platz, kommt der neue ans Ende der Datei, und nur der Verweis darauf ändert sich.
struct TIFF {
    private(set) var paket: [UInt8]?
    private var klein = false, ifd = 0, felder: [[UInt8]] = [], rest: [UInt8] = [], stelle: Int?, ort: Range<Int>?

    init(_ l: Leser) throws {
        let k = try l.lies(0, 8)
        klein = k[0] == 0x49
        guard k[0] == k[1], klein || k[0] == 0x4D, u(k[2..<4]) == 42 else { throw Fehler("ist kein TIFF, das sich sicher ändern lässt") }
        ifd = u(k[4..<8])
        let z = u(try l.lies(ifd, 2)[...]), alles = try l.lies(ifd + 2, z * 12 + 4)
        felder = (0..<z).map { Array(alles[$0 * 12..<$0 * 12 + 12]) }; rest = Array(alles.suffix(4))
        if let i = felder.firstIndex(where: { u($0[0..<2]) == 700 }) {
            let typ = u(felder[i][2..<4]), n = u(felder[i][4..<8]), p = u(felder[i][8..<12])
            guard typ == 1 || typ == 7, n > 4, p + n <= l.n else { throw Fehler("hat beschädigte XMP-Angaben") }
            stelle = i; ort = p..<p + n; paket = try l.lies(p, n)
        }
    }
    private func u(_ b: ArraySlice<UInt8>) -> Int { (klein ? Array(b.reversed()) : Array(b)).reduce(0) { $0 << 8 | Int($1) } }
    private func p(_ v: Int, _ n: Int) -> [UInt8] { let a = (0..<n).map { UInt8(v >> (8 * $0) & 255) }; return klein ? a : a.reversed() }

    func ersetze(_ b: [UInt8], _ neu: [UInt8]) throws -> [UInt8] {
        var r = b
        if let ort, let q = XMP.passe(neu, ort.count) { r.replaceSubrange(ort, with: q); return r }
        let q = XMP.passe(neu, neu.count + 2048)!                        // Luft, damit es beim nächsten Mal an Ort und Stelle geht
        if r.count % 2 == 1 { r.append(0) }
        let start = r.count, eintrag = p(700, 2) + p(1, 2) + p(q.count, 4) + p(start, 4)
        r += q; if r.count % 2 == 1 { r.append(0) }
        if let stelle { let o = ifd + 2 + 12 * stelle; r.replaceSubrange(o..<o + 12, with: eintrag) } else {
            let liste = (felder + [eintrag]).sorted { u($0[0..<2]) < u($1[0..<2]) }
            r.replaceSubrange(4..<8, with: p(r.count, 4)); r += p(liste.count, 2) + liste.flatMap { $0 } + rest
        }
        guard r.count < 0xFFFF_FFFF, try TIFF(Leser(r)).paket == q else { throw Fehler("ließ sich nicht sicher ändern") }
        return r
    }
}

// MARK: - Schreiben

/// Inhalt einer Datei mit ihrem Stand beim Lesen
struct Inhalt {
    let b: [UInt8]
    fileprivate let s: stat
    var zeit: Date { Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9) }
    init(_ pfad: String) throws {
        var s = stat(); guard lstat(pfad, &s) == 0 else { throw Fehler("gibt es nicht mehr") }
        self.s = s; b = [UInt8](try Data(contentsOf: URL(fileURLWithPath: pfad)))
        guard b.count == Int(s.st_size) else { throw Fehler("ist nicht vollständig lesbar") }
    }
    private func gilt(_ pfad: String) -> Bool {
        var t = stat()
        return lstat(pfad, &t) == 0 && t.st_ino == s.st_ino && t.st_size == s.st_size && t.st_mtimespec.tv_sec == s.st_mtimespec.tv_sec && t.st_mtimespec.tv_nsec == s.st_mtimespec.tv_nsec
    }

    /// Schreibt erst eine Zwischendatei, prüft sie und tauscht dann in einem Zug. `statt` nil: neue Datei, `neu` nil: Datei entfernen.
    /// Rechte, Finder-Etiketten und Erstellungsdatum bleiben. Das Änderungsdatum wird neu, damit andere Programme die Änderung bemerken.
    static func schreibe(_ neu: [UInt8]?, _ pfad: String, statt: Inhalt?, zeit: Date? = nil) throws {
        let fm = FileManager.default, u = URL(fileURLWithPath: pfad)
        if let statt {
            guard statt.gilt(pfad) else { throw Fehler("wurde gerade von einem anderen Programm geändert") }
            guard access(pfad, W_OK) == 0, statt.s.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) == 0 else { throw Fehler("ist schreibgeschützt") }
        }
        guard let neu else { guard unlink(pfad) == 0 else { throw Fehler("ließ sich nicht zurücksetzen") }; return }
        let tmp = u.deletingLastPathComponent().appendingPathComponent(".\(u.lastPathComponent).photosort")
        try? fm.removeItem(at: tmp); defer { try? fm.removeItem(at: tmp) }
        do { try Data(neu).write(to: tmp) } catch { throw Fehler("ließ sich nicht speichern: \(error.localizedDescription)") }
        if let statt {
            if copyfile(pfad, tmp.path, nil, copyfile_flags_t(COPYFILE_METADATA)) != 0 {
                chmod(tmp.path, statt.s.st_mode & 0o7777)
                guard listxattr(pfad, nil, 0, 0) <= max(0, listxattr(tmp.path, nil, 0, 0)) else { throw Fehler("hat Zusatzangaben, die sich nicht übernehmen ließen") }
            }
            let geburt = Double(statt.s.st_birthtimespec.tv_sec) + Double(statt.s.st_birthtimespec.tv_nsec) / 1e9
            try? fm.setAttributes([.creationDate: min(Date(timeIntervalSince1970: geburt), statt.zeit), .modificationDate: zeit ?? .now], ofItemAtPath: tmp.path)
        }
        let fd = open(tmp.path, O_RDONLY); if fd >= 0 { fsync(fd); close(fd) }
        guard try Data(contentsOf: tmp) == Data(neu) else { throw Fehler("ließ sich nicht fehlerfrei speichern") }
        if let statt {
            guard statt.gilt(pfad) else { throw Fehler("wurde gerade von einem anderen Programm geändert") }
            guard rename(tmp.path, pfad) == 0 else { throw Fehler("ließ sich nicht speichern") }
        } else if renamex_np(tmp.path, pfad, UInt32(RENAME_EXCL)) != 0 {
            // Netzlaufwerke kennen das Tauschen ohne Überschreiben oft nicht
            guard errno == ENOTSUP || errno == EINVAL, !fm.fileExists(atPath: pfad), rename(tmp.path, pfad) == 0 else { throw Fehler("bekam keinen Beiwagen") }
        }
    }
}
