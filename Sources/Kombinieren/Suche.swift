import CoreGraphics
import Foundation
import Vision
import simd

/// Von Hand gezeigte Gesichter: an der Klickstelle erkennen und in anderen Aufnahmen wiederfinden.
/// Alle Orte im Verhältnis zur Bildgröße, von oben links.
public enum Suche {
    /// Das Gesicht an dieser Stelle. Übersieht Vision es auch aus der Nähe, kommt ein Rahmen in der Größe `breite` um den Punkt.
    public static func gesicht(an o: CGPoint, in b: CGImage, breite: Double) -> (ort: CGRect, erkannt: Bool) {
        let W = Double(b.width), H = Double(b.height), p = CGPoint(x: o.x * W, y: o.y * H), ganz = CGRect(x: 0, y: 0, width: W, height: H)
        for teil in [0.18, 0.35, 0.7] {
            let s = min(W, H) * teil, aus = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s).intersection(ganz).integral
            guard aus.width > 16, aus.height > 16, let c = b.cropping(to: aus) else { continue }
            let r = VNDetectFaceRectanglesRequest(); try? VNImageRequestHandler(cgImage: skaliert(c, min(6, 900 / max(aus.width, aus.height)))).perform([r])
            let g = (r.results ?? []).map { CGRect(x: aus.minX + $0.boundingBox.minX * aus.width, y: aus.minY + (1 - $0.boundingBox.maxY) * aus.height, width: $0.boundingBox.width * aus.width, height: $0.boundingBox.height * aus.height) }
                .filter { $0.insetBy(dx: -0.2 * $0.width, dy: -0.2 * $0.height).contains(p) }
            // Am Rand des Ausschnitts wäre das Gesicht angeschnitten, dann hilft der größere
            if let f = g.min(by: { hypot($0.midX - p.x, $0.midY - p.y) < hypot($1.midX - p.x, $1.midY - p.y) }), teil == 0.7 || aus.insetBy(dx: 2, dy: 2).contains(f) || aus == ganz { return (norm(f, W, H), true) }
        }
        let s = breite * W
        return (norm(CGRect(x: max(0, min(W - s, p.x - s / 2)), y: max(0, min(H - s, p.y - s / 2)), width: s, height: s), W, H), false)
    }

    /// Sucht den Ausschnitt `r` aus `a` in `b`: verkleinerte Graubilder, verglichen unabhängig von Belichtung und Kontrast.
    public static func wieder(_ r: CGRect, von a: CGImage, in b: CGImage) -> CGRect? {
        let W = Double(a.width), H = Double(a.height), BW = Double(b.width), BH = Double(b.height), feld = CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H)
        // Etwas Haar und Schulter gehören dazu, sonst gleichen sich zu viele Stellen
        let n = 30, um = max(feld.width, feld.height) * 1.6, sa = Double(n) / um, A = Grau(a, sa)
        let ax = Int((feld.midX * sa - Double(n) / 2).rounded()), ay = Int((feld.midY * sa - Double(n) / 2).rounded())
        guard let m = A.muster(ax, ay, n) else { return nil }
        var beste = (wert: -1.0, x: 0.0, y: 0.0, zoom: 1.0)
        for zoom in [1, 0.9, 1.11, 0.8, 1.25] {
            // Gleich große Fotos: dieselbe Stelle. Sonst zählt das Verhältnis zur Bildbreite.
            let s = sa * W / BW / zoom, B = Grau(b, s), ex = r.midX * Double(B.w), ey = r.midY * Double(B.h), weit = 4.5 * r.width * W * sa
            let x0 = max(-n / 4, Int(ex - weit) - n / 2), x1 = min(B.w - n + n / 4, Int(ex + weit) - n / 2), y0 = max(-n / 4, Int(ey - weit) - n / 2), y1 = min(B.h - n + n / 4, Int(ey + weit) - n / 2)
            guard x1 > x0, y1 > y0 else { continue }
            var zeilen = [(Double, Int)](repeating: (-1, 0), count: y1 - y0 + 1)
            zeilen.withUnsafeMutableBufferPointer { z in
                nonisolated(unsafe) let z = z
                DispatchQueue.concurrentPerform(iterations: y1 - y0 + 1) { j in
                    for x in x0...x1 {
                        // Weiter weg muss es besser passen
                        let d = hypot(Double(x) + Double(n) / 2 - ex, Double(y0 + j) + Double(n) / 2 - ey) / weit, v = B.gleicht(m, x, y0 + j, n) - 0.08 * d - 0.02 * abs(log(zoom)) / 0.1
                        if v > z[j].0 { z[j] = (v, x) }
                    }
                }
            }
            for (j, z) in zeilen.enumerated() where z.0 > beste.wert { beste = (z.0, (Double(z.1) + Double(n) / 2) / Double(B.w), (Double(y0 + j) + Double(n) / 2) / Double(B.h), zoom) }
        }
        guard beste.wert > 0.45 else { return nil }
        let w = r.width * beste.zoom, h = r.height * beste.zoom * (H / W) * (BW / BH), hier = CGRect(x: beste.x - w / 2, y: beste.y - h / 2, width: w, height: h)
        // Erkennt Vision dort ein Gesicht, sitzt der Rahmen genau
        let px = CGRect(x: hier.minX * BW, y: hier.minY * BH, width: hier.width * BW, height: hier.height * BH)
        if let g = try? findeGesicht(b, bei: px, erzwungen: false) {
            // Gehört es nach der Aufstellung schon zu jemand anderem, fehlt die gesuchte Person hier
            if let vorn = try? findeGesichter(a, alle: true), let hinten = try? findeGesichter(b, alle: true) {
                for (i, j) in ordneZu(vorn, hinten).enumerated() { if let j, simd_distance(hinten[j].mitte, g.mitte) < 0.4 * g.breite, simd_distance(vorn[i].mitte, P(feld.midX, feld.midY)) > 0.5 * feld.width { return nil } }
            }
            // Sieht es klar nach jemand anderem aus, ist sie es nicht
            if let v = try? findeGesicht(a, bei: feld, erzwungen: false), let x = Wiedererkennen.merkmal(a, v), let y = Wiedererkennen.merkmal(b, g), Wiedererkennen.gleicht(x, y) < 0.25 { return nil }
            return norm(g.rahmen, BW, BH)
        }
        return beste.wert > 0.6 ? hier.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) : nil
    }
    private static func norm(_ r: CGRect, _ W: Double, _ H: Double) -> CGRect { CGRect(x: r.minX / W, y: r.minY / H, width: r.width / W, height: r.height / H) }
}

private struct Grau: @unchecked Sendable {
    let w: Int, h: Int; private var px: [Float]
    init(_ b: CGImage, _ s: Double) {
        w = max(1, Int((Double(b.width) * s).rounded())); h = max(1, Int((Double(b.height) * s).rounded()))
        var d = [UInt8](repeating: 0, count: w * h); let (w, h) = (w, h)
        d.withUnsafeMutableBytes { z in
            guard let c = CGContext(data: z.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.interpolationQuality = .high; c.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        px = d.map { Float($0) / 255 }
    }
    @inline(__always) private func bei(_ x: Int, _ y: Int) -> Float { px[max(0, min(h - 1, y)) * w + max(0, min(w - 1, x))] }
    /// Ausschnitt ohne Mittelwert, auf Länge 1. Eine einfarbige Fläche taugt nicht zum Suchen.
    func muster(_ x: Int, _ y: Int, _ n: Int) -> [Float]? {
        var m = [Float](); m.reserveCapacity(n * n); for j in 0..<n { for i in 0..<n { m.append(bei(x + i, y + j)) } }
        let mittel = m.reduce(0, +) / Float(m.count); m = m.map { $0 - mittel }
        let l = m.reduce(0) { $0 + $1 * $1 }.squareRoot(); return l < 0.02 * Float(n) ? nil : m.map { $0 / l }
    }
    /// 1 gleich, 0 ohne Zusammenhang
    @inline(__always) func gleicht(_ m: [Float], _ x: Int, _ y: Int, _ n: Int) -> Double {
        var s: Float = 0, q: Float = 0, k: Float = 0, o = 0
        for j in 0..<n { for i in 0..<n { let v = bei(x + i, y + j); s += v; q += v * v; k += v * m[o]; o += 1 } }
        let l = (q - s * s / Float(n * n)); return l < 1e-4 ? 0 : Double(k / l.squareRoot())
    }
}
