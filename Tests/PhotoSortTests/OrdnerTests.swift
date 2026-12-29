import CoreGraphics
import FileProvider
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotoSort

/// Ordner auf synchronisierten Clouds, Netzlaufwerken und NAS. Alles in einem temporären Ordner, nie an echten Cloud-Ordnern.
extension Alle { @Suite final class OrdnerTests {
    let ort: URL, w: URL, wolke = FalscheWolke()
    init() throws {
        let t = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-ordner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: t, withIntermediateDirectories: true)
        let p = realpath(t.path, nil)!; defer { free(p) }
        ort = URL(fileURLWithPath: String(cString: p)); w = ort.appendingPathComponent("Fotos")
        Ablage.wurzel = ort.appendingPathComponent("app")
        for d in [Ablage.wurzel, w] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        Cloud.hier = wolke.cloud
    }
    deinit { Cloud.hier = Cloud(); Ordner.frist = 8; try? FileManager.default.removeItem(at: ort) }

    private let still: Melde = { _, _, _ in }
    private func quelle(_ unterordner: Bool = false) -> (Ordner, AlbumInfo) {
        let id = Ordner.albumKennung(w.path)
        return (Ordner([id: .init(pfad: w.path, unterordner: unterordner)]), AlbumInfo(id: id, quelle: .ordner, name: "Fotos", anzahl: 0))
    }
    private func inhalt(_ u: URL) -> [String: Data] {
        var r: [String: Data] = [:]
        for case let n as String in FileManager.default.enumerator(atPath: u.path)! { if let d = try? Data(contentsOf: u.appendingPathComponent(n)) { r[n] = d } }
        return r
    }
    private func zeit(_ u: URL) -> Int { var s = stat(); lstat(u.path, &s); return s.st_mtimespec.tv_sec }
    private func setze(_ u: URL, _ z: Int) { utimes(u.path, [timeval(tv_sec: z, tv_usec: 0), timeval(tv_sec: z, tv_usec: 0)]) }

    // MARK: Cloud

    @Test func uebersichtLaedtNichts() throws {
        try Testbilder.ordner(w, serien: [3], einzelne: 1)
        let namen = inhalt(w).keys.sorted()
        for n in namen.dropFirst() { setze(w.appendingPathComponent(n), 1_800_000_000); try wolke.auslagern(w.appendingPathComponent(n)) }
        let (q, _) = quelle(), a = try q.alben()[0]
        #expect(a.anzahl == 4 && a.erreichbar && a.titelbild == w.appendingPathComponent(namen[0]).path)       // was da ist, dient als Titelbild
        _ = try q.titelbild(a)
        try wolke.auslagern(w.appendingPathComponent(namen[0]))
        let b = try q.alben()[0]; #expect(b.anzahl == 4 && b.titelbild != nil)
        #expect(throws: (any Error).self) { try q.titelbild(b) }
        #expect(wolke.geladen.wert.isEmpty)

        // Nach dem Öffnen kommt das Titelbild aus dem Vorschaubild
        _ = try Ablauf.abgleichen(q, b, still); #expect(wolke.geladen.wert.count == 4)
        for n in namen { try wolke.auslagern(w.appendingPathComponent(n)) }
        _ = try q.titelbild(q.alben()[0]); #expect(wolke.geladen.wert.count == 4)
        // Auch der Ordner selbst liegt nur online: bleibt offen für einen Klick, mit der gemerkten Zahl
        wolke.fort.aendere { $0[self.w.path] = Data() }
        let c = try q.alben()[0]; #expect(c.erreichbar && c.anzahl == 4)
    }

    @Test func oeffnenLaedtMitFortschritt() throws {
        try Testbilder.ordner(w, serien: [3, 2], einzelne: 1)
        let (q, a) = quelle(), vorher = try q.fotos(a, alt: [:], melde: still), original = inhalt(w)
        for n in original.keys { try wolke.auslagern(w.appendingPathComponent(n)) }
        let schritte = Kasten<[String: Int]>([:])
        let b = try Ablauf.abgleichen(q, a) { s, n, _ in schritte.aendere { $0[s] = max($0[s] ?? 0, n) } }
        #expect(try b.album()?.fotos == vorher)                     // gleiche Kennungen, Zeiten und Größen wie bei gewöhnlichen Dateien
        #expect(schritte.wert["Fotos werden aus der Cloud geladen"] == 6 && inhalt(w) == original)
        #expect(wolke.geladen.wert.count == 6)

        // Wieder freigegeben: Die Kennungen bleiben, und nichts wird noch einmal geladen
        for n in original.keys { try wolke.auslagern(w.appendingPathComponent(n)) }
        wolke.netz.aendere { $0 = false }
        #expect(try Ablauf.abgleichen(q, a, still).album()?.fotos == vorher)
        #expect(wolke.geladen.wert.count == 6)

        // Verschieben und zurück geht ohne Download und ohne Internet
        let s = Sicherung(album_id: a.id, album: "", entfernt: [vorher[0].id], pfade: [vorher[0].id: vorher[0].pfad!])
        #expect(try q.entfernen(a.id, [vorher[0]]).allSatisfy { $0.fehler == nil })
        #expect(FileManager.default.fileExists(atPath: w.appendingPathComponent("Aussortiert/\(vorher[0].name)").path))
        #expect(try q.zurueckholen(s) == 1 && wolke.geladen.wert.count == 6)
    }

    @Test func ohneInternet() throws {
        try Testbilder.ordner(w, serien: [3], einzelne: 0)
        for n in inhalt(w).keys { try wolke.auslagern(w.appendingPathComponent(n)) }
        let (q, a) = quelle()
        func text() -> String { do { _ = try Ablauf.abgleichen(q, a, still); return "" } catch { return meldung(error) } }
        wolke.netz.aendere { $0 = false }
        #expect(text().contains("Internetverbindung") && wolke.geladen.wert.isEmpty)
        // Das Netz fällt erst beim Laden aus
        wolke.netz.aendere { $0 = true }
        wolke.fehler.aendere { $0 = NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.serverUnreachable.rawValue) }
        #expect(text().contains("Internetverbindung"))
        wolke.fehler.aendere { $0 = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [NSUnderlyingErrorKey: Cloud.posix(ETIMEDOUT)]) }
        #expect(text().contains("Internetverbindung"))
        wolke.fehler.aendere { $0 = NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.notAuthenticated.rawValue) }
        #expect(text().contains("Cloud-Programm"))
        wolke.fehler.aendere { $0 = nil }
        Cloud.hier.platz = { _ in 10 }; #expect(text().contains("zu wenig Platz"))
        Cloud.hier.platz = { _ in nil }; #expect(text() == "")
    }

    @Test func einzelnesFotoFehlt() throws {
        try Testbilder.ordner(w, serien: [3], einzelne: 0)
        for n in inhalt(w).keys { try wolke.auslagern(w.appendingPathComponent(n)) }
        wolke.nurFuer.aendere { $0 = "IMG_0002.jpg" }; wolke.fehler.aendere { $0 = CocoaError(.fileReadUnknown) as NSError }
        let (q, a) = quelle(), b = try Ablauf.abgleichen(q, a, still)
        #expect(b.hinweis?.contains("IMG_0002.jpg") == true)
        wolke.fehler.aendere { $0 = nil }
        let c = try Ablauf.abgleichen(q, a, still)                  // beim nächsten Mal wird es nachgeholt
        #expect(try c.hinweis == nil && c.album()!.fotos.allSatisfy { $0.breite == 1350 && $0.zeit.hasPrefix("2025") })
    }

    @Test func abbrechenBeimLaden() throws {
        try Testbilder.ordner(w, serien: [4], einzelne: 0)
        for n in inhalt(w).keys { try wolke.auslagern(w.appendingPathComponent(n)) }
        let tor = DispatchSemaphore(value: 0); defer { for _ in 0..<8 { tor.signal() } }
        Cloud.hier.laden = { _ in tor.wait() }                      // hängt, wie bei einem toten Netz
        let (q, a) = quelle(), start = Date()
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { s, _, _ in if s.contains("Cloud"), Date().timeIntervalSince(start) > 0.3 { throw Abgebrochen() } } }
        Cloud.hier.geduld = 0.3
        #expect(throws: Cloud.Ladefehler.self) { try q.fotos(a, alt: [:], melde: still) }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func platzhalterAusFruehererZeit() throws {
        try Testbilder.ordner(w, serien: [2], einzelne: 0)
        let (q, a) = quelle(), vorher = try q.fotos(a, alt: [:], melde: still), u = w.appendingPathComponent(vorher[0].name)
        try wolke.ersetzen(u); #expect(try q.alben()[0].anzahl == 2 && wolke.geladen.wert.isEmpty)
        let alt = Dictionary(uniqueKeysWithValues: vorher.map { ($0.id, $0) })
        #expect(try Set(q.fotos(a, alt: alt, melde: still).map(\.id)) == Set(alt.keys) && wolke.geladen.wert.isEmpty)
        // Der belegte Name gilt auch für Platzhalter, und verschoben wird die echte Datei
        #expect(Ordner.freierName(u.path).hasSuffix(" (2).jpg"))
        let r = try q.entfernen(a.id, [vorher[0]]); #expect(r[0].fehler == nil && wolke.geladen.wert.count == 1)
        #expect(inhalt(w).keys.sorted() == ["Aussortiert/\(vorher[0].name)", vorher[1].name])
        try wolke.ersetzen(w.appendingPathComponent("Aussortiert/\(vorher[0].name)"))
        let s = Sicherung(album_id: a.id, album: "", entfernt: [vorher[0].id], pfade: [vorher[0].id: vorher[0].pfad!], verschoben: [vorher[0].id: r[0].nach!])
        #expect(try q.zurueckholen(s) == 1 && q.fotos(a, alt: [:], melde: still) == vorher)
    }

    @Test func schalterGiltNurImFaden() {
        func stand() -> Int32 { getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) }
        let vorher = stand()
        Cloud.mitLaden(false) { #expect(stand() == IOPOL_MATERIALIZE_DATALESS_FILES_OFF); Cloud.mitLaden(true) { #expect(stand() == IOPOL_MATERIALIZE_DATALESS_FILES_ON) }; #expect(stand() == IOPOL_MATERIALIZE_DATALESS_FILES_OFF) }
        #expect(stand() == vorher)
    }
    /// Der echte Weg an einer gewöhnlichen Datei
    @Test func echterZugriff() throws {
        try Testbilder.ordner(w, serien: [1], einzelne: 0)
        let c = Cloud(), p = w.appendingPathComponent("IMG_0001.jpg").path; var s = stat(); lstat(p, &s)
        #expect(!c.nurOnline(p, s)); s.st_flags |= UInt32(SF_DATALESS); #expect(c.nurOnline(p, s))
        try c.laden(p); #expect(throws: (any Error).self) { try c.laden(p + "x") }
        #expect((c.platz(p) ?? 0) > 0)
    }

    // MARK: Netzlaufwerke und NAS

    @Test func haengendesLaufwerk() throws {
        try Testbilder.ordner(w, serien: [3], einzelne: 0)
        let heil = ort.appendingPathComponent("Heil"); try Testbilder.ordner(heil, serien: [2], einzelne: 0)
        let tor = DispatchSemaphore(value: 0), hier = w.path
        Cloud.hier.nurOnline = { p, _ in if p == hier { tor.wait(); tor.signal() }; return false }
        Ordner.frist = 0.4
        let q = Ordner(["a": .init(pfad: w.path, unterordner: false), "b": .init(pfad: heil.path, unterordner: false)]), start = Date()
        for _ in 0..<2 {
            let l = try q.alben(); #expect(l.first { $0.id == "a" }?.erreichbar == false && l.first { $0.id == "b" }?.anzahl == 2)
        }
        #expect(Date().timeIntervalSince(start) < 1.5)
        tor.signal(); Thread.sleep(forTimeInterval: 0.3)
        #expect(try q.alben().first { $0.id == "a" }?.anzahl == 3)   // wieder da, sobald es antwortet
    }

    @Test func systemordnerBleibenWeg() throws {
        try Testbilder.ordner(w, serien: [2], einzelne: 0)
        for o in ["@eaDir/IMG_0001.jpg", "#recycle", "#snapshot/GMT-1", "@Recycle", "@Recently-Snapshot/x", ".@__thumb", "Reise/@eaDir/a.jpg", "Reise/.@__thumb", "Alt.photoslibrary/originals", "Aussortiert", "$RECYCLE.BIN"] {
            try Testbilder.ordner(w.appendingPathComponent(o), serien: [1], einzelne: 0)
        }
        try Testbilder.ordner(w.appendingPathComponent("Reise/@home"), serien: [1], einzelne: 0)          // eigene Ordner dürfen so heißen
        let (q, a) = quelle(true)
        #expect(try q.alben()[0].anzahl == 3)
        #expect(try Set(q.fotos(a, alt: [:], melde: still).map { $0.pfad! }) == ["IMG_0001.jpg", "IMG_0002.jpg", "Reise/@home/IMG_0001.jpg"])
    }

    @Test func kennungenBleibenWieBisher() throws {
        try Testbilder.ordner(w, serien: [1], einzelne: 0); setze(w.appendingPathComponent("IMG_0001.jpg"), 1_700_000_001)
        let (q, a) = quelle(), f = try q.fotos(a, alt: [:], melde: still)[0]
        #expect(f.id == Kennung.kurz("IMG_0001.jpg|\(f.bytes!)|1700000001", 24))
        // Auf dem Mac selbst zählt jede Sekunde
        setze(w.appendingPathComponent("IMG_0001.jpg"), 1_700_000_002)
        #expect(try q.entfernen(a.id, [f])[0].fehler == "wurde inzwischen geändert")
    }
    /// In Cloud-Ordnern und auf Netzlaufwerken darf die Zeit um zwei Sekunden abweichen
    @Test func gerundeteZeiten() throws {
        let c = ort.appendingPathComponent("Library/CloudStorage/Test"); try Testbilder.ordner(c, serien: [1], einzelne: 0)
        let u = c.appendingPathComponent("IMG_0001.jpg"), q = Ordner(["a": .init(pfad: c.path, unterordner: false)]), a = AlbumInfo(id: "a", quelle: .ordner, name: "", anzahl: 0)
        setze(u, 1_700_000_001); let f = try q.fotos(a, alt: [:], melde: still)[0]
        setze(u, 1_700_000_000); #expect(try q.fotos(a, alt: [f.id: f], melde: still) == [f])
        setze(u, 1_700_000_010); #expect(try q.fotos(a, alt: [f.id: f], melde: still)[0].id != f.id && q.entfernen("a", [f])[0].fehler != nil)
        setze(u, 1_700_000_003); #expect(try q.entfernen("a", [f])[0].fehler == nil)
    }

    @Test func nieUeberschreiben() throws {
        try Testbilder.ordner(w, serien: [2], einzelne: 0)
        let raus = w.appendingPathComponent("Aussortiert"); try FileManager.default.createDirectory(at: raus, withIntermediateDirectories: true)
        try Data("alt".utf8).write(to: raus.appendingPathComponent("IMG_0001.jpg"))
        let (q, a) = quelle(), f = try q.fotos(a, alt: [:], melde: still), original = inhalt(w)["IMG_0001.jpg"]
        try FileManager.default.removeItem(at: w.appendingPathComponent("IMG_0002.jpg"))
        let r = try q.entfernen(a.id, f); #expect(r[0].nach == "Aussortiert/IMG_0001 (2).jpg" && r[1].fehler == "gibt es nicht mehr")
        #expect(inhalt(w) == ["Aussortiert/IMG_0001.jpg": Data("alt".utf8), "Aussortiert/IMG_0001 (2).jpg": original!])
        try Data("neu".utf8).write(to: w.appendingPathComponent("IMG_0001.jpg"))      // der alte Platz ist inzwischen belegt
        #expect(try q.zurueckholen(Sicherung(album_id: a.id, album: "", entfernt: [f[0].id], pfade: [f[0].id: "IMG_0001.jpg"], verschoben: [f[0].id: r[0].nach!])) == 1)
        #expect(inhalt(w)["IMG_0001.jpg"] == Data("neu".utf8) && inhalt(w)["IMG_0001 (2).jpg"] == original)
    }

    // MARK: Begleitdateien

    private func bild(_ n: String, _ zeit: String = "2025:07:10 09:12:00", typ: UTType = .jpeg, live: String? = nil) throws {
        let z = CGImageDestinationCreateWithURL(w.appendingPathComponent(n) as CFURL, typ.identifier as CFString, 1, nil)!
        var e: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: zeit]]
        if let live { e[kCGImagePropertyMakerAppleDictionary] = ["17": live] }
        CGImageDestinationAddImage(z, Testbilder.bild(szene: 1, variante: 0, breite: 300, hoehe: 200).0, e as CFDictionary); #expect(CGImageDestinationFinalize(z))
    }
    private func text(_ n: String, _ s: String = "x") throws { try Data(s.utf8).write(to: w.appendingPathComponent(n)) }
    private func alle() -> Set<String> { Set(inhalt(w).keys) }
    private func raus(_ q: Ordner, _ a: AlbumInfo, _ namen: [String], _ art: Aktion = .ordner) throws -> [Ergebnis] {
        let f = try q.fotos(a, alt: [:], melde: still); return try q.aussortieren(a.id, namen.map { n in f.first { $0.name == n }! }, art)
    }
    private let kennung = "0A1B2C3D-1111-2222-3333-444455556666"

    @Test func begleiterZiehenMitUndZurueck() throws {
        try bild("a.jpg"); try bild("a.DNG", "2025:07:10 09:12:02", typ: .tiff); try text("a.xmp"); try text("a.jpg.xmp"); try text("a.DNG.xmp"); try text("ab.xmp"); try text("a.txt")
        try bild("b.jpg", live: kennung); try text("b.MOV", "moov\(kennung)ende"); try text("b.AAE")
        try FileManager.default.createDirectory(at: w.appendingPathComponent("Aussortiert"), withIntermediateDirectories: true); try text("Aussortiert/b.jpg", "alt")
        let vorher = inhalt(w), (q, a) = quelle(), b = try Ablauf.abgleichen(q, a, still), f = try b.album()!.fotos
        #expect(f.map(\.name) == ["a.jpg", "b.jpg"])
        let r = try Ablauf.anwenden(q, b, Set(f.map(\.id)), schutz: []); #expect(r.entfernt == 2 && r.fehler.isEmpty && r.rest.isEmpty)
        // Alles neben dem Foto, auch unter dessen neuem Namen
        #expect(alle() == Set(["ab.xmp", "a.txt"]).union(["a.jpg", "a.DNG", "a.xmp", "a.jpg.xmp", "a.DNG.xmp", "b.jpg", "b (2).jpg", "b (2).MOV", "b (2).AAE"].map { "Aussortiert/" + $0 }))
        // Einzeln zurück, dann der Rest auf einmal
        let e = try Ablauf.zurueckholen(q, b, nur: [f[1].id]); #expect(e.da == [f[1].id] && e.fehler == nil && alle().isSuperset(of: ["b.jpg", "b.MOV", "b.AAE", "Aussortiert/a.DNG"]))
        #expect(try Ablauf.zurueckholen(q, b, b.offeneSicherungen()[0]) == 1 && inhalt(w) == vorher)
    }
    /// Ein gleicher Name allein genügt nicht
    @Test(arguments: [Aktion.ordner, .loeschen]) func fremdesBleibtLiegen(art: Aktion) throws {
        try bild("a.jpg"); try bild("a.dng", "2025:07:10 09:13:00", typ: .tiff); try text("a.xmp")              // andere Aufnahme, vielleicht deren Bearbeitung
        try bild("b.jpg", live: kennung); try text("b.mov", "anderes Video")
        try bild("c.jpg"); try text("c.mov", kennung)                                                           // Foto ohne Kennung
        try bild("d.jpg"); try text("d.dng", "kaputt")
        try bild("e.jpg"); try FileManager.default.createDirectory(at: w.appendingPathComponent("e.xmp"), withIntermediateDirectories: true); try text("e.xmp/drin")
        let (q, a) = quelle(), r = try raus(q, a, ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"], art)
        #expect(r.allSatisfy { $0.fehler == nil && $0.rest == nil && $0.begleiter == nil })
        #expect(Set(alle().filter { !$0.hasPrefix("Aussortiert") }) == ["a.dng", "a.xmp", "b.mov", "c.mov", "d.dng", "e.xmp/drin"])
    }
    /// Teilen sich zwei Fotos den Namen, gehen die Begleiter erst mit dem letzten
    @Test func zweiFotosEinName() throws {
        try bild("a.jpg"); try bild("a.png", typ: .png); try bild("a.dng", typ: .tiff); try text("a.xmp"); try text("a.jpg.xmp")
        let (q, a) = quelle()
        _ = try raus(q, a, ["a.jpg"], .loeschen); #expect(alle() == ["a.png", "a.dng", "a.xmp"])
        try bild("a.jpg"); _ = try raus(q, a, ["a.jpg", "a.png"], .loeschen); #expect(alle().filter { !$0.hasSuffix(".dng") }.isEmpty)
    }
    @Test func begleiterMitFehlerUndAusDerCloud() throws {
        let echt = Ordner.inPapierkorb; defer { Ordner.inPapierkorb = echt }
        Ordner.inPapierkorb = { if $0.pathExtension == "xmp" { throw Cloud.posix(EACCES) }; try FileManager.default.removeItem(at: $0) }
        try bild("a.jpg"); try bild("a.dng", typ: .tiff); try text("a.xmp"); let (q, a) = quelle()
        let r = try raus(q, a, ["a.jpg"], .papierkorb); #expect(r[0].fehler == nil && r[0].rest == ["a.xmp ist schreibgeschützt"] && alle() == ["a.xmp"])
        // Verschieben lädt nichts, vor dem Löschen wird geprüft, und ohne Internet bleibt die Datei
        try bild("b.jpg"); try bild("b.dng", typ: .tiff); try wolke.auslagern(w.appendingPathComponent("b.dng"))
        _ = try raus(q, a, ["b.jpg"]); #expect(alle().isSuperset(of: ["Aussortiert/b.jpg", "Aussortiert/b.dng"]) && wolke.geladen.wert.isEmpty)
        try bild("c.jpg"); try bild("c.dng", typ: .tiff); try wolke.auslagern(w.appendingPathComponent("c.dng"))
        try bild("d.jpg"); try bild("d.dng", typ: .tiff); try wolke.auslagern(w.appendingPathComponent("d.dng"))
        wolke.nurFuer.aendere { $0 = "d.dng" }; wolke.fehler.aendere { $0 = CocoaError(.fileReadUnknown) as NSError }
        _ = try raus(q, a, ["c.jpg", "d.jpg"], .loeschen); #expect(Set(alle().filter { !$0.hasPrefix("Aussortiert") }) == ["a.xmp", "d.dng"])
    }

    @Test func getrenntesLaufwerk() throws {
        try Testbilder.ordner(w, serien: [2], einzelne: 0)
        let (q, a) = quelle(), f = try q.fotos(a, alt: [:], melde: still); try FileManager.default.moveItem(at: w, to: ort.appendingPathComponent("weg"))
        #expect(try q.alben()[0].erreichbar == false)
        #expect(throws: Fehler.self) { try q.fotos(a, alt: [:], melde: still) }
        #expect(throws: Fehler.self) { try q.entfernen(a.id, f) }
        #expect(throws: Fehler.self) { try q.zurueckholen(Sicherung(album_id: a.id, album: "", entfernt: [f[0].id], pfade: [f[0].id: "x.jpg"])) }
    }

    // MARK: Drehen

    @Test func drehenErhaeltAlles() throws {
        let (b, _) = Testbilder.bild(szene: 1, variante: 0), mit = w.appendingPathComponent("mit.jpg"), ohne = w.appendingPathComponent("ohne.jpg")
        try Testbilder.schreibe(b, mit, zeit: "2025:07:10 09:12:00", richtung: 6)
        try (Bilddatei.jpeg(b)).write(to: ohne)                     // ganz ohne Angabe: Die Datei wird dabei länger
        let hart = w.appendingPathComponent("hart.jpg"); try FileManager.default.copyItem(at: mit, to: hart); link(hart.path, ort.appendingPathComponent("zweiter.jpg").path)
        let zweiter = try Data(contentsOf: ort.appendingPathComponent("zweiter.jpg"))
        for u in [mit, ohne, hart] {
            setxattr(u.path, "org.example.test", "ja", 2, 0, 0); chmod(u.path, 0o640)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: u.path)
            let v = Bilddatei.lies(u), z = zeit(u); var vor = stat(); lstat(u.path, &vor)
            try Bilddatei.dreheJPEG(u, grad: 90)
            let n = Bilddatei.lies(u); var s = stat(); lstat(u.path, &s)
            #expect(n.breite == v.hoehe && n.hoehe == v.breite && n.zeit == v.zeit && zeit(u) > z && zeit(u) % 2 == 0)
            #expect(getxattr(u.path, "org.example.test", nil, 0, 0, 0) == 2 && s.st_mode & 0o777 == 0o640 && s.st_birthtimespec.tv_sec == 1_500_000_000)
            #expect((s.st_ino == vor.st_ino) == (u == mit))         // meist ändert sich nur ein Byte in derselben Datei
        }
        #expect(try Data(contentsOf: ort.appendingPathComponent("zweiter.jpg")) == zweiter)
        // Kein Schreibrecht im Ordner: Die Datei bleibt ganz, und nichts bleibt liegen
        let o2 = w.appendingPathComponent("fest.jpg"); try (Bilddatei.jpeg(b)).write(to: o2); let vorher = inhalt(w)
        chmod(w.path, 0o555); defer { chmod(w.path, 0o755) }
        #expect(throws: Fehler.self) { try Bilddatei.dreheJPEG(o2, grad: 90) }
        #expect(inhalt(w) == vorher)
    }

    @Test func drehenAusDerCloud() throws {
        try Testbilder.ordner(w, serien: [3], einzelne: 0)
        let (q, a) = quelle(), f = try q.fotos(a, alt: [:], melde: still)
        for x in f { try wolke.auslagern(w.appendingPathComponent(x.name)) }
        let r = try q.drehen(a.id, f.map { ($0, grad: 90) }) { _, n, _ in if n == 2 { throw Abgebrochen() } }
        #expect(r.map { $0.fehler == nil } == [true, true, false] && wolke.geladen.wert.count == 2)
        let neu = try q.fotos(a, alt: [:], melde: still); #expect(neu[0].id == r[0].neu && neu[0].breite == 900 && neu[2] == f[2])
        // Ohne Netz bleibt alles, wie es ist, und es wird nur einmal gewartet
        for x in f { try wolke.auslagern(w.appendingPathComponent(x.name)) }
        let vorher = wolke.geladen.wert.count; wolke.fehler.aendere { $0 = Cloud.posix(ETIMEDOUT) }
        #expect(try q.drehen(a.id, neu.map { ($0, grad: 90) }, melde: still).allSatisfy { $0.fehler == "ließ sich nicht aus der Cloud laden" })
        #expect(wolke.geladen.wert.count == vorher + 1)
    }

    /// Der Anfang der Datei muss dieselben Angaben liefern wie die ganze
    @Test func angabenAusDemDateianfang() throws {
        var px = [UInt8](repeating: 0, count: 1600 * 1200 * 4); for i in px.indices { px[i] = .random(in: 0...255) }
        let c = CGContext(data: &px, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 6400, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, b = c.makeImage()!
        for (typ, end) in [(UTType.jpeg, "jpg"), (.heic, "heic"), (.tiff, "tif"), (.png, "png")] {
            for mitZeit in [true, false] {
                let u = w.appendingPathComponent("gross-\(mitZeit).\(end)"), z = CGImageDestinationCreateWithURL(u as CFURL, typ.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(z, b, [kCGImageDestinationLossyCompressionQuality: 0.95, kCGImagePropertyOrientation: 6, kCGImagePropertyExifDictionary: mitZeit ? [kCGImagePropertyExifDateTimeOriginal: "2025:07:10 09:12:00"] : [:]] as CFDictionary)
                #expect(CGImageDestinationFinalize(z)); #expect(try Data(contentsOf: u).count > 600_000)
                let a = Bilddatei.lies(u); #expect(a.breite == 1200 && a.hoehe == 1600 && a.zeit == (mitZeit ? "2025-07-10T09:12:00" : nil), "\(end)")
            }
        }
    }

    /// Mit LAUFWERKE=1: Verschieben und Drehen auf echten FAT- und ExFAT-Laufwerken aus Image-Dateien. Dort fehlt das sichere Umbenennen des Systems.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAUFWERKE"] != nil), arguments: ["MS-DOS FAT32", "ExFAT"]) func fremdesLaufwerk(_ art: String) throws {
        func hdiutil(_ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; try p.run(); p.waitUntilExit(); #expect(p.terminationStatus == 0) }
        let bild = ort.appendingPathComponent("l.dmg").path
        try hdiutil(["create", "-size", "40m", "-fs", art, "-volname", "TEST", bild]); try hdiutil(["attach", bild, "-nobrowse", "-mountpoint", w.path]); defer { try? hdiutil(["detach", w.path, "-force"]) }
        try Testbilder.ordner(w, serien: [3], einzelne: 0)
        try Bilddatei.jpeg(Testbilder.bild(szene: 5, variante: 0).0).write(to: w.appendingPathComponent("ohne.jpg"))
        let (q, a) = quelle(), vorher = inhalt(w).filter { !$0.key.contains("._") && !$0.key.hasPrefix(".") }, f = try q.fotos(a, alt: [:], melde: still); #expect(f.count == 4)
        let r = try q.entfernen(a.id, f); #expect(r.allSatisfy { $0.fehler == nil } && Set(r.map { $0.nach! }) == Set(f.map { "Aussortiert/\($0.name)" }))
        #expect(try q.fotos(a, alt: [:], melde: still).isEmpty)
        let ids = Dictionary(uniqueKeysWithValues: f.map { ($0.id, $0.pfad!) })
        #expect(try q.zurueckholen(Sicherung(album_id: a.id, album: "", entfernt: f.map(\.id), pfade: ids)) == 4)
        #expect(try q.fotos(a, alt: [:], melde: still) == f)
        for (n, d) in vorher { #expect(inhalt(w)[n] == d) }
        let g = try q.drehen(a.id, f.map { ($0, grad: 90) }, melde: still); #expect(g.allSatisfy { $0.fehler == nil })
        #expect(try Set(q.fotos(a, alt: [:], melde: still).map(\.id)) == Set(g.map { $0.neu! }))
    }
} }

/// Spielt eine Cloud nach: Ausgelagerte Dateien behalten Name, Größe und Zeit, ihr Inhalt besteht aus Nullen, bis sie geladen werden.
final class FalscheWolke: @unchecked Sendable {
    let fort = Kasten<[String: Data]>([:]), geladen = Kasten<[String]>([]), netz = Kasten(true), fehler = Kasten<NSError?>(nil), nurFuer = Kasten("")
    var cloud: Cloud {
        var c = Cloud()
        c.nurOnline = { p, _ in self.fort.wert[p] != nil }
        c.internet = { self.netz.wert }
        c.platz = { _ in nil }
        c.laden = { p in
            self.geladen.aendere { $0.append(p) }
            if let e = self.fehler.wert, p.hasSuffix(self.nurFuer.wert) { throw e }
            let n = p as NSString, q = n.deletingLastPathComponent + "/." + n.lastPathComponent + ".icloud"
            guard let d = self.fort.wert[p] ?? self.fort.wert[q] else { return }
            var s = stat(); let platzhalter = lstat(p, &s) != 0; if platzhalter { lstat(q, &s); unlink(q) }
            try d.write(to: URL(fileURLWithPath: p)); self.stempel(p, s)
            self.fort.aendere { $0[p] = nil; $0[q] = nil }
        }
        return c
    }
    private func stempel(_ p: String, _ s: stat) { utimes(p, [timeval(tv_sec: s.st_mtimespec.tv_sec, tv_usec: 0), timeval(tv_sec: s.st_mtimespec.tv_sec, tv_usec: 0)]) }
    func auslagern(_ u: URL) throws {
        if fort.wert[u.path] != nil { return }
        var s = stat(); lstat(u.path, &s)
        let d = try Data(contentsOf: u); try Data(count: d.count).write(to: u); stempel(u.path, s)
        fort.aendere { $0[u.path] = d }
    }
    /// Alter Platzhalter von iCloud Drive: ".Name.jpg.icloud" statt der Datei
    func ersetzen(_ u: URL) throws {
        var s = stat(); lstat(u.path, &s)
        let d = try Data(contentsOf: u), q = u.deletingLastPathComponent().appendingPathComponent(".\(u.lastPathComponent).icloud")
        try PropertyListSerialization.data(fromPropertyList: ["NSURLNameKey": u.lastPathComponent, "NSURLFileSizeKey": d.count], format: .binary, options: 0).write(to: q)
        stempel(q.path, s); try FileManager.default.removeItem(at: u)
        fort.aendere { $0[q.path] = d }
    }
}
