import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PhotoSort

/// Alles mit einem nachgespielten Gerät. Nie wird nach echten Geräten gesucht: `EchteGeraete` kommt hier nicht vor.
extension Alle { @Suite final class KameraTests {
    let ort: URL, geraete = FalscheGeraete(), ziel: URL
    var quelle: Kamera
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-kamera-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app"); ziel = ort.appendingPathComponent("Ziel")
        for u in [Ablage.wurzel, ziel] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        quelle = Kamera(geraete)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    private let still: Melde = { _, _, _ in }
    private func jpeg(_ szene: Int, _ v: Int = 0, zeit: String, richtung: Int = 1, breite: Int = 1800, hoehe: Int = 1200) throws -> Data {
        let u = ort.appendingPathComponent("\(UUID().uuidString).jpg"); defer { try? FileManager.default.removeItem(at: u) }
        try Testbilder.schreibe(Testbilder.bild(szene: szene, variante: v, breite: breite, hoehe: hoehe).0, u, zeit: zeit, richtung: richtung)
        return try Data(contentsOf: u)
    }
    private func exif(_ iso: String) -> String { iso.replacingOccurrences(of: "-", with: ":").replacingOccurrences(of: "T", with: " ") }
    private func dazu(_ name: String, _ iso: String, _ daten: Data? = nil, ordner: String = "DCIM/100APPLE", geraet: String = "SN1", dauer: Double = 0) throws {
        geraete.dazu(geraet, name, ordner, try daten ?? jpeg(name.utf8.reduce(0) { $0 + Int($1) } % 50, zeit: exif(iso)), Zeit.lies(iso), dauer: dauer)
    }
    private func imZiel() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: ziel.path)) ?? []).sorted() }
    private func datei(_ name: String, _ nr: Int, _ iso: String? = "2025-12-24T18:00:00", ordner: String = "a", dauer: Double = 0, bei: [Int] = []) -> KameraDatei {
        KameraDatei(nr: nr, name: name, ordner: ordner, bytes: 1000 + nr, zeit: iso.flatMap(Zeit.lies), dauer: dauer, beiwagen: bei)
    }
    private func namen(_ d: [KameraDatei]) -> [[String]] { Kamera.motive(d).map { $0.dateien.map(\.name) } }
    /// Ein iPhone mit Dezember- und Novemberfotos
    private func iphone() throws {
        geraete.anschliessen("SN1", "iPhone von Anna")
        try dazu("IMG_0001.JPG", "2025-11-30T23:59:58")
        try dazu("IMG_0002.JPG", "2025-12-01T00:00:03")
        try dazu("IMG_0003.JPG", "2025-12-24T18:00:00", jpeg(3, zeit: "2025:12:24 18:00:00", richtung: 6))
        try dazu("IMG_0003.MOV", "2025-12-24T18:00:00", Data("Live".utf8), dauer: 2.5)
        try dazu("IMG_0004.MOV", "2025-12-24T18:05:00", Data("Video".utf8), dauer: 40)
    }
    private func album(_ monat: String) throws -> AlbumInfo { try #require(try quelle.alben().first { $0.id.hasSuffix("_" + monat) }) }

    // MARK: Zuordnen

    @Test func dateienWerdenZuFotos() {
        #expect(namen([datei("IMG_1.HEIC", 1), datei("IMG_1.MOV", 2, dauer: 3), datei("IMG_1.AAE", 3)]) == [["IMG_1.HEIC", "IMG_1.AAE", "IMG_1.MOV"]])
        #expect(namen([datei("DSC1.ARW", 1), datei("DSC1.JPG", 2)]) == [["DSC1.JPG", "DSC1.ARW"]])
        #expect(namen([datei("DSC1.ARW", 1), datei("DSC1.XMP", 2)]) == [["DSC1.ARW", "DSC1.XMP"]])
        // Bearbeitet: Gezeigt wird die neue Fassung, das Original kommt mit
        #expect(namen([datei("IMG_1234.HEIC", 1), datei("IMG_E1234.HEIC", 2), datei("IMG_1234.MOV", 3), datei("IMG_O1234.AAE", 4)]) == [["IMG_E1234.HEIC", "IMG_1234.HEIC", "IMG_1234.MOV", "IMG_O1234.AAE"]])
        // Im Zweifel getrennt: gleicher Name in anderem Ordner, anderes Format, andere Zeit
        #expect(namen([datei("IMG_1.JPG", 1), datei("IMG_1.JPG", 2, ordner: "b")]).count == 2)
        #expect(namen([datei("IMG_1.JPG", 1), datei("IMG_1.PNG", 2)]).count == 2)
        #expect(namen([datei("DSC1.JPG", 1), datei("DSC1.NEF", 2, "2025-12-25T09:00:00")]).count == 2)
        // Videos allein, lange Videos mit gleichem Namen und versteckte Dateien zählen nicht
        #expect(namen([datei("IMG_9.MOV", 1), datei("._IMG_1.JPG", 2), datei("notiz.txt", 3)]).isEmpty)
        #expect(namen([datei("IMG_1.JPG", 1), datei("IMG_1.MP4", 2, dauer: 60)]) == [["IMG_1.JPG"]])
        // Das Gerät nennt selbst eine RAW-Datei unter anderem Namen
        #expect(namen([datei("A.JPG", 1, bei: [2]), datei("B.DNG", 2)]) == [["A.JPG", "B.DNG"]])
    }

    @Test func kennungenBleibenGleich() {
        let a = [datei("IMG_1.JPG", 1), datei("IMG_2.JPG", 2, nil)]
        var b = a; b.reverse(); b[0].nr = 71; b[1].nr = 70
        #expect(Set(Kamera.motive(a).map(\.id)) == Set(Kamera.motive(b).map(\.id)))
        // Eine Zeitzone weiter bleibt es dasselbe Foto, ein anderes Foto bekommt eine andere Kennung
        var c = a[0]; c.zeit = c.zeit!.addingTimeInterval(-9 * 3600); #expect(Kamera.kennung(c) == Kamera.kennung(a[0]))
        c.bytes += 1; #expect(Kamera.kennung(c) != Kamera.kennung(a[0]))
        // Wirklich gleiche Dateien an zwei Orten bleiben zwei Fotos
        var d = a[0]; d.ordner = "b"; d.nr = 9
        let m = Kamera.motive([a[0], d]); #expect(Set(m.map(\.id)).count == 2 && m.allSatisfy { Kennung.gueltig($0.id) })
    }

    @Test func fuenfzigtausendFotos() {
        let start = Date(timeIntervalSince1970: 1_500_000_000)
        let l = (0..<50_000).flatMap { i in [KameraDatei(nr: 2 * i, name: "IMG_\(i % 10000).HEIC", ordner: "\(i / 10000)", bytes: i, zeit: start.addingTimeInterval(Double(i) * 5000)),
                                             KameraDatei(nr: 2 * i + 1, name: "IMG_\(i % 10000).MOV", ordner: "\(i / 10000)", bytes: i, zeit: start)] }
        let t = Date(), m = Kamera.motive(l)
        #expect(m.count == 50_000 && m.allSatisfy { $0.dateien.count == 2 })
        #expect(Date().timeIntervalSince(t) < 20)
    }

    @Test func bildangaben() {
        let a = KameraAngaben(["PixelWidth": 4032, "PixelHeight": 3024, "Orientation": 6, "{Exif}": ["DateTimeOriginal": "2025:12:24 18:00:00", "OffsetTimeOriginal": "+01:00"]])
        #expect(a == KameraAngaben(lage: 6, breite: 4032, hoehe: 3024, zeit: "2025-12-24T18:00:00+01:00"))
        #expect(KameraAngaben(["{TIFF}": ["Orientation": 3], "{Exif}": ["DateTimeOriginal": "kaputt"]]) == KameraAngaben(lage: 3))
    }

    // MARK: Alben und Fotos

    @Test func jederMonatIstEinAlbum() throws {
        try iphone(); try dazu("SCAN.JPG", "2025-12-02T10:00:00"); geraete.ohneDatum("SN1", "SCAN.JPG")
        let a = try quelle.alben()
        #expect(Set(a.map(\.name)) == ["November 2025, iPhone von Anna", "Dezember 2025, iPhone von Anna", "Ohne Datum, iPhone von Anna"])
        let d = try album("2025-12"); #expect(d.anzahl == 2 && d.aenderbar && d.erreichbar && d.geaendert?.hasPrefix("2025-12-24") == true)
        #expect(a.allSatisfy { Kennung.gueltig($0.id) && !$0.id.contains("SN1") })
        let t = try quelle.titelbild(d); #expect(t.width < t.height && t.height == 480)      // das neueste, richtig herum
        #expect(try quelle.fotos(album("ohne"), alt: [:], melde: still).map(\.name) == ["SCAN.JPG"])
    }

    @Test func geraeteDieNichtKoennen() throws {
        #expect(try quelle.alben().isEmpty)                       // nichts angeschlossen, nichts gemerkt
        geraete.anschliessen("SN2", "iPhone von Ben"); geraete.gesperrt = ["SN2"]
        let e = #expect(throws: (any Error).self) { try quelle.alben() }
        #expect(meldung(e!).contains("„Vertrauen“"))
        try iphone()                                              // das andere Gerät bleibt nutzbar
        let a = try quelle.alben(), zu = a.filter { !$0.erreichbar }
        #expect(a.count == 3 && zu.map(\.name) == ["iPhone von Ben ist nicht bereit"] && zu[0].ort?.contains("Entsperre") == true)
        geraete.gesperrt = []; geraete.abziehen("SN1")
        #expect(meldung(try #require(#expect(throws: (any Error).self) { try quelle.alben() })).contains("keine Fotos"))
    }

    @Test func sehrVolleGeraete() throws {
        try iphone(); geraete.unvollstaendig = true
        #expect(try quelle.alben().contains { !$0.erreichbar && $0.name.contains("wird noch gelesen") })
        #expect(try quelle.fotos(album("2025-12"), alt: [:], melde: still).count == 2)
        #expect(geraete.gruendlich == 1)                          // vor dem Öffnen wird immer alles gelesen
    }

    @Test func fotosEinesMonats() throws {
        try iphone()
        let d = try album("2025-12"), f = try quelle.fotos(d, alt: [:], melde: still)
        #expect(f.map(\.name) == ["IMG_0002.JPG", "IMG_0003.JPG"] && f.allSatisfy { Kennung.gueltig($0.id) && ($0.bytes ?? 0) > 0 })
        #expect(f.map(\.zeit) == ["2025-12-01T00:00:03", "2025-12-24T18:00:00"])
        #expect(f[0].breite == 1800 && f[0].hoehe == 1200 && f[1].breite == 1200 && f[1].hoehe == 1800)
        let n = geraete.gefragt
        #expect(try quelle.fotos(d, alt: Dictionary(uniqueKeysWithValues: f.map { ($0.id, $0) }), melde: still) == f && geraete.gefragt == n)
        // Neu angeschlossen: dieselben Kennungen, auch mit einer frischen Quelle
        geraete.abziehen("SN1"); #expect(throws: (any Error).self) { try quelle.fotos(d, alt: [:], melde: still) }
        geraete.wieder("SN1"); quelle = Kamera(geraete)
        #expect(try quelle.fotos(d, alt: [:], melde: still).map(\.id) == f.map(\.id) && (try album("2025-12")).id == d.id)
        #expect(throws: Abgebrochen.self) { try quelle.fotos(d, alt: [:]) { s, _, _ in if s == "Fotos werden aufgelistet" { throw Abgebrochen() } } }
    }

    @Test func ohneBildangabenGehtEsAuch() throws {
        geraete.anschliessen("SN1", "Kamera"); geraete.ohneAngaben = true
        for i in 1...12 { try dazu("DSC_\(i).JPG", String(format: "2025-12-24T18:00:%02d", i), Data([0xFF, 0xD8, UInt8(i)])) }
        let f = try quelle.fotos(album("2025-12"), alt: [:], melde: still)
        #expect(f.count == 12 && f[0].zeit == "2025-12-24T18:00:01" && f[0].breite == nil)
        #expect(geraete.gefragt < 12)                             // gibt nach ein paar Versuchen auf
    }

    // MARK: Vorschau

    @Test func vorschauRichtigHerum() throws {
        try iphone()
        let d = try album("2025-12"), f = try quelle.fotos(d, alt: [:], melde: still)
        func masse(_ x: Foto) throws -> [Int] { let q = CGImageSourceCreateWithData(try quelle.vorschau(x, d.id).0 as CFData, nil)!, b = CGImageSourceCreateImageAtIndex(q, 0, nil)!; return [b.width, b.height] }
        // Das Gerät liefert das Vorschaubild ohne Drehung und ohne Angabe dazu
        geraete.vorschau = 1600
        #expect(try masse(f[0]) == [1600, 1067] && geraete.geladen.isEmpty)
        #expect(try masse(f[1]) == [1067, 1600] && geraete.geladen == ["IMG_0003.JPG"])
        // Nur winzige Vorschaubilder: nach ein paar Versuchen gleich das Original
        geraete.vorschau = 160; geraete.geladen = []; geraete.kleine = 0
        for _ in 0..<6 { #expect(try masse(f[0]) == [1600, 1067]) }
        #expect(geraete.geladen.count == 6 && geraete.kleine == 3)
        // Halb übertragen ist ein Fehler, kein halbes Bild
        geraete.halb = ["IMG_0002.JPG"]
        #expect(throws: (any Error).self) { try quelle.vorschau(f[0], d.id) }
        geraete.abziehen("SN1")
        #expect(meldung(try #require(#expect(throws: (any Error).self) { try quelle.vorschau(f[0], d.id) })).contains("nicht mehr angeschlossen"))
    }

    // MARK: Kopieren

    @Test func kopierenMitAllemWasDazugehoert() throws {
        geraete.anschliessen("SN1", "iPhone")
        let z = "2025-12-24T18:00:00"
        try dazu("IMG_1234.JPG", z); try dazu("IMG_E1234.JPG", z); try dazu("IMG_1234.MOV", z, Data("Live".utf8)); try dazu("IMG_1234.AAE", z, Data("aae".utf8))
        try dazu("DSC1.JPG", z); try dazu("DSC1.DNG", z, Data("raw".utf8))
        let z2 = "2025-12-28T09:30:00"; try dazu("IMG_1234.JPG", z2, jpeg(9, zeit: exif(z2)), ordner: "DCIM/101APPLE")                     // anderes Foto, gleicher Name
        let a = try album("2025-12"), f = try quelle.fotos(a, alt: [:], melde: still); #expect(f.count == 3)
        try Data("fremd".utf8).write(to: ziel.appendingPathComponent("DSC1.JPG"))                       // liegt schon da und bleibt
        let schritte = Kasten<[Int]>([])
        let r = try quelle.kopieren(a.id, f, nach: ziel) { _, n, _ in schritte.aendere { $0.append(n) } }
        #expect(r.allSatisfy { $0.fehler == nil } && r.count == 3 && schritte.wert.max() == 3)
        let da = imZiel()
        #expect(da == ["DSC1 (2).DNG", "DSC1 (2).JPG", "DSC1.JPG", "IMG_1234 (2).JPG", "IMG_1234.AAE", "IMG_1234.JPG", "IMG_1234.MOV", "IMG_E1234.JPG"])
        #expect(try String(contentsOf: ziel.appendingPathComponent("DSC1.JPG"), encoding: .utf8) == "fremd")
        for n in da where n != "DSC1.JPG" {
            let e = try FileManager.default.attributesOfItem(atPath: ziel.appendingPathComponent(n).path)
            let soll = Zeit.lies(n == "IMG_1234 (2).JPG" ? z2 : z)
            #expect(e[.modificationDate] as? Date == soll && e[.creationDate] as? Date == soll)
        }
        // Jede Datei vom Gerät liegt unverändert im Ordner
        let inhalte = Set(try da.map { try Data(contentsOf: ziel.appendingPathComponent($0)) })
        #expect(geraete.inhalte("SN1").isSubset(of: inhalte))

        // Noch einmal, auch nach neuem Anschließen: Erfolg, ohne etwas zu laden
        geraete.abziehen("SN1"); geraete.wieder("SN1"); geraete.geladen = []; quelle = Kamera(geraete)
        #expect(try quelle.kopieren(a.id, f, nach: ziel, melde: still).allSatisfy { $0.fehler == nil })
        #expect(imZiel() == da && geraete.geladen.isEmpty)
        // Gleicher Inhalt mit anderem Datum wird verglichen, nicht verdoppelt
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: ziel.appendingPathComponent("IMG_E1234.JPG").path)
        #expect(try quelle.kopieren(a.id, f, nach: ziel, melde: still).allSatisfy { $0.fehler == nil })
        #expect(imZiel() == da && geraete.geladen == ["IMG_E1234.JPG"])
    }

    private func viele() throws -> (AlbumInfo, [Foto]) {
        geraete.anschliessen("SN1", "iPhone")
        for i in 1...5 { try dazu("IMG_000\(i).JPG", "2025-12-24T18:00:0\(i)") }
        let a = try album("2025-12"); return (a, try quelle.fotos(a, alt: [:], melde: still))
    }

    @Test func abziehenMittendrin() throws {
        let (a, f) = try viele()
        geraete.abziehenNach = 2
        let r = try quelle.kopieren(a.id, f, nach: ziel, melde: still)
        #expect(r.map { $0.fehler == nil } == [true, true, false, false, false] && r[2].fehler!.contains("nicht mehr angeschlossen"))
        #expect(imZiel() == ["IMG_0001.JPG", "IMG_0002.JPG"])
        #expect(throws: (any Error).self) { try quelle.kopieren(a.id, f, nach: ziel, melde: still) }     // gar kein Gerät
        geraete.wieder("SN1"); geraete.geladen = []
        #expect(try quelle.kopieren(a.id, f, nach: ziel, melde: still).allSatisfy { $0.fehler == nil } && geraete.geladen.count == 3)
        #expect(imZiel().count == 5)
    }

    @Test func abbrechenLaesstNichtsHalbesZurueck() throws {
        let (a, f) = try viele()
        // Bricht mitten im Laden des dritten Fotos ab
        #expect(throws: Abgebrochen.self) { try quelle.kopieren(a.id, f, nach: ziel) { [geraete] _, n, _ in if n == 2, geraete.laedtGerade { throw Abgebrochen() } } }
        #expect(imZiel() == ["IMG_0001.JPG", "IMG_0002.JPG"])
    }

    @Test func einzelneFehler() throws {
        let (a, f) = try viele()
        try dazu("IMG_0005.MOV", "2025-12-24T18:00:05", Data("Live".utf8))
        geraete.halb = ["IMG_0002.JPG", "IMG_0005.MOV"]; geraete.weg("SN1", "IMG_0003.JPG")
        let r = try quelle.kopieren(a.id, f, nach: ziel, melde: still)
        #expect(r.map { $0.fehler == nil } == [true, false, false, true, false])
        #expect(r[1].fehler!.contains("unvollständig") && r[2].fehler!.contains("nicht mehr auf dem Gerät") && r[4].fehler!.contains("IMG_0005.MOV"))
        #expect(imZiel() == ["IMG_0001.JPG", "IMG_0004.JPG", "IMG_0005.JPG"])
        geraete.halb = []
        #expect(try quelle.kopieren(a.id, f, nach: ziel, melde: still)[4].fehler == nil && imZiel().contains("IMG_0005.MOV"))
        #expect(throws: (any Error).self) { try quelle.kopieren(a.id, f, nach: ort.appendingPathComponent("gibtsnicht"), melde: still) }
    }

    @Test func umgewandeltesJPEGDarfKleinerSein() throws {
        geraete.anschliessen("SN1", "iPhone"); try dazu("IMG_1.JPG", "2025-12-24T18:00:00"); geraete.angekuendigt = 5000
        let a = try album("2025-12"), f = try quelle.fotos(a, alt: [:], melde: still)
        for _ in 0..<2 { #expect(try quelle.kopieren(a.id, f, nach: ziel, melde: still)[0].fehler == nil) }
        #expect(imZiel() == ["IMG_1.JPG"])
    }

    @Test func namenFuehrenNieHinaus() throws {
        #expect(Kamera.dateiname("../../böse.jpg") == "_.._böse.jpg" && Kamera.dateiname("..") == "Foto" && Kamera.dateiname("a:b\n.jpg") == "a_b_.jpg")
        let m = Kamera.Motiv(dateien: [datei("A.JPG", 1), datei("a.jpg", 2)])
        #expect(Kamera.namen(m, 1) == ["A.JPG", "a_2.jpg"] && Kamera.namen(m, 2) == ["A (2).JPG", "a (2)_2.jpg"])
    }

    // MARK: Ganzer Ablauf

    @Test func vomAnschliessenBisZumKopieren() throws {
        geraete.anschliessen("SN1", "iPhone")
        for s in 0..<2 { for v in 0..<3 { let z = "2025-12-2\(s)T18:00:0\(v * 2)"; try dazu("IMG_00\(s)\(v).JPG", z, jpeg(s, v, zeit: exif(z))) } }
        let a = try album("2025-12"), vorher = geraete.inhalte("SN1")
        let b = try Ablauf.abgleichen(quelle, a, still); try Ablauf.analysieren(b, still)
        let datei = try #require(try b.album()), bilder = bilderLaden(b, datei, try b.analyse(), schutz: [])
        #expect(b.hinweis == nil && Serien.bilde(bilder, Regler(), gruppen: [:]).filter(\.mehrere).map(\.fotos.count) == [3, 3])

        // Entfernen und Zurückholen gibt es nicht, das Album bleibt vollständig
        let raus = Set(datei.fotos.prefix(2).map(\.id))
        #expect(throws: (any Error).self) { try Ablauf.anwenden(quelle, b, raus, schutz: []) }
        #expect(throws: (any Error).self) { try quelle.zurueckholen(Sicherung(album_id: a.id, album: a.name, quelle: .kamera, entfernt: Array(raus))) }
        #expect(try b.album()?.fotos.count == 6)

        let r = try quelle.kopieren(a.id, datei.fotos.filter { !raus.contains($0.id) }, nach: ziel, melde: still)
        #expect(r.count == 4 && r.allSatisfy { $0.fehler == nil } && imZiel().count == 4 && geraete.inhalte("SN1") == vorher)

        // Ohne Gerät: die geladenen Monate bleiben sichtbar, weil die Quelle einen Fehler meldet
        geraete.abziehen("SN1"); #expect(throws: (any Error).self) { try quelle.alben() }
        #expect(Ablage.alben(.kamera).map(\.id) == [a.id])
        geraete.wieder("SN1"); let n = geraete.geladen.count
        #expect(try Ablauf.abgleichen(Kamera(geraete), a, still).album()?.fotos == datei.fotos && geraete.geladen.count == n)
    }

    /// Der Quelltext darf keine Funktion enthalten, die am Gerät etwas ändert
    @Test func derQuelltextLoeschtNie() throws {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PhotoSort/Quellen/Kamera.swift").standardizedFileURL
        let s = try String(contentsOf: u, encoding: .utf8)
        for w in ["requestDelete", "requestUpload", "requestSendPTP", "requestSyncClock", "requestTakePicture", "requestEject"] { #expect(!s.contains(w)) }
        #expect(s.components(separatedBy: "deleteAfterSuccessfulDownload").count == s.components(separatedBy: "deleteAfterSuccessfulDownload: false").count)
    }
} }

/// Spielt angeschlossene Geräte nach. Jedes Anschließen vergibt neue Nummern, wie das echte Framework neue Objekte.
final class FalscheGeraete: Geraete, @unchecked Sendable {
    private struct Eintrag { var datei: KameraDatei; var inhalt: Data }
    private struct Geraet { var name: String; var da = true; var dateien: [Eintrag] = [] }
    private let lock = NSRecursiveLock()
    private var alle: [String: Geraet] = [:], zaehler = 0
    var gesperrt: Set<String> = [], halb: Set<String> = [], unvollstaendig = false, ohneAngaben = false, angekuendigt = 0
    var vorschau: Int?, abziehenNach: Int?
    var geladen: [String] = [], gefragt = 0, kleine = 0, gruendlich = 0, laedtGerade = false
    private func sicher<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    func anschliessen(_ id: String, _ name: String) { sicher { alle[id] = Geraet(name: name) } }
    func abziehen(_ id: String) { sicher { alle[id]!.da = false } }
    func wieder(_ id: String) { sicher { alle[id]!.da = true; for i in alle[id]!.dateien.indices { zaehler += 1; alle[id]!.dateien[i].datei.nr = zaehler }; alle[id]!.dateien.shuffle() } }
    func dazu(_ id: String, _ name: String, _ ordner: String, _ inhalt: Data, _ zeit: Date?, dauer: Double) {
        sicher { zaehler += 1; alle[id]!.dateien.append(Eintrag(datei: KameraDatei(nr: zaehler, name: name, ordner: ordner, bytes: inhalt.count, zeit: zeit, dauer: dauer), inhalt: inhalt)) }
    }
    func ohneDatum(_ id: String, _ name: String) { sicher { let i = alle[id]!.dateien.firstIndex { $0.datei.name == name }!; alle[id]!.dateien[i].datei.zeit = nil } }
    func weg(_ id: String, _ name: String) { sicher { alle[id]!.dateien.removeAll { $0.datei.name == name } } }
    func inhalte(_ id: String) -> Set<Data> { sicher { Set(alle[id]!.dateien.map(\.inhalt)) } }
    private func hole(_ id: String, _ nr: Int) throws -> Eintrag {
        try sicher {
            guard let g = alle[id], g.da else { throw KameraFehler.abgezogen("Das Gerät") }
            guard let e = g.dateien.first(where: { $0.datei.nr == nr }) else { throw KameraFehler.fehlt }
            return e
        }
    }

    func suche() throws -> [KameraGeraet] { sicher { alle.filter(\.value.da).map { KameraGeraet(id: $0.key, name: $0.value.name) }.sorted { $0.name < $1.name } } }
    func dateien(_ geraet: String, eilig: Bool, melde: Melde) throws -> (dateien: [KameraDatei], vollstaendig: Bool) {
        try melde("Das Gerät wird gelesen", 0, 0)
        return try sicher {
            guard let g = alle[geraet], g.da else { throw KameraFehler.abgezogen("Das Gerät") }
            if gesperrt.contains(geraet) { throw KameraFehler.gesperrt(g.name) }
            if !eilig { gruendlich += 1 }
            return (g.dateien.map { var d = $0.datei; d.bytes += angekuendigt; return d }, !(unvollstaendig && eilig))
        }
    }
    func angaben(_ geraet: String, _ nr: Int) throws -> KameraAngaben? {
        let e = try hole(geraet, nr); sicher { gefragt += 1 }
        guard !ohneAngaben, let q = CGImageSourceCreateWithData(e.inhalt as CFData, nil), let d = CGImageSourceCopyPropertiesAtIndex(q, 0, nil) as? [AnyHashable: Any] else { return nil }
        return KameraAngaben(d)
    }
    /// Verkleinert, aber absichtlich ohne Drehung und ohne Angabe dazu
    func vorschaubild(_ geraet: String, _ nr: Int, seite: Int) throws -> Data? {
        let e = try hole(geraet, nr)
        guard let v = vorschau, let q = CGImageSourceCreateWithData(e.inhalt as CFData, nil) else { return nil }
        sicher { if v < 1000 { kleine += 1 } }
        let k = CGImageSourceCreateThumbnailAtIndex(q, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: min(v, seite)] as CFDictionary)
        return try k.map { try Bilddatei.jpeg($0) }
    }
    func lade(_ geraet: String, _ nr: Int, nach ziel: URL, weiter: () throws -> Void) throws {
        let e = try hole(geraet, nr), haelfte = e.inhalt.prefix(e.inhalt.count / 2)
        sicher { laedtGerade = true }; defer { sicher { laedtGerade = false } }
        // Wie beim echten Gerät liegt bei einem Abbruch die halbe Datei schon da
        try haelfte.write(to: ziel); try weiter()
        if sicher({ if let n = abziehenNach { abziehenNach = n - 1; return n == 0 }; return false }) { abziehenNach = nil; abziehen(geraet); throw KameraFehler.abgezogen("iPhone") }
        if !halb.contains(e.datei.name) { try e.inhalt.write(to: ziel) }
        sicher { geladen.append(e.datei.name) }
    }
}
