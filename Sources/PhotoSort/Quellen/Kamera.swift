import CoreGraphics
import Foundation
import ImageCaptureCore
import ImageIO
import UniformTypeIdentifiers

/// Fotos auf einem angeschlossenen iPhone, iPad oder einer Kamera. Jeder Monat erscheint wie ein Album. Das Gerät wird nur gelesen:
/// Gelöscht, umbenannt oder dorthin geschrieben wird nie. Die behaltenen Fotos kommen als Kopie auf den Mac.
final class Kamera: Quelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: L("iPhone und Kamera"), symbol: "iphone", unter: L("Per Kabel angeschlossen"),
        text: L("Vergleicht die Fotos auf deinem iPhone, iPad oder deiner Kamera, bevor du sie auf den Mac holst. Jeder Monat erscheint wie ein Album. Schließe das Gerät per Kabel an, entsperre es und tippe auf „Vertrauen“."),
        aktion: .kopieren, wo: L("Auf dem Gerät"), bleibt: L("Auf dem Gerät"),
        grenze: L("Auf dem Gerät wird nie etwas gelöscht oder geändert. Videos werden nicht gezeigt. Nutzt du iCloud-Fotos mit „Speicher optimieren“, können Fotos fehlen, deren Original nur in iCloud liegt. Damit Fotos nicht in JPEG umgewandelt ankommen, wähle auf dem iPhone unter „Einstellungen“, „Apps“, „Fotos“ ganz unten „Originale behalten“."))

    let id = QuellenID.kamera
    let parallel = 3                     // Das Kabel überträgt nacheinander. Mehr Fäden helfen nur beim Verkleinern.
    private let geraete: Geraete
    private let gemerkt = Kasten<[String: (geraet: KameraGeraet, fotos: [String: Motiv])]>([:])
    private let lagen = Kasten<[String: Int]>([:])                     // Foto -> EXIF-Ausrichtung
    private let zuKlein = Kasten<[String: Int]>([:])                   // Gerät -> so oft hintereinander kam nur ein winziges Vorschaubild
    private let laden = NSLock()

    init(_ geraete: Geraete = EchteGeraete()) { self.geraete = geraete }

    // MARK: Aus Dateien werden Fotos

    /// Ein Foto mit allen Dateien, die dazugehören. Die gezeigte steht vorn.
    struct Motiv: Sendable {
        var id = ""
        var dateien: [KameraDatei]
        var haupt: KameraDatei { dateien[0] }
        var monat: String {
            guard let z = haupt.zeit else { return "ohne" }
            let k = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: z)
            return String(format: "%04d-%02d", k.year!, k.month!)
        }
    }

    /// RAW und JPEG derselben Aufnahme sind ein Foto, ebenso ein auf dem iPhone bearbeitetes Foto (IMG_E1234) und sein Original (IMG_1234).
    /// Das Video eines Live Photos, AAE- und XMP-Dateien gehören dazu. Im Zweifel bleiben Bilder getrennt, damit keins übersehen wird.
    static func motive(_ alle: [KameraDatei]) -> [Motiv] {
        let sichtbar = alle.filter { !$0.name.hasPrefix(".") }.sorted { ($0.ordner, $0.name) < ($1.ordner, $1.name) }
        let nach = Dictionary(sichtbar.map { ($0.nr, $0) }, uniquingKeysWith: { a, _ in a })
        var fest = Set<Int>()            // RAW-Dateien, die das Gerät selbst einem anderen Bild zuordnet
        for d in sichtbar where d.istBild && !d.istRaw { fest.formUnion(d.beiwagen.filter { nach[$0]?.istRaw == true }) }
        var r: [Motiv] = []
        for (_, g) in Dictionary(grouping: sichtbar, by: { $0.ordner + "|" + $0.stamm }) {
            var neu: [Motiv] = []
            let bilder = g.filter(\.istBild), e = bilder.filter { $0.bearbeitet && !$0.istRaw }, n = bilder.filter { !$0.bearbeitet && !$0.istRaw }
            var raw = bilder.filter { $0.istRaw && !fest.contains($0.nr) }
            if e.count == 1, n.count <= 1 { neu = [Motiv(dateien: e + n + raw)]; raw = [] } else { neu = (e + n).map { Motiv(dateien: [$0]) } }
            for d in raw {
                if let i = neu.firstIndex(where: { m in m.haupt.zeit.flatMap { a in d.zeit.map { abs(a.timeIntervalSince($0)) <= 5 } } ?? true }) { neu[i].dateien.append(d) }
                else { neu.append(Motiv(dateien: [d])) }
            }
            // Ein langes Video mit zufällig gleichem Namen ist kein Live Photo
            let rest = g.filter { !$0.istBild && !($0.istVideo && $0.dauer > 10) }
            for i in neu.indices {
                let erklaert = neu[i].dateien.flatMap(\.beiwagen).compactMap { nach[$0] }.filter { !$0.istBild || $0.istRaw }
                for d in rest + erklaert where !neu[i].dateien.contains(where: { $0.nr == d.nr }) { neu[i].dateien.append(d) }
            }
            r += neu
        }
        r.sort { a, b in
            let x = a.haupt.zeit ?? .distantFuture, y = b.haupt.zeit ?? .distantFuture
            return x != y ? x < y : (a.haupt.ordner, a.haupt.name) < (b.haupt.ordner, b.haupt.name)
        }
        var gesehen: [String: Int] = [:]
        for i in r.indices {
            let k = kennung(r[i].haupt), n = gesehen[k, default: 0]
            gesehen[k] = n + 1; r[i].id = n == 0 ? k : "\(k)-\(n + 1)"
        }
        return r
    }
    /// Bleibt nach dem Wiederanschließen gleich. Von der Zeit zählen nur Minuten und Sekunden der Viertelstunde,
    /// damit eine andere Zeitzone am Mac die Kennung nicht ändert.
    static func kennung(_ d: KameraDatei) -> String {
        let z = d.zeit.map { s in String(((Int(s.timeIntervalSince1970.rounded(.down)) % 900) + 900) % 900) } ?? ""
        return Kennung.kurz("\(d.name)|\(d.bytes)|\(z)", 24)
    }

    // MARK: Alben

    private static func teile(_ album: String) -> (geraet: String, monat: String) {
        let t = album.split(separator: "_", maxSplits: 2).map(String.init)
        return t.count == 3 ? (t[1], t[2]) : ("", "")
    }
    private static func monatsname(_ m: String) -> String {
        guard let d = Zeit.lies(m + "-01T12:00:00") else { return L("Ohne Datum") }
        let f = DateFormatter(); f.locale = sprache; f.dateFormat = "LLLL yyyy"
        return f.string(from: d)
    }
    private func merke(_ g: KameraGeraet, _ m: [Motiv]) {
        gemerkt.aendere { $0[Kennung.kurz(g.id)] = (g, Dictionary(m.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) }
    }

    func alben() throws -> [AlbumInfo] {
        let da = try geraete.suche()
        if da.isEmpty {
            // Schon geladene Monate lassen sich auch ohne Gerät durchsehen
            if Ablage.alben(.kamera).isEmpty { return [] }
            throw Fehler("Kein Gerät gefunden. Schließe es per Kabel an und entsperre es.")
        }
        let r = Kasten<[AlbumInfo]>([]), fehler = Kasten<[(KameraGeraet, Error)]>([])
        PhotoSort.parallel(da, 4) { [self] g in
            do {
                let (dateien, alles) = try geraete.dateien(g.id, eilig: true) { _, _, _ in }
                let m = Self.motive(dateien); merke(g, m)
                if m.isEmpty, alles { throw Fehler("Auf „\(g.name)“ sind keine Fotos zu sehen. Entsperre das Gerät und versuche es noch einmal. Bei iCloud-Fotos mit „Speicher optimieren“ liegen die Originale oft nur in iCloud.") }
                var l = Dictionary(grouping: m, by: \.monat).map { monat, f in
                    let neu = f.last { $0.haupt.zeit != nil } ?? f[0]
                    return AlbumInfo(id: Kennung.album(.kamera, g.id, monat), quelle: .kamera, name: "\(Self.monatsname(monat)), \(g.name)", anzahl: f.count,
                                     titelbild: neu.id, geaendert: neu.haupt.zeit.map(Zeit.iso))
                }
                if !alles { l.append(hinweiskarte(g, "liest", L("\(g.name) wird noch gelesen"), L("Auf dem Gerät liegen sehr viele Fotos. Klicke gleich auf „Aktualisieren“, dann erscheinen auch die übrigen Monate."))) }
                r.aendere { $0 += l }
            } catch { fehler.aendere { $0.append((g, error)) } }
        }
        if r.wert.isEmpty, let e = fehler.wert.first { throw e.1 }
        return r.wert + fehler.wert.map { g, e in hinweiskarte(g, "zu", L("\(g.name) ist nicht bereit"), meldung(e)) }
    }
    private func hinweiskarte(_ g: KameraGeraet, _ id: String, _ name: String, _ text: String) -> AlbumInfo {
        AlbumInfo(id: Kennung.album(.kamera, g.id, id), quelle: .kamera, name: name, anzahl: 0, ort: text, erreichbar: false)
    }

    /// Liest das Gerät vollständig, auch wenn es dauert
    private func katalog(_ album: String, _ melde: Melde) throws -> (KameraGeraet, [Motiv]) {
        let k = Self.teile(album).geraet
        guard let g = try geraete.suche().first(where: { Kennung.kurz($0.id) == k }) else {
            throw Fehler("Das Gerät zu diesem Album ist nicht angeschlossen. Stecke das Kabel ein, entsperre das Gerät und versuche es noch einmal.")
        }
        let m = Self.motive(try geraete.dateien(g.id, eilig: false, melde: melde).dateien)
        merke(g, m)
        return (g, m)
    }
    private func motiv(_ foto: String, _ album: String) throws -> (KameraGeraet, Motiv) {
        let k = Self.teile(album).geraet
        laden.lock(); defer { laden.unlock() }
        if gemerkt.wert[k]?.fotos[foto] == nil { _ = try katalog(album) { _, _, _ in } }
        guard let da = gemerkt.wert[k], let m = da.fotos[foto] else { throw Fehler("Das Foto ist nicht mehr auf dem Gerät.") }
        return (da.geraet, m)
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let (g, alle) = try katalog(album.id, melde), monat = Self.teile(album.id).monat
        let m = alle.filter { $0.monat == monat }
        if m.isEmpty { throw Fehler("Aus diesem Monat sind keine Fotos mehr auf dem Gerät.") }
        let neu = m.filter { alt[$0.id] == nil }, gelesen = Kasten<[String: Foto]>([:]), leer = Kasten(0), halt = Kasten<Error?>(nil)
        for i in stride(from: 0, to: neu.count, by: 16) {
            try melde(L("Fotos werden aufgelistet"), i, neu.count)
            PhotoSort.parallel(Array(neu[i..<min(i + 16, neu.count)]), 4) { [self] x in
                if halt.wert != nil { return }
                var a: KameraAngaben?
                if leer.wert < 3 {                           // Manche Geräte liefern keine Bildangaben, dann nicht jedes Mal warten
                    do { a = try geraete.angaben(g.id, x.haupt.nr) } catch let e as KameraFehler where e.endgueltig { return halt.aendere { $0 = e } } catch {}
                    leer.aendere { $0 = a == nil ? $0 + 1 : 0 }
                }
                if let l = a?.lage { lagen.aendere { $0[x.id] = l } }
                let f = Self.foto(x, a)
                gelesen.aendere { $0[x.id] = f }
            }
            if let e = halt.wert { throw e }
        }
        return m.compactMap { alt[$0.id] ?? gelesen.wert[$0.id] }
    }
    private static func foto(_ m: Motiv, _ a: KameraAngaben?) -> Foto {
        let d = m.haupt, f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var b = a?.breite ?? (d.breite > 0 ? d.breite : nil), h = a?.hoehe ?? (d.hoehe > 0 ? d.hoehe : nil)
        if (a?.lage ?? 1) >= 5 { swap(&b, &h) }
        return Foto(id: m.id, name: d.name, zeit: a?.zeit ?? d.zeit.map(f.string) ?? "", breite: b, hoehe: h, bytes: d.bytes > 0 ? d.bytes : nil)
    }

    // MARK: Bilder

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let t = album.titelbild else { throw Fehler("Kein Titelbild.") }
        let (g, m) = try motiv(t, album.id)
        return try bild(g, m, 480, mindestens: 160)
    }
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) {
        let (g, m) = try motiv(foto.id, album)
        return (try Bilddatei.jpeg(try bild(g, m, 1600, mindestens: 1200)), "jpg")
    }

    /// Nimmt das Vorschaubild vom Gerät nur, wenn es groß genug und sicher richtig herum ist. Sonst kommt das Original kurz auf den Mac.
    private func bild(_ g: KameraGeraet, _ m: Motiv, _ seite: Int, mindestens: Int) throws -> CGImage {
        let d = m.haupt
        if mindestens < 1000 || zuKlein.wert[g.id, default: 0] < 3 {
            do {
                if let b = try geraete.vorschaubild(g.id, d.nr, seite: seite), let q = CGImageSourceCreateWithData(b as CFData, nil),
                   let e = CGImageSourceCopyPropertiesAtIndex(q, 0, nil) as? [CFString: Any] {
                    let lang = max(e[kCGImagePropertyPixelWidth] as? Int ?? 0, e[kCGImagePropertyPixelHeight] as? Int ?? 0)
                    if mindestens >= 1000 { zuKlein.aendere { $0[g.id] = lang < mindestens ? $0[g.id, default: 0] + 1 : 0 } }
                    if lang >= mindestens {
                        // Ohne eigene Angabe im Vorschaubild ist nur bei aufrechten Originalen klar, wie herum es gehört
                        var sicher = (e[kCGImagePropertyOrientation] as? Int ?? 1) > 1
                        if !sicher { sicher = try lage(g, m) == 1 }
                        if sicher, let k = CGImageSourceCreateThumbnailAtIndex(q, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: seite] as CFDictionary) { return k }
                    }
                }
            } catch let e as KameraFehler where e.endgueltig { throw e } catch {}      // dann eben das Original
        }
        let ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-kamera-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: ort, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ort) }
        let u = ort.appendingPathComponent(Self.dateiname(d.name))
        try geraete.lade(g.id, d.nr, nach: u) {}
        try Self.pruefe(u, d)
        guard let b = Bilddatei.klein(u, seite) else { throw Fehler("Die Datei ist nicht lesbar.") }
        return b
    }
    private func lage(_ g: KameraGeraet, _ m: Motiv) throws -> Int? {
        if let l = lagen.wert[m.id] { return l }
        let l = try geraete.angaben(g.id, m.haupt.nr)?.lage
        if let l { lagen.aendere { $0[m.id] = l } }
        return l
    }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Foto ließ", "Fotos ließen")) sich nicht vom Gerät laden. \(fehler.count == 1 ? L("Es fehlt") : L("Sie fehlen")) hier und \(fehler.count == 1 ? L("wird") : L("werden")) auch nicht mitkopiert. \(fehler.first?.text ?? "") „Album neu laden“ versucht es noch einmal.")
    }

    // MARK: Am Gerät ändert sich nie etwas

    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] { throw Fehler("Auf dem Gerät löscht PhotoSort nichts. Du kannst die behaltenen Fotos auf den Mac kopieren.") }
    func zurueckholen(_ s: Sicherung) throws -> Int { throw Fehler("Auf dem Gerät wurde nichts entfernt, deshalb gibt es nichts zurückzuholen.") }

    // MARK: Kopieren

    /// Der Name kommt vom Gerät und darf nie aus dem Zielordner hinausführen
    static func dateiname(_ s: String) -> String {
        var n = String(s.map { $0 == "/" || $0 == ":" || $0.unicodeScalars.contains { $0.value < 32 } ? "_" : $0 })
        while n.hasPrefix(".") { n.removeFirst() }
        return n.isEmpty ? L("Foto") : n
    }
    /// Namen aller Dateien eines Fotos, beim zweiten Versuch mit „ (2)“. Die Dateien eines Fotos behalten so immer dieselbe Nummer.
    static func namen(_ m: Motiv, _ n: Int) -> [String] {
        var da = Set<String>()
        return m.dateien.map { d in
            let s = dateiname(d.name) as NSString, end = s.pathExtension.isEmpty ? "" : ".\(s.pathExtension)", stamm = s.deletingPathExtension + (n > 1 ? " (\(n))" : "")
            var name = stamm + end, k = 2
            while !da.insert(name.lowercased()).inserted { name = "\(stamm)_\(k)\(end)"; k += 1 }
            return name
        }
    }
    private static func groesse(_ u: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.intValue }
    /// Meldet eine halb geladene Datei. Kleiner als angekündigt darf nur ein JPEG sein, das das iPhone erst umgewandelt hat, und nur mit richtigem Ende.
    private static func pruefe(_ u: URL, _ d: KameraDatei) throws {
        let n = groesse(u) ?? 0
        if n > 0, n >= d.bytes { return }
        if n > 0, ["jpg", "jpeg"].contains((d.name as NSString).pathExtension.lowercased()), let h = try? FileHandle(forReadingFrom: u) {
            defer { try? h.close() }
            try h.seek(toOffset: UInt64(max(0, n - 65536)))
            var ende = [UInt8](try h.readToEnd() ?? Data())
            while ende.last == 0 { ende.removeLast() }
            if ende.suffix(2) == [0xFF, 0xD9] { return }
        }
        throw Fehler("kam nur unvollständig an")
    }

    func kopieren(_ album: String, _ fotos: [Foto], nach ziel: URL, melde: Melde) throws -> [Ergebnis] {
        let fm = FileManager.default, schritt = L("Fotos werden kopiert")
        var istOrdner: ObjCBool = false
        guard fm.fileExists(atPath: ziel.path, isDirectory: &istOrdner), istOrdner.boolValue else { throw Fehler("Der Ordner „\(ziel.lastPathComponent)“ ist nicht erreichbar.") }
        try melde(schritt, 0, fotos.count)
        let (g, alle) = try katalog(album) { _, _, _ in try melde(schritt, 0, fotos.count) }
        let da = Dictionary(alle.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        let fehlt = fotos.compactMap { da[$0.id] }.reduce(0) { s, m in s + zip(m.dateien, Self.namen(m, 1)).reduce(0) { Self.groesse(ziel.appendingPathComponent($1.1)) == $1.0.bytes ? $0 : $0 + $1.0.bytes } }
        if let frei = try? ziel.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            let platz = max(Int(frei.volumeAvailableCapacityForImportantUsage ?? 0), frei.volumeAvailableCapacity ?? 0)
            if platz > 0, fehlt > platz { throw Fehler("Der Platz reicht nicht. Nötig sind etwa \(Int64(fehlt).formatted(.byteCount(style: .file))), frei sind \(Int64(platz).formatted(.byteCount(style: .file))).") }
        }

        // Erst in einen versteckten Ordner daneben, dann fertig an den Platz. Halbe Dateien tragen so nie den endgültigen Namen.
        let lager = ziel.appendingPathComponent(".photosort-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: lager, withIntermediateDirectories: false) } catch { throw Fehler("In den Ordner „\(ziel.lastPathComponent)“ lässt sich nicht schreiben. Wähle einen anderen.") }
        defer { try? fm.removeItem(at: lager) }

        var r: [Ergebnis] = [], vergeben: [String: Int] = [:], schluss: Error?, abbruch: Error?
        for (i, f) in fotos.enumerated() {
            try melde(schritt, i, fotos.count)
            if schluss != nil { r.append(Ergebnis(id: f.id, fehler: L("wurde nicht mehr kopiert"))); continue }
            guard let m = da[f.id] else { r.append(Ergebnis(id: f.id, fehler: L("ist nicht mehr auf dem Gerät"))); continue }
            do {
                let name = try kopiere(g, m, Zeit.lies(f.zeit) ?? m.haupt.zeit, ziel, lager, &vergeben) {
                    do { try melde(schritt, i, fotos.count) } catch { abbruch = error; throw error }
                }
                r.append(Ergebnis(id: f.id, nach: name))
            } catch {
                if let a = abbruch { throw a }
                if Self.endgueltig(error) || !fm.fileExists(atPath: lager.path) { schluss = error }
                r.append(Ergebnis(id: f.id, fehler: schluss == nil ? meldung(error) : L("wurde nicht mehr kopiert (\(meldung(error)))")))
            }
        }
        if let s = schluss, !r.contains(where: { $0.fehler == nil }) { throw s }
        try? melde(schritt, fotos.count, fotos.count)
        return r
    }
    /// Danach geht es mit keinem Foto mehr weiter
    private static func endgueltig(_ e: Error) -> Bool {
        if let k = e as? KameraFehler { return k.endgueltig }
        return [.fileWriteOutOfSpace, .fileWriteVolumeReadOnly].contains((e as? CocoaError)?.code)
    }

    /// Kopiert alle Dateien eines Fotos und liefert den Namen der ersten. Was schon da ist, wird nicht noch einmal geladen.
    private func kopiere(_ g: KameraGeraet, _ m: Motiv, _ zeit: Date?, _ ziel: URL, _ lager: URL, _ vergeben: inout [String: Int], weiter: () throws -> Void) throws -> String {
        let fm = FileManager.default
        var geladen: [Int: URL] = [:]
        defer { for u in geladen.values { try? fm.removeItem(at: u) } }
        func hole(_ d: KameraDatei) throws -> URL {
            if let u = geladen[d.nr] { return u }
            let u = lager.appendingPathComponent("\(d.nr)-\(Self.dateiname(d.name))")
            geladen[d.nr] = u
            do { try geraete.lade(g.id, d.nr, nach: u, weiter: weiter); try Self.pruefe(u, d) } catch { geladen[d.nr] = nil; try? fm.removeItem(at: u); throw error }
            if let z = zeit { try? fm.setAttributes([.creationDate: z, .modificationDate: z], ofItemAtPath: u.path) }
            return u
        }
        func gleich(_ u: URL, _ d: KameraDatei) throws -> Bool {
            let a = try fm.attributesOfItem(atPath: u.path)
            guard a[.type] as? FileAttributeType == .typeRegular else { return false }
            let groesse = (a[.size] as? NSNumber)?.intValue == d.bytes
            let datum = zeit.flatMap { z in (a[.modificationDate] as? Date).map { abs($0.timeIntervalSince(z)) <= 2 } } ?? false      // FAT rundet auf zwei Sekunden
            if groesse, datum, vergeben[u.path] == nil || vergeben[u.path] == d.nr { return true }
            guard groesse || datum || d.bytes <= 0 else { return false }
            return fm.contentsEqual(atPath: try hole(d).path, andPath: u.path)
        }
        for n in 1...9999 {
            let plaetze = Self.namen(m, n).map { ziel.appendingPathComponent($0) }
            var fehlend: [(KameraDatei, URL)] = [], passt = true
            for (d, u) in zip(m.dateien, plaetze) {
                if (try? fm.attributesOfItem(atPath: u.path)) == nil { fehlend.append((d, u)) } else if try !gleich(u, d) { passt = false; break }
            }
            if !passt { continue }
            var offen: [String] = []
            for (d, u) in fehlend {
                do { try fm.moveItem(at: try hole(d), to: u); geladen[d.nr] = nil; vergeben[u.path] = d.nr }       // schlägt fehl, statt zu überschreiben
                catch {
                    // Ohne eine Begleitdatei ist das Foto selbst trotzdem da
                    if d.nr == m.haupt.nr || Self.endgueltig(error) || !fm.fileExists(atPath: lager.path) { throw error }
                    try weiter(); offen.append(d.name)
                }
            }
            if !offen.isEmpty { throw Fehler("ist da, aber \(offen.map { "„\($0)“" }.joined(separator: L(" und "))) dazu kam nicht an") }
            return plaetze[0].lastPathComponent
        }
        throw Fehler("fand keinen freien Namen im Ordner")
    }
}

// MARK: - Was ein Gerät können muss

struct KameraGeraet: Equatable, Sendable { var id: String; var name: String }

/// Eine Datei auf dem Gerät. `nr` gilt nur, solange das Gerät angeschlossen bleibt.
struct KameraDatei: Equatable, Sendable {
    var nr: Int, name: String, ordner: String, bytes: Int, zeit: Date?, breite: Int, hoehe: Int, dauer: Double
    var beiwagen: [Int]                  // vom Gerät selbst genannte zugehörige Dateien
    let istBild: Bool, istRaw: Bool, istVideo: Bool
    /// IMG_E1234 ist auf iPhone und iPad die bearbeitete Fassung von IMG_1234, IMG_O1234.AAE gehört ebenfalls dazu
    let bearbeitet: Bool, stamm: String

    init(nr: Int, name: String, ordner: String, bytes: Int, zeit: Date?, breite: Int = 0, hoehe: Int = 0, dauer: Double = 0, typ: String? = nil, beiwagen: [Int] = []) {
        (self.nr, self.name, self.ordner, self.bytes, self.zeit, self.breite, self.hoehe, self.dauer, self.beiwagen) = (nr, name, ordner, bytes, zeit, breite, hoehe, dauer, beiwagen)
        let art = Self.art((name as NSString).pathExtension.lowercased(), typ)
        istBild = art.bild; istRaw = art.raw; istVideo = art.video
        let gross = (name as NSString).deletingPathExtension.uppercased(), z = Array(gross.utf8)
        let zusatz = z.count >= 9 && gross.hasPrefix("IMG_") && z[5...].allSatisfy { $0 >= 48 && $0 <= 57 }
        bearbeitet = zusatz && z[4] == UInt8(ascii: "E")
        stamm = bearbeitet || zusatz && z[4] == UInt8(ascii: "O") ? "IMG_" + gross.dropFirst(5) : gross
    }
    private typealias Art = (bild: Bool, raw: Bool, video: Bool)
    private static let arten = Kasten<[String: Art]>([:])        // je Endung nur einmal nachschlagen
    private static func art(_ endung: String, _ typ: String?) -> Art {
        let k = "\(endung)|\(typ ?? "")"
        if let a = arten.wert[k] { return a }
        let t = UTType(filenameExtension: endung).flatMap { $0.isDynamic ? nil : $0 } ?? typ.flatMap { UTType($0) }
        let a = (t?.conforms(to: .image) == true, t?.conforms(to: .rawImage) == true, t?.conforms(to: .movie) == true)
        arten.aendere { $0[k] = a }
        return a
    }
}

struct KameraAngaben: Equatable, Sendable {
    var lage: Int?, breite: Int?, hoehe: Int?, zeit: String?      // Breite und Höhe wie gespeichert, also vor der Drehung
    init(lage: Int? = nil, breite: Int? = nil, hoehe: Int? = nil, zeit: String? = nil) { (self.lage, self.breite, self.hoehe, self.zeit) = (lage, breite, hoehe, zeit) }
    /// Aus dem Verzeichnis, wie es auch ImageIO liefert
    init(_ d: [AnyHashable: Any]) {
        func zahl(_ x: Any?) -> Int? { (x as? NSNumber)?.intValue }
        breite = zahl(d["PixelWidth"]); hoehe = zahl(d["PixelHeight"])
        lage = (zahl(d["Orientation"]) ?? zahl((d["{TIFF}"] as? [AnyHashable: Any])?["Orientation"])).flatMap { (1...8).contains($0) ? $0 : nil }
        let x = d["{Exif}"] as? [AnyHashable: Any]
        if let s = (x?["DateTimeOriginal"] ?? x?["DateTimeDigitized"]) as? String, s.count >= 19 {
            let z = Array(s)
            var iso = "\(String(z[0..<4]))-\(String(z[5..<7]))-\(String(z[8..<10]))T\(String(z[11..<19]))"
            if let o = x?["OffsetTimeOriginal"] as? String, o.wholeMatch(of: #/[+-]\d\d:\d\d/#) != nil { iso += o }
            if Zeit.lies(iso) != nil { zeit = iso }
        }
    }
}

enum KameraFehler: LocalizedError {
    case abgezogen(String), gesperrt(String), stumm(String), haengt(String), belegt(String), verboten(String)
    case fehlt
    /// Betrifft das Gerät und nicht nur eine Datei
    /// (`stumm`: eine Antwort blieb aus, `haengt`: mehrere hintereinander)
    var endgueltig: Bool { switch self { case .fehlt, .stumm: false; default: true } }
    var errorDescription: String? {
        switch self {
        case .abgezogen(let n): L("„\(n)“ ist nicht mehr angeschlossen. Stecke das Kabel wieder ein, entsperre das Gerät und versuche es noch einmal.")
        case .gesperrt(let n): L("Entsperre „\(n)“ und tippe auf „Vertrauen“, wenn das Gerät danach fragt. Versuche es dann noch einmal.")
        case .stumm(let n), .haengt(let n): L("„\(n)“ antwortet nicht. Entsperre das Gerät, schließe andere Programme wie „Fotos“ und „Digitale Bilder“ und stecke das Kabel neu ein.")
        case .belegt(let n): L("„\(n)“ lässt sich nicht öffnen. Vielleicht benutzt es gerade ein anderes Programm. Schließe „Fotos“ und „Digitale Bilder“ und stecke das Kabel neu ein.")
        case .verboten(let n): L("macOS erlaubt PhotoSort den Zugriff auf „\(n)“ nicht. Prüfe in den Systemeinstellungen den Bereich „Datenschutz & Sicherheit“.")
        case .fehlt: L("Die Datei ist nicht mehr auf dem Gerät.")
        }
    }
}

/// Alles, was die Quelle von angeschlossenen Geräten braucht: nur lesen. Die Aufrufe warten und kommen nie aus dem Hauptthread.
protocol Geraete: AnyObject, Sendable {
    func suche() throws -> [KameraGeraet]
    /// `eilig`: nach kurzer Zeit auch eine unvollständige Liste liefern, statt lange zu warten
    func dateien(_ geraet: String, eilig: Bool, melde: Melde) throws -> (dateien: [KameraDatei], vollstaendig: Bool)
    func angaben(_ geraet: String, _ nr: Int) throws -> KameraAngaben?
    func vorschaubild(_ geraet: String, _ nr: Int, seite: Int) throws -> Data?
    /// Legt eine Kopie an. `weiter` wird immer wieder aufgerufen und wirft beim Abbrechen.
    func lade(_ geraet: String, _ nr: Int, nach ziel: URL, weiter: () throws -> Void) throws
}

// MARK: - Echte Geräte über ImageCaptureCore

/// ImageCaptureCore arbeitet im Hauptthread und meldet sich über Delegates. Alles, was hier Zustand hat, wird nur dort angefasst.
/// Die wartenden Aufrufe fragen in kurzen Abständen nach, so kann nichts dauerhaft hängen bleiben.
/// Das Objekt lebt, solange die App läuft: Die Delegates des Frameworks sind nicht abgesichert.
final class EchteGeraete: NSObject, Geraete, @unchecked Sendable {
    private final class Sitzung: @unchecked Sendable {
        let geraet: ICCameraDevice, id: String, name: String
        let weg = Kasten(false)
        var oeffnet = false, naechster = Date.distantPast, fehler: Error?
        var fertig = false, zuletzt = Date(), stand = 0, gezaehlt = 0, prozent = 0
        let stumm = Kasten(0)            // so viele Kopien blieben hintereinander stecken
        var nummern: [ObjectIdentifier: Int] = [:], dateien: [Int: ICCameraFile] = [:], offen: [Int] = []
        var liste: (stand: Int, dateien: [KameraDatei])?
        init(_ g: ICCameraDevice, _ id: String) { geraet = g; self.id = id; name = g.name ?? L("Gerät") }
        func geaendert() { stand += 1; zuletzt = Date() }
    }
    private var browser: ICDeviceBrowser?
    private var sitzungen: [String: Sitzung] = [:]
    private var durchgezaehlt = false, letzterZugang = Date(), zaehler = 0
    private let ampel = DispatchSemaphore(value: 3)          // sonst laufen bei vielen Anfragen die Fristen der wartenden ab
    private let listen = NSLock()

    /// Erledigt etwas im Hauptthread und wartet darauf, aber nicht ewig
    private func haupt<T>(_ f: @escaping () -> T) throws -> T {
        if Thread.isMainThread { return f() }
        let s = DispatchSemaphore(value: 0), k = Kasten<T?>(nil)
        DispatchQueue.main.async { let w = f(); k.aendere { $0 = w }; s.signal() }
        guard s.wait(timeout: .now() + 30) == .success, let w = k.wert else { throw Fehler("PhotoSort ist gerade beschäftigt. Versuche es noch einmal.") }
        return w
    }

    // MARK: Suchen

    func suche() throws -> [KameraGeraet] {
        let neu = try haupt { [self] in
            guard browser == nil else { return false }
            let b = ICDeviceBrowser(); browser = b
            b.delegate = self
            b.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) ?? .camera
            b.start()
            return true
        }
        let bis = Date(timeIntervalSinceNow: neu ? 4 : 1)
        while true {
            let (l, ruhig) = try haupt { [self] in (sitzungen.values.map { KameraGeraet(id: $0.id, name: $0.name) }, durchgezaehlt && Date().timeIntervalSince(letzterZugang) > 0.5) }
            if !l.isEmpty && ruhig || Date() > bis { return l.sorted { $0.name < $1.name } }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
    /// Seriennummer, bei Speicherkarten die Kennung der Karte, weil der Leser für alle Karten dieselbe hat
    private static func kennung(_ g: ICCameraDevice) -> String {
        if g.transportType == ICDeviceTransport.transportTypeMassStorage.rawValue, let p = g.mountPoint,
           let v = try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString { return "karte:\(v)" }
        return [g.serialNumberString, g.persistentIDString, g.uuidString, g.name].compactMap { $0 }.first { !$0.trimmingCharacters(in: CharacterSet(charactersIn: "0 ")).isEmpty } ?? L("Gerät")
    }
    private func sitzung(_ id: String) throws -> Sitzung {
        guard let s = try haupt({ [self] in sitzungen[id] }) else { throw KameraFehler.abgezogen(L("Das Gerät")) }
        return s
    }

    // MARK: Dateiliste

    private enum Lage { case oeffnet, gesperrt, fehler(Error), liest(Int, still: Double), fertig }

    /// Bringt die Verbindung einen Schritt voran. Nur im Hauptthread.
    private func schritt(_ s: Sitzung) -> Lage {
        let g = s.geraet, p = Int(g.contentCatalogPercentCompleted)
        if p != s.prozent { s.prozent = p; s.zuletzt = Date() }
        let still = Date().timeIntervalSince(s.zuletzt)
        func oeffne() {
            guard !g.hasOpenSession, Date() > s.naechster.addingTimeInterval(s.oeffnet ? 10 : 0) else { return }
            s.oeffnet = true; s.naechster = Date(timeIntervalSinceNow: 2)
            g.delegate = self; g.requestOpenSession()
        }
        // iPhones liefern auch nach der Fertigmeldung noch Dateien nach, deshalb kurz auf Ruhe warten
        if g.hasOpenSession, s.fertig, !s.dateien.isEmpty || !g.isAccessRestrictedAppleDevice { return still >= 2 ? .fertig : .liest(s.gezaehlt, still: 0) }
        if g.isAccessRestrictedAppleDevice { oeffne(); return .gesperrt }
        if let e = s.fehler {
            if case .gesperrt = Self.uebersetze(e, s.name) as? KameraFehler { oeffne(); return .gesperrt }
            s.fehler = nil; return .fehler(e)
        }
        if !g.hasOpenSession { oeffne(); return .oeffnet }
        if p >= 100, still >= 8 { return .fertig }       // falls die Fertigmeldung ausbleibt
        return .liest(s.gezaehlt, still: still)
    }

    func dateien(_ geraet: String, eilig: Bool, melde: Melde) throws -> (dateien: [KameraDatei], vollstaendig: Bool) {
        let s = try sitzung(geraet), beginn = Date()
        var zu: Date?, wartet: Date?
        s.stumm.aendere { $0 = 0 }
        while true {
            if s.weg.wert { throw KameraFehler.abgezogen(s.name) }
            switch try haupt({ [self] in schritt(s) }) {
            case .fertig: return (try liste(s, melde), true)
            case .fehler(let e): throw Self.uebersetze(e, s.name)
            case .gesperrt:
                zu = zu ?? Date(); wartet = nil
                try melde(L("Entsperre das Gerät und tippe auf „Vertrauen“"), 0, 0)
                if Date().timeIntervalSince(zu!) > (eilig ? 3 : 60) { throw KameraFehler.gesperrt(s.name) }
            case .oeffnet:
                wartet = wartet ?? Date()
                try melde(L("Das Gerät wird geöffnet"), 0, 0)
                if Date().timeIntervalSince(wartet!) > 30 { throw KameraFehler.stumm(s.name) }
            case .liest(let n, let still):
                try melde(L("Das Gerät wird gelesen, bisher \(anzahl(n, "Datei", "Dateien"))"), 0, 0)
                if eilig, n > 0, Date().timeIntervalSince(beginn) > 20 { return (try liste(s, melde), false) }
                if still > 45 { throw KameraFehler.stumm(s.name) }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    /// Liest die Eigenschaften in kleinen Portionen, damit die Oberfläche auch bei 50.000 Fotos flüssig bleibt
    private func liste(_ s: Sitzung, _ melde: Melde) throws -> [KameraDatei] {
        listen.lock(); defer { listen.unlock() }
        let (stand, da) = try haupt { [self] () -> (Int, [KameraDatei]?) in
            if let l = s.liste, l.stand == s.stand { return (s.stand, l.dateien) }
            var offen: [ICCameraItem] = (s.geraet.contents ?? []) + (s.geraet.mediaFiles ?? [])
            s.offen = []
            var gesehen = Set<Int>()
            while let i = offen.popLast() {
                if let o = i as? ICCameraFolder { offen += o.contents ?? [] }
                else if let d = i as? ICCameraFile { let n = nummer(s, d); if gesehen.insert(n).inserted { s.offen.append(n) } }
            }
            return (s.stand, nil)
        }
        if let da { return da }
        var r: [KameraDatei] = [], gesehen = Set<Int>()
        while true {
            let (teil, rest) = try haupt { [self] () -> ([KameraDatei], Int) in
                let jetzt = s.offen.suffix(250); s.offen.removeLast(jetzt.count)
                return (jetzt.compactMap { n in s.dateien[n].map { datei(s, n, $0) } }, s.offen.count)
            }
            if s.weg.wert { throw KameraFehler.abgezogen(s.name) }
            r += teil.filter { gesehen.insert($0.nr).inserted }
            if rest == 0 { break }
            try melde(L("Die Fotos auf dem Gerät werden aufgelistet"), r.count, r.count + rest)
        }
        let fertig = r
        try haupt { if s.stand == stand { s.liste = (stand, fertig) } }
        return r
    }
    private func nummer(_ s: Sitzung, _ d: ICCameraFile) -> Int {
        if let n = s.nummern[ObjectIdentifier(d)] { return n }
        zaehler += 1; s.nummern[ObjectIdentifier(d)] = zaehler; s.dateien[zaehler] = d
        return zaehler
    }
    private func datei(_ s: Sitzung, _ n: Int, _ d: ICCameraFile) -> KameraDatei {
        var ordner: [String] = [], o = d.parentFolder
        while let x = o { ordner.insert(x.name ?? "", at: 0); o = x.parentFolder }
        let bei = (d.sidecarFiles ?? []).compactMap { $0 as? ICCameraFile }.map { b in
            let neu = s.nummern[ObjectIdentifier(b)] == nil, k = nummer(s, b)
            if neu { s.offen.append(k) }
            return k
        }
        return KameraDatei(nr: n, name: d.name ?? "", ordner: ordner.joined(separator: "/"), bytes: Int(d.fileSize), zeit: d.creationDate ?? d.fileCreationDate ?? d.modificationDate,
                           breite: d.width, hoehe: d.height, dauer: d.duration, typ: d.uti, beiwagen: bei)
    }

    // MARK: Einzelne Dateien

    /// Startet eine Anfrage im Hauptthread und wartet, solange sich etwas bewegt
    private func anfrage<T>(_ geraet: String, _ nr: Int, stille: Double, weiter: () throws -> Void = {}, regung: (Progress?) -> Int64 = { $0?.completedUnitCount ?? 0 },
                            _ los: @escaping (ICCameraFile, @escaping (T?, Error?) -> Void) -> Progress?) throws -> T? {
        let s = try sitzung(geraet), beginn = Date()
        func pruefe() throws { if s.weg.wert { throw KameraFehler.abgezogen(s.name) }; try weiter() }
        while ampel.wait(timeout: .now() + 0.25) != .success { try pruefe(); if Date().timeIntervalSince(beginn) > 300 { throw KameraFehler.stumm(s.name) } }
        defer { ampel.signal() }
        try pruefe()
        let fertig = DispatchSemaphore(value: 0), antwort = Kasten<(T?, Error?)>((nil, nil))
        let (da, p) = try haupt { () -> (Bool, Progress?) in
            guard let d = s.dateien[nr] else { return (false, nil) }
            return (true, los(d) { w, e in antwort.aendere { $0 = (w, e) }; fertig.signal() })
        }
        guard da else { throw KameraFehler.fehlt }
        var bewegt = Date(), stand: Int64 = -1
        while fertig.wait(timeout: .now() + 0.25) != .success {
            do {
                try pruefe()
                let n = regung(p); if n != stand { stand = n; bewegt = Date() }
                if Date().timeIntervalSince(bewegt) > stille { throw KameraFehler.stumm(s.name) }
            } catch {
                DispatchQueue.main.async { p?.cancel() }
                _ = fertig.wait(timeout: .now() + 3)         // damit danach nichts mehr in den aufgeräumten Ordner geschrieben wird
                throw error
            }
        }
        if let e = antwort.wert.1 {
            Thread.sleep(forTimeInterval: 0.3)               // Der Fehler kommt oft kurz vor der Meldung, dass das Gerät weg ist
            if s.weg.wert { throw KameraFehler.abgezogen(s.name) }
            throw Self.uebersetze(e, s.name)
        }
        return antwort.wert.0
    }

    func angaben(_ geraet: String, _ nr: Int) throws -> KameraAngaben? {
        try anfrage(geraet, nr, stille: 15) { d, f in d.requestMetadataDictionary(options: nil) { w, e in f(w.map { KameraAngaben($0) }, e) }; return nil }
    }
    func vorschaubild(_ geraet: String, _ nr: Int, seite: Int) throws -> Data? {
        try anfrage(geraet, nr, stille: 30) { d, f in d.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: seite]) { w, e in f(w, e) }; return nil }
    }
    func lade(_ geraet: String, _ nr: Int, nach ziel: URL, weiter: () throws -> Void) throws {
        let ordner = ziel.deletingLastPathComponent(), s = try sitzung(geraet)
        if s.stumm.wert >= 3 { throw KameraFehler.haengt(s.name) }          // nicht bei jedem weiteren Foto wieder lange warten
        func groesse(_ p: Progress?) -> Int64 { (p?.completedUnitCount ?? 0) + (((try? FileManager.default.attributesOfItem(atPath: ziel.path)[.size]) as? NSNumber)?.int64Value ?? 0) }
        let name: String?
        do { name = try anfrage(geraet, nr, stille: 90, weiter: weiter, regung: groesse) { d, f in
            // Die Kopie auf dem Gerät bleibt: ausdrücklich nicht löschen und nichts überschreiben
            d.requestDownload(options: [.downloadsDirectoryURL: ordner, .saveAsFilename: ziel.lastPathComponent, .overwrite: false, .deleteAfterSuccessfulDownload: false, .sidecarFiles: false]) { w, e in f(w, e) }
        } } catch let e as KameraFehler { if case .stumm = e { s.stumm.aendere { $0 += 1 } }; throw e }
        s.stumm.aendere { $0 = 0 }
        if !FileManager.default.fileExists(atPath: ziel.path), let n = name.map({ ($0 as NSString).lastPathComponent }), !n.isEmpty {
            try FileManager.default.moveItem(at: ordner.appendingPathComponent(n), to: ziel)
        }
    }

    private static func uebersetze(_ e: Error, _ name: String) -> Error {
        let n = e as NSError
        if e is KameraFehler || e is Fehler { return e }
        if n.domain == NSCocoaErrorDomain, n.code == 4099 { return KameraFehler.belegt(name) }       // Verbindung zum Dienst abgerissen
        guard n.domain == ICErrorDomain else { return e }
        switch n.code {
        case -9943, -9951: return KameraFehler.gesperrt(name)                                       // Codesperre, Koppeln fehlgeschlagen
        case -21343: return KameraFehler.verboten(name)
        case -9927, -9914, -21344, -21345: return KameraFehler.belegt(name)
        case -21450: return KameraFehler.fehlt
        case -9901, -21348: return KameraFehler.abgezogen(name)
        default: return Fehler("Das Gerät meldet einen Fehler (\(n.code)). Entsperre es und versuche es noch einmal.")
        }
    }
}

// MARK: Rückmeldungen des Frameworks, alle im Hauptthread

extension EchteGeraete: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    private func zu(_ d: ICDevice) -> Sitzung? { sitzungen.values.first { $0.geraet === d } }
    private func entferne(_ d: ICDevice) {
        guard let s = zu(d) else { return }
        s.weg.aendere { $0 = true }; s.dateien = [:]; s.nummern = [:]; s.liste = nil
        s.geraet.delegate = nil; sitzungen[s.id] = nil
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let g = device as? ICCameraDevice else { return }
        let id = Self.kennung(g)
        if let alt = sitzungen[id] { if alt.geraet === g { return }; entferne(alt.geraet) }
        sitzungen[id] = Sitzung(g, id); letzterZugang = Date()
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) { entferne(device) }
    func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) { durchgezaehlt = true }
    func didRemove(_ device: ICDevice) { entferne(device) }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        guard let s = zu(device) else { return }
        s.oeffnet = false; s.zuletzt = Date()
        s.fehler = (error as NSError?)?.code == -21347 ? nil : error        // war schon offen
        if s.fehler == nil { originale(s) }
    }
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        guard let s = zu(device) else { return }
        s.fertig = false; s.oeffnet = false; s.dateien = [:]; s.nummern = [:]; s.liste = nil; s.gezaehlt = 0; s.geaendert()
    }
    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) { if let s = zu(device) { s.fertig = true; s.zuletzt = Date() } }
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) { if let s = zu(camera) { s.gezaehlt += items.count { $0 is ICCameraFile }; s.geaendert() } }
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        guard let s = zu(camera) else { return }
        for i in items { if let n = s.nummern.removeValue(forKey: ObjectIdentifier(i)) { s.dateien[n] = nil } }
        s.geaendert()
    }
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) { zu(camera)?.geaendert() }
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) { if let s = zu(camera) { originale(s) } }
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) { if let s = zu(device) { s.fehler = nil; s.naechster = .distantPast; s.zuletzt = Date() } }
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    /// Bittet um HEIC statt umgewandelter JPEGs. Das betrifft nur, was das Gerät dieser Verbindung zeigt.
    private func originale(_ s: Sitzung) {
        guard s.geraet.hasOpenSession, s.geraet.capabilities.contains(ICDeviceCapability.cameraDeviceSupportsHEIF.rawValue), s.geraet.mediaPresentation != .originalAssets else { return }
        s.geraet.mediaPresentation = .originalAssets; s.geaendert()
    }
}
