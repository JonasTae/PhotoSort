import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotoSort

/// Markieren in künstlichen Dateien und selbst geschriebenen Beiwagen. Nie an echten Fotos oder Katalogen.
extension Alle { @Suite final class MarkierungenTests {
    let ort: URL, o: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("markierungen-test-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app"); o = ort.appendingPathComponent("Fotos")
        for u in [Ablage.wurzel, o] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
    }
    deinit { try? FileManager.default.removeItem(at: ort) }

    // MARK: Hilfen

    private let still: Melde = { _, _, _ in }
    private func pfad(_ n: String) -> URL { o.appendingPathComponent(n) }
    private func daten(_ n: String) throws -> Data { try Data(contentsOf: pfad(n)) }
    private func gibt(_ n: String) -> Bool { FileManager.default.fileExists(atPath: pfad(n).path) }
    @discardableResult private func foto(_ n: String, _ v: Int = 0, typ: UTType = .jpeg) throws -> Data {
        let z = CGImageDestinationCreateWithURL(pfad(n) as CFURL, typ.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(z, Testbilder.bild(szene: 0, variante: v, breite: 300, hoehe: 200).0, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:07:10 09:12:0\(v)"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(z)); return try daten(n)
    }
    private func quelle(unterordner: Bool = false) throws -> (Markierungen, AlbumInfo) {
        let (id, e) = try Markierungen.pruefe(o, unterordner: unterordner), q = Markierungen([id: e])
        return (q, try q.alben()[0])
    }
    private func markiere(_ q: Markierungen, _ a: AlbumInfo, _ namen: Set<String>? = nil) throws -> (Sicherung, [Ergebnis]) {
        let f = try q.fotos(a, alt: [:], melde: still).filter { namen?.contains($0.name) ?? true }, r = try q.entfernen(a.id, f), ok = r.filter { $0.fehler == nil }
        return (Sicherung(album_id: a.id, album: a.name, quelle: .xmp, entfernt: ok.map(\.id), verschoben: Dictionary(uniqueKeysWithValues: ok.map { ($0.id, $0.nach!) })), r)
    }
    private func namen(_ q: Markierungen, _ a: AlbumInfo) throws -> [String] { try q.fotos(a, alt: [:], melde: still).map(\.name) }

    /// Setzt einen Block vor den ersten anderen Block nach JFIF und EXIF
    private func block(_ d: Data, _ marke: UInt8, _ inhalt: Data) -> Data {
        var p = 2
        while d[p + 1] == 0xE0 || (d[p + 1] == 0xE1 && d[p + 4] == 69) { p += 2 + (Int(d[p + 2]) << 8 | Int(d[p + 3])) }
        let n = inhalt.count + 2
        return d[..<p] + Data([0xFF, marke, UInt8(n >> 8), UInt8(n & 255)]) + inhalt + d[p...]
    }
    private func mitXMP(_ d: Data, _ x: String) -> Data { block(d, 0xE1, Data("http://ns.adobe.com/xap/1.0/\0".utf8) + Data(x.utf8)) }
    /// Beim JPEG alles ab den Bilddaten
    private func bilddaten(_ d: Data) throws -> Data { d[(try JPEG(Leser([UInt8](d))).bilddaten)...] }
    private func xmp(_ d: Data) throws -> XMP { try XMP(JPEG(Leser([UInt8](d))).paket!) }
    private func pixel(_ n: String) -> Data { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(pfad(n) as CFURL, nil)!, 0, nil)!.dataProvider!.data! as Data }

    private static let lightroom = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00        ">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:xmp="http://ns.adobe.com/xap/1.0/"
        xmlns:xmpDM="http://ns.adobe.com/xmp/1.0/DynamicMedia/"
        xmlns:dc="http://purl.org/dc/elements/1.1/"
        xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
        xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       xmp:Rating="3"
       xmpDM:pick="1"
       photoshop:SidecarForExtension="CR2"
       crs:Exposure2012="+0.35"
       crs:HasSettings="True">
       <xmpDM:good>true</xmpDM:good>
       <dc:title><rdf:Alt><rdf:li xml:lang="x-default">Straße &amp; Meer &lt;1&gt;</rdf:li></rdf:Alt></dc:title>
       <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>

    """

    /// So steht es in einer Bilddatei selbst
    private static let ohneEndung = lightroom.replacingOccurrences(of: " photoshop:SidecarForExtension=\"CR2\"", with: "")

    // MARK: JPEG

    @Test func jpegOhneXMP() throws {
        let vorher = try foto("a.jpg"); try foto("b.jpg", 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: pfad("a.jpg").path)
        #expect(setxattr(pfad("a.jpg").path, "com.example.test", "wert", 4, 0, 0) == 0)
        let geburt = try FileManager.default.attributesOfItem(atPath: pfad("a.jpg").path)[.creationDate] as! Date
        let (q, a) = try quelle(); #expect(a.anzahl == 2 && a.id.hasPrefix("xmp_") && Kennung.gueltig(a.id))
        let kennung = try q.fotos(a, alt: [:], melde: still)[0].id
        let (s, r) = try markiere(q, a, ["a.jpg"]); #expect(r.allSatisfy { $0.fehler == nil })
        #expect(try namen(q, a) == ["b.jpg"] && q.alben()[0].anzahl == 1)
        let neu = try daten("a.jpg"); #expect(try neu != vorher && bilddaten(neu) == bilddaten(vorher))
        // Ein fremder Leser (ImageIO) versteht die Markierung
        let m = CGImageSourceCopyMetadataAtIndex(CGImageSourceCreateWithURL(pfad("a.jpg") as CFURL, nil)!, 0, nil)!
        #expect(CGImageMetadataCopyStringValueWithPath(m, nil, "xmp:Rating" as CFString) as String? == "-1")
        #expect(CGImageMetadataCopyStringValueWithPath(m, nil, "xmpDM:pick" as CFString) as String? == "-1")
        let at = try FileManager.default.attributesOfItem(atPath: pfad("a.jpg").path)
        #expect(at[.posixPermissions] as? Int == 0o640 && getxattr(pfad("a.jpg").path, "com.example.test", nil, 0, 0, 0) == 4)
        #expect(abs((at[.creationDate] as! Date).timeIntervalSince(geburt)) < 0.01 && at[.modificationDate] as! Date > geburt)
        #expect(try q.zurueckholen(s) == 1 && daten("a.jpg") == vorher)
        #expect(try q.fotos(a, alt: [:], melde: still)[0].id == kennung)
        #expect(try q.zurueckholen(s) == 1 && daten("a.jpg") == vorher)          // zweimal schadet nicht
        #expect(try FileManager.default.contentsOfDirectory(atPath: o.path).sorted() == ["a.jpg", "b.jpg"])
    }

    @Test func jpegMitBearbeitungen() throws {
        let vorher = mitXMP(try foto("a.jpg"), Self.ohneEndung); try vorher.write(to: pfad("a.jpg"))
        let (q, a) = try quelle(), (s, r) = try markiere(q, a); #expect(r[0].fehler == nil)
        let x = try xmp(try daten("a.jpg")), t = String(decoding: x.b, as: UTF8.self)
        #expect(x.funde[.pick]?.wert == "-1" && x.funde[.good]?.wert == "False" && x.funde[.label]?.wert == "1" && x.funde[.rating]?.wert == "3")      // Sterne bleiben
        #expect(t.contains("crs:Exposure2012=\"+0.35\"") && t.contains("Straße &amp; Meer &lt;1&gt;") && t.contains("<rdf:li>255, 255</rdf:li>"))
        #expect(try bilddaten(daten("a.jpg")) == bilddaten(vorher))
        #expect(try q.zurueckholen(s) == 1 && daten("a.jpg") == vorher)
    }

    @Test func spaetereAenderungenBleiben() throws {
        try foto("a.jpg"); try foto("b.jpg", 1)
        let (q, a) = try quelle(), (s, _) = try markiere(q, a)
        // Lightroom schreibt um: neue Belichtung bei a, bei b hat jemand das Foto inzwischen angenommen
        for (n, pick) in [("a.jpg", "-1"), ("b.jpg", "1")] {
            let neu = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:xmpDM="http://ns.adobe.com/xmp/1.0/DynamicMedia/" xmlns:digiKam="http://www.digikam.org/ns/1.0/" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+1.00" xmp:Rating="4" digiKam:PickLabel="1"><xmpDM:pick>\(pick)</xmpDM:pick><xmpDM:good>false</xmpDM:good></rdf:Description></rdf:RDF></x:xmpmeta>
            """
            let d = [UInt8](try daten(n)); try Data(JPEG(Leser(d)).ersetze(d, Array(neu.utf8))).write(to: pfad(n))
        }
        #expect(try namen(q, a) == ["b.jpg"])
        #expect(try q.zurueckholen(s) == 2)
        let x = try xmp(daten("a.jpg")), y = try xmp(daten("b.jpg"))
        #expect(x.funde[.pick] == nil && x.funde[.good] == nil && x.funde[.label] == nil && x.funde[.rating]?.wert == "4")
        #expect(y.funde[.pick]?.wert == "1" && y.funde[.rating]?.wert == "4")
        #expect(String(decoding: x.b, as: UTF8.self).contains("crs:Exposure2012=\"+1.00\""))
    }

    @Test func langesXMP() throws {
        let kurz = Self.lightroom.replacingOccurrences(of: "crs:HasSettings=\"True\"", with: "xmlns:xmpNote=\"http://ns.adobe.com/xmp/note/\" xmpNote:HasExtendedXMP=\"0123456789ABCDEF0123456789ABCDEF\"")
        let teil = Data("http://ns.adobe.com/xmp/extension/\0".utf8) + Data("0123456789ABCDEF0123456789ABCDEF".utf8) + Data([0, 0, 0x9C, 0x40, 0, 0, 0, 0]) + Data(repeating: 65, count: 40000)
        let vorher = mitXMP(block(try foto("a.jpg"), 0xE1, teil), kurz); try vorher.write(to: pfad("a.jpg"))
        // Der XMP-Block ist randvoll, aber mit Luft
        let luft = String(repeating: " ", count: 65502 - Self.lightroom.utf8.count - 60)
        let voll = mitXMP(try foto("b.jpg", 1), Self.lightroom + luft + "<?xpacket end=\"w\"?>" + String(repeating: " ", count: 41)); try voll.write(to: pfad("b.jpg"))
        // Randvoll ohne Luft
        let dicht = mitXMP(try foto("c.jpg", 2), Self.lightroom + "<!--" + String(repeating: "x", count: 65502 - Self.lightroom.utf8.count - 7) + "-->"); try dicht.write(to: pfad("c.jpg"))
        let (q, a) = try quelle(), (s, r) = try markiere(q, a)
        #expect(r.map { $0.fehler == nil } == [true, true, false])
        #expect(try daten("a.jpg").range(of: teil) != nil && bilddaten(daten("a.jpg")) == bilddaten(vorher) && bilddaten(daten("b.jpg")) == bilddaten(voll))
        #expect(try xmp(daten("b.jpg")).abgelehnt == true && daten("c.jpg") == dicht)
        #expect(try q.zurueckholen(s) == 2 && daten("a.jpg") == vorher)
        #expect(try xmp(daten("b.jpg")).funde[.pick]?.wert == "1" && bilddaten(daten("b.jpg")) == bilddaten(voll))
    }

    /// Verweise auf Zusatzbilder (MPF) zählen ab ihrer eigenen Stelle
    @Test func zusatzbilder() throws {
        let roh = try foto("a.jpg"), mpf = Data("MPF\0II*\0".utf8) + Data(repeating: 7, count: 40)
        let vorn = block(roh, 0xE2, mpf); try vorn.write(to: pfad("a.jpg"))                           // ohne XMP: neuer Block kommt davor
        let hinten = block(mitXMP(try foto("b.jpg", 1), Self.lightroom + String(repeating: " ", count: 2000)), 0xE2, mpf); try hinten.write(to: pfad("b.jpg"))
        let eng = block(mitXMP(try foto("c.jpg", 2), Self.lightroom), 0xE2, mpf); try eng.write(to: pfad("c.jpg"))
        func abstand(_ d: Data) -> Int { d.count - d.range(of: mpf)!.lowerBound }
        let (q, a) = try quelle(), (_, r) = try markiere(q, a)
        #expect(r.map { $0.fehler == nil } == [true, true, false])
        #expect(try abstand(daten("a.jpg")) == abstand(vorn) && abstand(daten("b.jpg")) == abstand(hinten) && daten("c.jpg") == eng)
    }

    @Test func kaputtesBleibtUnberuehrt() throws {
        let gut = try foto("a.jpg")
        let faelle: [String: Data] = ["abgeschnitten.jpg": gut.prefix(60), "keins.jpg": Data("Kein Bild".utf8), "xmp.jpg": mitXMP(gut, "<x:xmpmeta><kaputt"),
            "doppelt.jpg": mitXMP(mitXMP(gut, Self.lightroom), Self.lightroom), "doctype.jpg": mitXMP(gut, "<!DOCTYPE a [<!ENTITY b \"c\">]>" + Self.lightroom),
            "leer.jpg": Data(), "bild.png": try foto("bild.png", typ: .png)]
        for (n, d) in faelle { try d.write(to: pfad(n)) }
        try foto("fest.jpg"); #expect(chmod(pfad("fest.jpg").path, 0o444) == 0)
        let (q, a) = try quelle(), (s, r) = try markiere(q, a)
        #expect(r.count == 9 && r.filter { $0.fehler == nil }.count == 1 && s.entfernt.count == 1)
        for (n, d) in faelle { #expect(try daten(n) == d, "\(n)") }
        #expect(try namen(q, a).count == 8)
    }

    @Test func ersetztesBildGiltAlsNeu() throws {
        try foto("a.jpg"); let (q, a) = try quelle(), alt = try q.fotos(a, alt: [:], melde: still)[0]
        let z = CGImageDestinationCreateWithURL(pfad("a.jpg") as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!       // gleiche Zeit und Maße, anderes Bild
        CGImageDestinationAddImage(z, Testbilder.bild(szene: 3, variante: 1, breite: 300, hoehe: 200).0, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:07:10 09:12:00"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(z)); let neu = try daten("a.jpg")
        #expect(try q.fotos(a, alt: [:], melde: still)[0].id != alt.id)
        #expect(try q.entfernen(a.id, [alt])[0].fehler != nil && daten("a.jpg") == neu)
    }

    // MARK: Beiwagen

    @Test func rawMitUndOhneBeiwagen() throws {
        let raw = try foto("a.cr2", typ: .tiff); try foto("b.cr2", 1, typ: .tiff); try foto("c.nef", 2, typ: .tiff)
        try Data(Self.lightroom.utf8).write(to: pfad("a.xmp"))
        let digikam = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n" + Self.ohneEndung + "<?xpacket end=\"w\"?>"
        try Data(digikam.utf8).write(to: pfad("a.cr2.xmp"))
        try Data(Self.lightroom.utf8).write(to: pfad("c.xmp"))                    // gehört laut Vermerk zu einer CR2
        let (q, a) = try quelle(); #expect(a.anzahl == 3)
        let (s, r) = try markiere(q, a); #expect(r.map { $0.fehler == nil } == [true, true, false])
        #expect(try daten("a.cr2") == raw && String(decoding: daten("c.xmp"), as: UTF8.self) == Self.lightroom)
        for n in ["a.xmp", "a.cr2.xmp", "b.xmp"] { #expect(try XMP([UInt8](daten(n))).abgelehnt == true) }
        #expect(try String(decoding: daten("a.xmp"), as: UTF8.self).contains("crs:Exposure2012=\"+0.35\"") && XMP([UInt8](daten("b.xmp"))).funde[.endung]?.wert == "CR2")
        #expect(!gibt("b.cr2.xmp")); #expect(try namen(q, a) == ["c.nef"])
        #expect(try q.zurueckholen(s) == 2 && !gibt("b.xmp"))
        #expect(try String(decoding: daten("a.xmp"), as: UTF8.self) == Self.lightroom && String(decoding: daten("a.cr2.xmp"), as: UTF8.self) == digikam)
    }

    @Test func neuerBeiwagenMitSpaeterenBearbeitungenBleibt() throws {
        try foto("a.cr2", typ: .tiff); let (q, a) = try quelle(), (s, r) = try markiere(q, a); #expect(r.map(\.fehler) == [nil])
        let t = try String(decoding: daten("a.xmp"), as: UTF8.self).replacingOccurrences(of: "</rdf:RDF>", with: "<rdf:Description rdf:about=\"\" xmlns:crs=\"http://ns.adobe.com/camera-raw-settings/1.0/\" crs:Tint=\"4\"/></rdf:RDF>")
        try Data(t.utf8).write(to: pfad("a.xmp"))
        #expect(try q.zurueckholen(s) == 1); let x = try XMP([UInt8](daten("a.xmp")))
        #expect(x.abgelehnt == nil && x.funde[.pick] == nil && String(decoding: x.b, as: UTF8.self).contains("crs:Tint=\"4\""))
    }

    @Test func paarAusRawUndJPEG() throws {
        let raw = try foto("a.CR2", typ: .tiff), jpg = try foto("a.JPG"); try foto("b.jpg", 1)
        let (q, a) = try quelle(), f = try q.fotos(a, alt: [:], melde: still)
        #expect(f.map(\.name) == ["a.JPG", "b.jpg"] && a.anzahl == 2)
        let (s, r) = try markiere(q, a, ["a.JPG"]); #expect(r[0].fehler == nil)
        #expect(try daten("a.CR2") == raw && XMP([UInt8](daten("a.xmp"))).abgelehnt == true && xmp(daten("a.JPG")).abgelehnt == true && namen(q, a) == ["b.jpg"])
        #expect(try q.zurueckholen(s) == 1 && daten("a.JPG") == jpg && !gibt("a.xmp") && daten("a.CR2") == raw)
        // Ist der Beiwagen kaputt, bleibt auch das JPEG, wie es war
        try Data("<x:xmpmeta".utf8).write(to: pfad("a.xmp"))
        #expect(try q.entfernen(a.id, [f[0]])[0].fehler != nil && daten("a.JPG") == jpg)
        // Lässt sich der Beiwagen nicht schreiben, wird das JPEG zurückgesetzt
        try Data(Self.lightroom.utf8).write(to: pfad("a.xmp")); #expect(chmod(pfad("a.xmp").path, 0o444) == 0)
        #expect(try q.entfernen(a.id, [f[0]])[0].fehler != nil && daten("a.JPG") == jpg && namen(q, a).count == 2)
        // In Lightroom wieder freigegeben: Dort ändert sich nur der Beiwagen
        #expect(chmod(pfad("a.xmp").path, 0o644) == 0); _ = try q.entfernen(a.id, [f[0]]); #expect(try namen(q, a) == ["b.jpg"])
        try Data(Self.lightroom.replacingOccurrences(of: "xmpDM:pick=\"1\"", with: "xmpDM:pick=\"0\"").utf8).write(to: pfad("a.xmp")); #expect(try namen(q, a).count == 2)
    }

    @Test func zweiRawsMitGleichemNamen() throws {
        try foto("a.cr2", typ: .tiff); try foto("a.dng", typ: .tiff); let (q, a) = try quelle(), (_, r) = try markiere(q, a)
        #expect(r.count == 2 && r.allSatisfy { $0.fehler != nil } && !gibt("a.xmp"))
    }

    // MARK: TIFF und DNG

    @Test func tiff() throws {
        try foto("a.tif", typ: .tiff); let bild = pixel("a.tif"), (q, a) = try quelle(), vorher = try q.fotos(a, alt: [:], melde: still)[0]
        let (s, r) = try markiere(q, a); #expect(r[0].fehler == nil); #expect(try namen(q, a).isEmpty)
        #expect(pixel("a.tif") == bild && Bilddatei.lies(pfad("a.tif")).zeit == "2025-07-10T09:12:00")
        let n = try daten("a.tif").count
        #expect(try q.zurueckholen(s) == 1 && q.fotos(a, alt: [:], melde: still)[0].id == vorher.id && pixel("a.tif") == bild)
        _ = try markiere(q, a); #expect(try daten("a.tif").count == n)            // beim zweiten Mal reicht der Platz
        // Mit vorhandenen Bearbeitungen ohne Luft
        let d = [UInt8](try foto("b.tif", 1, typ: .tiff)); try Data(TIFF(Leser(d)).ersetze(d, Array(Self.lightroom.utf8))).write(to: pfad("b.tif"))
        let (s2, r2) = try markiere(q, a); #expect(r2.count == 1 && r2[0].fehler == nil)
        let x = try XMP(TIFF(Leser([UInt8](daten("b.tif")))).paket!); #expect(x.abgelehnt == true && String(decoding: x.b, as: UTF8.self).contains("crs:Exposure2012"))
        _ = try q.zurueckholen(s2); #expect(try XMP(TIFF(Leser([UInt8](daten("b.tif")))).paket!).funde[.pick]?.wert == "1")
    }

    @Test func dngBekommtBeiwagenMitAllenAngaben() throws {
        let d = [UInt8](try foto("a.dng", typ: .tiff)), x = Self.ohneEndung
        let dng = Data(try TIFF(Leser(d)).ersetze(d, Array(x.utf8))); try dng.write(to: pfad("a.dng"))
        let (q, a) = try quelle(), (s, r) = try markiere(q, a); #expect(r.map(\.fehler) == [nil])
        #expect(try daten("a.dng") == dng && String(decoding: daten("a.xmp"), as: UTF8.self).contains("crs:Exposure2012=\"+0.35\""))
        let offen = try namen(q, a); #expect(offen == [])
        #expect(try q.zurueckholen(s) == 1 && !gibt("a.xmp") && namen(q, a) == ["a.dng"])
        // Lightroom schreibt die Markierung inzwischen in die DNG-Datei: melden, und der ältere Beiwagen bleibt älter
        let (s2, _) = try markiere(q, a), b = [UInt8](dng), t = try TIFF(Leser(b)), abgelehnt = try XMP(t.paket!).markiert(sterne: true).b
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9000)], ofItemAtPath: pfad("a.xmp").path)
        let gespeichert = Data(try t.ersetze(b, abgelehnt)); try gespeichert.write(to: pfad("a.dng"))
        #expect(throws: Fehler.self) { try q.zurueckholen(s2) }
        #expect(try daten("a.dng") == gespeichert && namen(q, a) == [])
        try dng.write(to: pfad("a.dng")); #expect(try q.zurueckholen(s2) == 1 && namen(q, a) == ["a.dng"])
        // Liegt ein älterer Beiwagen daneben, darf er nicht plötzlich gelten
        try Data(x.utf8).write(to: pfad("a.xmp")); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9000)], ofItemAtPath: pfad("a.xmp").path)
        #expect(try markiere(q, a).1[0].fehler != nil && String(decoding: daten("a.xmp"), as: UTF8.self) == x)
    }

    // MARK: Ganzer Ablauf

    @Test func pruefen() throws {
        #expect(throws: Fehler.self) { try Markierungen.pruefe(self.o, unterordner: false) }
        try FileManager.default.createDirectory(at: pfad("Unter"), withIntermediateDirectories: true); try foto("Unter/a.jpg")
        #expect(throws: Fehler.self) { try Markierungen.pruefe(self.o, unterordner: false) }
        #expect(throws: Fehler.self) { try Markierungen.pruefe(self.pfad("fehlt"), unterordner: false) }
        let (q, a) = try quelle(unterordner: true); #expect(try q.fotos(a, alt: [:], melde: still)[0].pfad == "Unter/a.jpg")
        #expect(throws: Abgebrochen.self) { try q.fotos(a, alt: [:]) { _, _, _ in throw Abgebrochen() } }
        try FileManager.default.moveItem(at: o, to: ort.appendingPathComponent("weg"))
        #expect(try !q.alben()[0].erreichbar)
        #expect(throws: Fehler.self) { try q.fotos(a, alt: [:], melde: self.still) }
        #expect(throws: Fehler.self) { try q.entfernen(a.id, []) }
    }

    @Test func ablauf() throws {
        try Testbilder.ordner(o, serien: [3], einzelne: 1); let vorher = try daten("IMG_0002.jpg"), (q, a) = try quelle()
        let b = try Ablauf.abgleichen(q, a, still), f = try b.album()!.fotos; #expect(f.count == 4 && f.allSatisfy { b.bild($0.id) != nil })
        let r = try Ablauf.anwenden(q, b, [f[1].id, f[2].id], schutz: []); #expect(r.entfernt == 2 && r.fehler.isEmpty)
        #expect(try b.album()!.fotos.count == 2 && q.fotos(a, alt: [:], melde: still).count == 2)
        let s = try FileManager.default.contentsOfDirectory(at: b.sicherungen, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" }!
        #expect(try Ablauf.zurueckholen(q, b, s) == 2 && b.album()!.fotos.map(\.id) == f.map(\.id) && daten("IMG_0002.jpg") == vorher)
        let i = QuellenID.xmp.info; #expect(QuellenID.xmp.gebaut && i.ordner && i.drehen == nil && !i.grenze.contains("–"))
    }
} }
