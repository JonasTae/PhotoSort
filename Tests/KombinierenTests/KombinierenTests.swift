import CoreImage
import CoreML
import Foundation
import Testing
import Vision
@testable import Kombinieren
import Testgesichter

private func unscharf(_ b: CGImage, _ s: Double) -> CGImage {
    let q = CIImage(cgImage: b); return CIContext().createCGImage(q.clampedToExtent().applyingGaussianBlur(sigma: s), from: q.extent, format: .RGBA8, colorSpace: b.colorSpace)!
}
private func bericht(_ name: String, _ m: Montage) {
    for p in m.personen { for k in p.kandidaten { print(name, "Person", p.id + 1, String(format: "%.2f", p.offen), "Foto", k.foto + 1, String(format: "offen %.2f naht %.4f spitze %.4f passung %.4f fleck %.3f umfeld %.3f schaerfe %.2f", k.offen, k.naht, k.spitze, k.passung, k.fleck, k.umfeld, k.schaerfe), k.teil == .augen ? "Augen" : "Gesicht", k.urteil.text, p.gewaehlt == k.foto ? "<- gewählt" : "") } }
}
/// Zwei Leute, der rechte blinzelt im ersten Foto. `aendere` macht den zweiten Kopf im zweiten Foto schwierig.
private func paar(_ aendere: (inout Kopf) -> Void) -> [Aufnahme] {
    let g = gruppe(); var a = g[0], b = g[0]
    a.koepfe = Array(a.koepfe[1...2]); b.koepfe = a.koepfe; b.koepfe[1].offen = 1; b.koepfe[1].x += 0.004; b.saat = 9; b.licht = 1.05; aendere(&b.koepfe[1])
    return [a, b]
}

/// Ohne Neural Engine, etwa auf den virtuellen Macs von GitHub, misst Apples Bilderkennung etwas anders. Auf jedem Mac mit M-Chip ist sie da.
private let neuralEngine = MLComputeDevice.allComputeDevices.contains { if case .neuralEngine = $0 { true } else { false } }

@Suite(.serialized) struct Kombinierentests {
    @Test func alleAugenOffen() throws {
        let m = try Montage(gruppe().map(rendere))
        for g in 0..<3 {
            try m.waehle(grund: g); bericht("Gruppe \(g + 1)", m)
            #expect(m.personen.count == 3); #expect(m.personen.filter { $0.gewaehlt != nil }.count == 1)
            #expect(try m.nachgemessen(m.ergebnis()).allSatisfy { ($0 ?? 0) > Montage.offenGenug })
        }
    }
    /// Außerhalb der ersetzten Gesichter bleibt jeder Pixel gleich
    @Test func restUnveraendert() throws {
        let m = try Montage(gruppe().map(rendere)), e = m.ergebnis(), r = m.personen.first { $0.gewaehlt != nil }!.gesicht.insetBy(dx: -60, dy: -60)
        let a = [UInt8](m.bilder[m.grund].dataProvider!.data! as Data), b = [UInt8](e.dataProvider!.data! as Data), z = e.bytesPerRow; var anders = 0
        for y in 0..<e.height { for x in 0..<e.width where !r.contains(CGPoint(x: x, y: y)) { for n in 0..<3 where a[y * z + x * 4 + n] != b[y * z + x * 4 + n] { anders += 1 } } }
        #expect(anders == 0)
    }
    @Test(arguments: [0.15, 0.3, 0.5, 0.7]) func gedreht(_ w: Double) throws {
        let m = try Montage(paar { $0.gier = w }.map(rendere)); try m.waehle(grund: 0); bericht("Drehung \(w)", m)
        schreibeWennGewuenscht(m, "drehung \(w)")
        if w <= 0.15 { #expect(m.personen[1].gewaehlt == 1) }
        if w >= 0.5 { #expect(m.personen[1].gewaehlt == nil) }
    }
    @Test(.enabled(if: neuralEngine, "braucht die Neural Engine")) func hand() throws {
        let m = try Montage(paar { $0.hand = true }.map(rendere)); try m.waehle(grund: 0); bericht("Hand", m); schreibeWennGewuenscht(m, "hand")
        #expect(m.personen.last?.kandidaten.first?.urteil != .gut)
    }
    @Test func anderesLicht() throws {
        let m = try Montage(paar { $0.lichtVon = 0.6 }.map(rendere)); try m.waehle(grund: 0); bericht("Seitenlicht", m); schreibeWennGewuenscht(m, "licht")
        #expect(m.personen[1].kandidaten.first?.urteil != .gut)
    }
    @Test func unscharfeQuelle() throws {
        var b = paar { _ in }.map(rendere); b[1] = unscharf(b[1], 5)
        let m = try Montage(b); try m.waehle(grund: 0); bericht("Unscharf", m); schreibeWennGewuenscht(m, "unscharf")
        #expect(m.personen[1].gewaehlt == nil)
    }
    /// An derselben Stelle steht jemand anderes: darf nie eingesetzt werden
    @Test func falschePerson() throws {
        let g = gruppe(), m = try Montage(paar { let x = $0.x, y = $0.y; $0 = g[0].koepfe[0]; $0.x = x; $0.y = y; $0.offen = 1 }.map(rendere)); try m.waehle(grund: 0); bericht("Falsche Person", m); schreibeWennGewuenscht(m, "falsch")
        #expect(m.personen[1].gewaehlt == nil)
    }
    @Test func niemandHatAugenOffen() throws {
        let m = try Montage(paar { $0.offen = 0 }.map(rendere)); try m.waehle(grund: 0)
        #expect(m.personen[1].zu); #expect(m.personen[1].gewaehlt == nil)
    }
    @Test func grossesFoto() throws {
        let b = paar { _ in }.map { a -> CGImage in var a = a; a.breite = 8064; a.hoehe = 6048; return rendere(a) }, t = Date()
        let m = try Montage(b); try m.waehle(grund: 0); let e = m.ergebnis(); print("48 Megapixel:", String(format: "%.1f s", Date().timeIntervalSince(t))); bericht("Groß", m)
        #expect(e.width == 8064); #expect(m.personen[1].gewaehlt == 1); #expect(try m.nachgemessen(e).allSatisfy { ($0 ?? 0) > 0.5 })
    }
    @Test func speichern() throws {
        let o = FileManager.default.temporaryDirectory.appendingPathComponent("probelauf-\(UUID())"); try FileManager.default.createDirectory(at: o, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: o) }
        let v = o.appendingPathComponent("a.jpg"), z = o.appendingPathComponent("b.jpg"), b = rendere(gruppe()[0]); schreibe(b, v)
        try Datei.schreibe(b, z, wie: v)
        #expect(try Datei.lies(z).width == b.width); #expect(throws: Fehler.self) { try Datei.schreibe(b, z, wie: v) }
        let e = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(z as CFURL, nil)!, 0, nil) as! [CFString: Any]
        #expect((e[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:07:12 12:30:10")
        #expect("\(e[kCGImagePropertyIPTCDictionary] ?? "")".contains("compositeCapture"))
    }

    // MARK: Drehung, Licht, Schärfe

    /// Mittlere Abweichung (0 bis 255) vom Foto, das es hätte sein sollen: derselbe Kopf in derselben Haltung, nur mit offenen Augen.
    /// Zum Vergleich: Ohne Unterschied zwischen den Fotos sind es 1,5.
    private func abweichung(weich: Double = 0, _ aendere: (inout Kopf, inout Aufnahme) -> Void) throws -> Double {
        let g = gruppe(); var a = g[0], k = g[0].koepfe[2]; k.x = 0.5; k.r = 0.2; a.koepfe = [k]; a.breite = 1500; a.hoehe = 1100
        var b = a, w = a; w.koepfe[0].offen = 1; w.saat = 5; k.offen = 1; k.x += 0.004; b.saat = 9; b.licht = 1.05; aendere(&k, &b); b.koepfe = [k]
        let f = [a, w].map { weich > 0 ? unscharf(rendere($0), weich) : rendere($0) }, m = try Montage([f[0], rendere(b)], grund: 0), r = m.personen[0].gesicht.integral
        m.setze(person: 0, foto: 1, teil: .gesicht)
        let e = m.ergebnis().cropping(to: r)!, z = f[1].cropping(to: r)!, n = Int(r.width), h = Int(r.height)
        func werte(_ b: CGImage) -> [UInt8] { var d = [UInt8](repeating: 0, count: n * h * 4); d.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: n, height: h, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(b, in: CGRect(x: 0, y: 0, width: n, height: h)) }; return d }
        let x = werte(e), y = werte(z); return Double(zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(n * h * 3)
    }
    /// Der Kopf ist im anderen Foto zur Seite gedreht oder geneigt. Ohne Ausgleich waren es 9 bis 17.
    @Test(arguments: [(0.1, 0.0, 4.0), (0.2, 0, 6), (-0.2, 0, 6), (0.4, 0, 10), (0, 0.1, 5.5), (0, -0.2, 8), (0, 0.3, 10), (0.2, 0.15, 7.5)]) func kopfdrehung(gier: Double, nicken: Double, hoechstens: Double) throws {
        let d = try abweichung { k, _ in k.gier = gier; k.nicken = nicken }; print("Kopfdrehung", gier, nicken, String(format: "%.2f", d)); #expect(d < hoechstens)
    }
    /// Das Licht kommt von anderswo. Ohne Ausgleich waren es 16 und 22,5.
    @Test(arguments: [(0.1, 9.0), (0.6, 16)]) func seitenlicht(von: Double, hoechstens: Double) throws {
        let d = try abweichung { k, _ in k.lichtVon = von }; print("Licht", von, String(format: "%.2f", d)); #expect(d < hoechstens)
    }
    /// Ein scharfes Gesicht in einem unscharfen Foto und ein verrauschtes in einem sauberen. Ohne Ausgleich waren es 2,9 und 3,4.
    @Test func schaerfeUndRauschen() throws {
        let u = try abweichung(weich: 3) { _, _ in }, v = try abweichung { _, b in b.rauschen = 0.05 }; print("Schärfe", String(format: "%.2f %.2f", u, v))
        #expect(u < 1.8); #expect(v < 2.8)
    }
    /// Nur die Augen oder das ganze Gesicht: Der Mund bleibt oder kommt mit, und zurück geht es auch
    @Test func augenOderGesicht() throws {
        let m = try Montage(paar { $0.lacht = 1 }.map(rendere)); try m.waehle(grund: 0); let p = m.personen[1], r = p.gesicht
        func mund(_ b: CGImage) -> [UInt8] { let c = b.cropping(to: CGRect(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.72, width: r.width * 0.4, height: r.height * 0.15).integral)!, d = [UInt8](c.dataProvider!.data! as Data); return (0..<c.height).flatMap { y in (0..<c.width * 4).map { d[y * c.bytesPerRow + $0] } } }
        let vorher = mund(m.bilder[0])
        m.setze(person: 1, foto: 1, teil: .augen); let a = m.ergebnis(); #expect(m.personen[1].kandidaten[0].teil == .augen && mund(a) == vorher)
        #expect(try m.nachgemessen(a)[1]! > Montage.offenGenug)
        m.setze(person: 1, foto: 1, teil: .gesicht); let g = m.ergebnis(); #expect(m.personen[1].kandidaten[0].teil == .gesicht && mund(g) != vorher)
        m.setze(person: 1, foto: 1); #expect(m.personen[1].kandidaten[0].teil == .gesicht && mund(m.ergebnis()) == mund(g))        // ohne Angabe bleibt es dabei
        m.setze(person: 1, foto: nil); #expect(m.personen[1].gewaehlt == nil && mund(m.ergebnis()) == vorher)
    }

    // MARK: Ein einzelnes Gesicht

    private func anteil(_ r: CGRect, _ b: CGImage) -> CGRect { CGRect(x: r.minX / Double(b.width), y: r.minY / Double(b.height), width: r.width / Double(b.width), height: r.height / Double(b.height)) }
    private func nah(_ a: CGRect, _ b: CGRect) -> Bool { hypot(a.midX - b.midX, a.midY - b.midY) < 0.25 * b.width && a.width > 0.7 * b.width && a.width < 1.4 * b.width }

    @Test func einzelTausch() throws {
        let b = gruppe().map(rendere), g = try findeGesichter(b[0])
        // Rechts sind die Augen zu: Vorschlag mit offenen. Links sind sie offen: Auch dafür gibt es Alternativen.
        let m = try Montage(b, gesicht: anteil(g[2].rahmen, b[0])); bericht("Einzeln rechts", m)
        #expect(m.personen.count == 1 && m.personen[0].kandidaten.count == 2 && m.personen[0].gewaehlt != nil)
        #expect(try findeGesichter(m.ergebnis()).allSatisfy { $0.offen > Montage.offenGenug })
        let l = try Montage(b, gesicht: anteil(g[0].rahmen, b[0]), orte: [1: anteil(try findeGesichter(b[1])[0].rahmen, b[1])]); bericht("Einzeln links", l)
        l.setze(person: 0, foto: 1); #expect(l.personen[0].gewaehlt == 1)
        #expect(try findeGesichter(l.ergebnis())[0].offen < Montage.zu)            // auf Wunsch auch ein Gesicht mit geschlossenen Augen
    }
    /// Zwei Minuten später steht dieselbe Person woanders, daneben jemand anderes
    @Test(.enabled(if: neuralEngine, "braucht die Neural Engine")) func ausAndererSerie() throws {
        let g = gruppe(); var f = g[0]; f.saat = 7; f.koepfe = [g[0].koepfe[0], g[0].koepfe[2]]
        f.koepfe[1].x = 0.24; f.koepfe[1].offen = 1; f.koepfe[0].x = 0.76
        let b = [g[0], f].map(rendere), r = anteil(try findeGesichter(b[0])[2].rahmen, b[0])
        let m = try Montage(b, gesicht: r, fremd: [1]); bericht("Andere Serie", m)
        let k = try #require(m.personen[0].kandidaten.first); #expect(k.gesicht.midX < Double(b[1].width) / 2)
    }

    // MARK: Nur dieselbe Person

    /// Gerechnete Gesichter gleichen sich für das Netz zu sehr. Hier verrät die Haarfarbe, wer es ist.
    private func nachHaar(_ b: CGImage, _ g: Gesicht) -> Wiedererkennen.Merkmal? {
        let r = CGRect(x: g.rahmen.midX - g.breite * 0.1, y: g.rahmen.minY - g.breite * 0.16, width: g.breite * 0.2, height: g.breite * 0.08).integral
        guard let c = b.cropping(to: r) else { return nil }; var d = [UInt8](repeating: 0, count: 4)
        d.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(c, in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let v = SIMD3(Double(d[0]), Double(d[1]), Double(d[2])); return Self.haare.map { let w = $0 * 255; return simd_dot(simd_normalize(v), simd_normalize(w)) }.enumerated().max { $0.1 < $1.1 }.map { n, _ in (0..<3).map { $0 == n ? 1 : 0 } }
    }
    private static let haare = [SIMD3(0.8, 0.1, 0.1), SIMD3(0.1, 0.7, 0.1), SIMD3(0.1, 0.15, 0.8)]
    private func bunt() -> Aufnahme { var a = gruppe()[0]; for i in 0..<3 { a.koepfe[i].haar = Self.haare[i]; a.koepfe[i].offen = 1 }; return a }

    /// In der Serie haben zwei die Plätze getauscht: Es zählt das Gesicht, nicht der Platz
    @Test func platzGetauscht() throws {
        let a = bunt(); var b = a; b.saat = 9; b.koepfe[0].haar = a.koepfe[1].haar; b.koepfe[1].haar = a.koepfe[0].haar
        let f = [a, b].map(rendere), m = try Montage(f, grund: 0, merkmal: nachHaar), g = try findeGesichter(f[1])
        #expect(m.personen.map { $0.kandidaten.count }.last == 1)
        for (i, j) in [(0, 1), (1, 0)] { for k in m.personen[i].kandidaten { #expect(abs(k.gesicht.midX - g[j].rahmen.midX) < 2, "Person \(i + 1)") } }
    }
    /// Steht am selben Platz oder in der anderen Serie nur jemand anderes, wird niemand vorgeschlagen
    @Test(arguments: [false, true]) func niemandAnderes(fremd: Bool) throws {
        let a = bunt(); var b = a; b.saat = 9; b.koepfe[2].haar = a.koepfe[0].haar; b.koepfe[0].haar = a.koepfe[1].haar
        let f = [a, b].map(rendere), r = anteil(try findeGesichter(f[0])[2].rahmen, f[0])
        let m = try Montage(f, gesicht: r, fremd: fremd ? [1] : [], merkmal: nachHaar); #expect(m.personen[0].kandidaten.isEmpty && m.personen[0].gewaehlt == nil)
        #expect(try Montage(f, grund: 0, merkmal: nachHaar).personen[2].kandidaten.isEmpty)
        // Hat der Mensch die Stelle selbst gezeigt, gilt sie
        #expect(try Montage(f, gesicht: r, orte: [1: r], fremd: fremd ? [1] : [], merkmal: nachHaar).personen[0].kandidaten.count == 1)
    }
    @Test func zuordnung() {
        typealias W = Wiedererkennen
        func v(_ x: Float, _ y: Float) -> W.Merkmal { [x, y, max(0, 1 - x * x - y * y).squareRoot()] }
        func ordne(_ a: [W.Merkmal?], _ b: [W.Merkmal?], _ platz: [Int?]) -> [Int?] { W.ordne(a, b, platz: platz).map { $0?.stelle } }
        let a = v(1, 0), b = v(0, 1)
        #expect(ordne([a, b], [b, a], [0, 1]) == [1, 0] && ordne([a, b], [b], [0, nil]) == [nil, 0])
        // Halb ähnlich reicht nur am erwarteten Platz und gilt als unsicher
        let halb = v(0.4, 0); #expect(ordne([a], [halb], [nil]) == [nil] && ordne([a], [halb], [0]) == [0] && W.ordne([a], [halb], platz: [0])[0]?.sicher == false && ordne([a], [v(0.3, 0)], [0]) == [nil])
        // Geschwister: Das Gesicht gleicht dem anderen deutlich mehr, auch wenn der schon ein Gesicht hat
        #expect(ordne([a, b], [v(0.5, 0.8), b], [0, 1]) == [nil, 1])
        // Ohne Vergleich zählt nur der Platz
        #expect(ordne([nil, b], [a, nil], [0, nil]) == [0, nil] && W.ordne([nil], [a], platz: [0])[0]?.sicher == false && ordne([], [a], []) == [])
    }
    /// Das Netz liegt bei, und eine andere Mimik, Lage oder Größe ändert wenig
    @Test func netzErkenntWieder() throws {
        let b = gruppe().map(rendere), g = try b.map { try findeGesichter($0) }, x = try #require(Wiedererkennen.merkmal(b[0], g[0][0]))
        #expect(x.count == 128 && abs(Wiedererkennen.gleicht(x, x) - 1) < 1e-4)
        let klein = skaliert(b[0], 0.5), k = try findeGesichter(klein); #expect(Wiedererkennen.gleicht(x, try #require(Wiedererkennen.merkmal(klein, k[0]))) > 0.8)
        for f in 1..<3 { #expect(Wiedererkennen.gleicht(x, try #require(Wiedererkennen.merkmal(b[f], g[f][0]))) > 0.7) }
        var winzig = g[0][0]; winzig.rahmen.size.width = 20; #expect(Wiedererkennen.merkmal(b[0], winzig) == nil)
    }
    /// Beim Sichern wird genau das Gewählte eingesetzt und nichts anderes
    @Test func genauDiese() throws {
        let b = gruppe().map(rendere), g = try b.map { try findeGesichter($0) }, o = anteil(g[0][2].rahmen, b[0]), q = anteil(g[1][2].rahmen, b[1])
        let m = try Montage(b, tausche: [(o, 1, q)]); #expect(m.personen.map { $0.kandidaten.count } == [0, 0, 1] && m.personen[2].gewaehlt == 1)
        #expect(try findeGesichter(m.ergebnis()).allSatisfy { $0.offen > Montage.offenGenug })
        #expect(try Montage(b, tausche: [(CGRect(x: 0.01, y: 0.9, width: 0.02, height: 0.02), 1, q)]).personen.allSatisfy(\.kandidaten.isEmpty))
    }

    @Test func wiederfinden() throws {
        let b = gruppe().map(rendere), g = try b.map { try findeGesichter($0) }, t = Date()
        for i in 0..<3 { for f in 1..<3 {
            let r = try #require(Suche.wieder(anteil(g[0][i].rahmen, b[0]), von: b[0], in: b[f])); #expect(nah(r, anteil(g[f][i].rahmen, b[f])), "Person \(i + 1), Foto \(f + 1)")
        } }
        print("Wiederfinden: ", String(format: "%.2f s je Foto", Date().timeIntervalSince(t) / 6))
        // Jemand, der auf dem anderen Foto fehlt
        var o = gruppe()[1]; o.koepfe.removeFirst()
        #expect(Suche.wieder(anteil(g[0][0].rahmen, b[0]), von: b[0], in: rendere(o)) == nil)
        // Etwas, das kein Gesicht ist, hier der Pullover, lässt sich trotzdem verfolgen oder ehrlich nicht finden
        let k = anteil(g[0][1].rahmen, b[0]).offsetBy(dx: 0, dy: 0.3)
        if let w = Suche.wieder(k, von: b[0], in: b[1]) { #expect(abs(w.midX - k.midX) < 0.06 && abs(w.midY - k.midY) < 0.08) }
    }
    @Test func anDerKlickstelle() throws {
        var a = gruppe()[0]; a.koepfe = [a.koepfe[0], a.koepfe[1]]; a.koepfe[1].r = 0.03; a.koepfe[1].x = 0.8     // ein kleiner Kopf im Hintergrund
        let b = rendere(a), (r, da) = Suche.gesicht(an: CGPoint(x: 0.8, y: 0.4), in: b, breite: 0.1)
        #expect(da && r.width < 0.05 && abs(r.midX - 0.8) < 0.02, "\(r)")
        let (q, n) = Suche.gesicht(an: CGPoint(x: 0.99, y: 0.02), in: b, breite: 0.1); #expect(!n && q.maxX <= 1.0001 && q.minY >= 0 && abs(q.width - 0.1) < 0.001)
    }

    // MARK: Erkennung

    /// Viele kleine Köpfe: Mit dem zweiten Blick in die vergrößerten Viertel kommen mehr dazu, und jeder sitzt auf einem Kopf
    @Test func kleineGesichter() throws {
        let k0 = gruppe()[0].koepfe; var a = Aufnahme(), alt = 0, neu = 0, koepfe = 0; a.saat = 3
        for (n, r) in [0.022, 0.018, 0.015].enumerated() {
            a.koepfe = (0..<12).map { i in var k = k0[i % 3]; k.r = r; k.offen = 1; k.x = 0.1 + Double(i % 6) * 0.16 + Double(n) * 0.007; k.y = i < 6 ? 0.28 : 0.7; return k }
            let b = rendere(a), h = VNImageRequestHandler(cgImage: b), q = VNDetectFaceRectanglesRequest(); try h.perform([q])
            let g = try Gesichtsfinder.suche(b); alt += q.results?.count ?? 0; neu += g.count; koepfe += 12
            for f in g { #expect(a.koepfe.contains { abs($0.x - f.boundingBox.midX) < 0.02 && abs(1 - $0.y - f.boundingBox.midY) < 0.04 }) }
            for (i, f) in g.enumerated() { #expect(!g.dropFirst(i + 1).contains { $0.boundingBox.intersects(f.boundingBox) }) }        // keines doppelt
        }
        print("Kleine Köpfe:", koepfe, "vorher", alt, "jetzt", neu); #expect(neu > alt)
    }
    @Test func ohneGesichter() throws { var a = Aufnahme(); a.koepfe = []; #expect(try Gesichtsfinder.suche(rendere(a)).isEmpty && findeGesichter(rendere(a)).isEmpty) }
    @Test func schmaleAugenSindNichtZu() {
        #expect(augenOffen([], zu: nil) == nil && augenOffen([0.3, 0.3], zu: nil) == 1 && augenOffen([0.1, 0.1], zu: nil) == 0)
        #expect(augenOffen([0.16, 0.16], zu: false)! >= Montage.zu && augenOffen([0.16, 0.16], zu: nil)! < Montage.zu)       // schmal, aber offen
        #expect(augenOffen([0.11, 0.12], zu: false)! < Montage.zu && augenOffen([0.2, 0.2], zu: true)! < Montage.zu)          // wirklich zu
        #expect(augenOffen([0.3, 0.3], zu: true) == 1)                                                                          // weit offen schlägt Core Image
    }
}
private func schreibeWennGewuenscht(_ m: Montage, _ n: String) {
    guard let o = ProcessInfo.processInfo.environment["PROBE_BILDER"] else { return }
    if let k = m.personen.last?.kandidaten.first { m.setze(person: m.personen.count - 1, foto: k.foto) }     // auch Abgelehntes zeigen
    schreibe(m.ergebnis(), URL(fileURLWithPath: o).appendingPathComponent(n + ".jpg"))
}
