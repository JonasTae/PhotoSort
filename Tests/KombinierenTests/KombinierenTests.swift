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
    for p in m.personen { for k in p.kandidaten { print(name, "Person", p.id + 1, String(format: "%.2f", p.offen), "Foto", k.foto + 1, String(format: "offen %.2f naht %.4f spitze %.4f passung %.4f fleck %.3f umfeld %.3f schaerfe %.2f", k.offen, k.naht, k.spitze, k.passung, k.fleck, k.umfeld, k.schaerfe), k.nurAugen ? "Augen" : "Gesicht", k.urteil.text, p.gewaehlt == k.foto ? "<- gewählt" : "") } }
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
        let k = try #require(m.personen[0].kandidaten.first); #expect(k.gesicht.midX < Double(b[1].width) / 2 && k.urteil == .pruefen)
        // Ist die Person dort gar nicht, steht höchstens jemand Fragliches zur Auswahl, und nichts ist vorgewählt
        f.koepfe = [g[0].koepfe[0], g[0].koepfe[1]]; f.koepfe[0].x = 0.76; f.koepfe[1].x = 0.3
        let x = try Montage([b[0], rendere(f)], gesicht: r, fremd: [1]); #expect(x.personen[0].kandidaten.allSatisfy(\.fraglich) && x.personen[0].gewaehlt == nil)
        if let k = x.personen[0].kandidaten.first { x.setze(person: 0, foto: k.foto); #expect(x.personen[0].gewaehlt == 1) }       // der Mensch darf trotzdem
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
