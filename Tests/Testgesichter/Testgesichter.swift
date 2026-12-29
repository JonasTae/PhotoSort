import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

/// Gerechnete Gesichter mit Licht und Schatten. Flache Zeichnungen erkennt Apples Bilderkennung nicht, diese schon.
public struct Kopf: Sendable {
    public var x = 0.5, y = 0.42, r = 0.16          // Mitte und halbe Kopfhöhe, bezogen auf Bildbreite, -höhe und kurze Seite
    public var offen = 1.0                          // Augen: 0 zu, 1 offen
    public var lacht = 0.5, gier = 0.0, neigung = 0.0, nicken = 0.0
    public var haut = SIMD3(0.86, 0.66, 0.54), haar = SIMD3(0.20, 0.13, 0.09), kleid = SIMD3(0.25, 0.4, 0.55), iris = SIMD3(0.28, 0.2, 0.12)
    public var breit = 0.74
    public var lichtVon = -0.45                     // Hauptlicht: links negativ, rechts positiv
    public var hand = false                         // etwas Hautfarbenes vor Wange und Mund
    public init() {}
}
public struct Aufnahme: Sendable {
    public var breite = 2400, hoehe = 1600, koepfe: [Kopf] = []
    public var licht = 1.0, warm = 0.0               // Belichtung und Farbstich
    public var dx = 0.0, dy = 0.0, zoom = 1.0        // Kamerabewegung in Anteilen der Bildbreite
    public var rauschen = 0.012, saat: UInt64 = 1
    public init() {}
}

private func g(_ x: Double, _ y: Double, _ sx: Double, _ sy: Double) -> Double { exp(-(x * x) / (sx * sx) - (y * y) / (sy * sy)) }
private func stufe(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
private func hash(_ x: Int, _ y: Int, _ s: UInt64) -> Double {
    var h = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F ^ s &* 0x165667B19E3779F9
    h ^= h >> 31; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 29; h = h &* 0x94D049BB133111EB; h ^= h >> 32
    return Double(h >> 11) / Double(UInt64(1) << 53)
}
private func wolke(_ x: Double, _ y: Double, _ s: UInt64) -> Double {
    let i = Int(floor(x)), j = Int(floor(y)), u = stufe(0, 1, x - floor(x)), v = stufe(0, 1, y - floor(y))
    return (hash(i, j, s) * (1 - u) + hash(i + 1, j, s) * u) * (1 - v) + (hash(i, j + 1, s) * (1 - u) + hash(i + 1, j + 1, s) * u) * v
}

/// Höhe der Gesichtsfläche. x nach rechts, y nach oben, Kopfhöhe von -1 bis 1.
private func hoehe(_ x: Double, _ y: Double, _ k: Kopf) -> Double {
    let b = k.breit * (y < 0 ? 1 - 0.24 * y * y : 1), q = 1 - x * x / (b * b) - y * y
    var z = 0.78 * sqrt(max(0, q))
    let a = abs(x)
    z += 0.17 * g(x, y + 0.20, 0.085, 0.13) + 0.10 * g(x, y - 0.02, 0.06, 0.20)            // Nase
    z += 0.055 * g(a - 0.095, y + 0.235, 0.05, 0.05)
    z -= 0.085 * g(a - 0.29, y - 0.09, 0.17, 0.10)                                           // Augenhöhlen
    z += 0.05 * g(a - 0.29, y - 0.09, 0.115, 0.07)                                          // Augapfel
    z += 0.045 * g(a - 0.27, y - 0.24, 0.2, 0.06)                                           // Brauenbogen
    z += (0.03 + 0.03 * k.lacht) * g(a - 0.36, y + 0.2, 0.15, 0.13)                          // Wangen
    z += 0.05 * g(x, y + 0.50, 0.2, 0.07) - 0.03 * g(x, y + 0.64, 0.17, 0.05) + 0.05 * g(x, y + 0.8, 0.16, 0.1)
    return z
}

/// Farbe eines Punkts im Kopf oder nil außerhalb
private func kopffarbe(_ u: Double, _ v: Double, _ k: Kopf) -> (SIMD3<Double>, Double)? {
    // Haare hinter und über dem Gesicht
    let hx = u / (k.breit * 1.19), hy = (v - 0.10) / 1.12, haarrand = hx * hx + hy * hy
    let strich = wolke(atan2(hx, hy + 0.4) * 60, haarrand * 3, 5) * 0.6 + wolke(u * 70, v * 9, 6) * 0.4
    let haar = k.haar * (0.55 + 0.75 * strich) * (0.75 + 0.45 * stufe(-0.6, 0.9, v - 0.3 * u))
    // Blickrichtung: gedrehte Fläche in wenigen Schritten suchen
    let c = cos(k.gier), s = sin(k.gier)
    let cn = cos(k.nicken), sn = sin(k.nicken), v0 = v
    var x = u, v = v
    for _ in 0..<8 { let h = hoehe(x, v, k) - 0.35; x = (u - s * h) / c; v = (v0 - sn * h) / cn }
    let b = k.breit * (v < 0 ? 1 - 0.24 * v * v : 1), rand = x * x / (b * b) + v * v
    let gesicht = 1 - stufe(0.965, 1.0, rand)
    let haardeck = 1 - stufe(1.0, 1.03, haarrand + (v0 < -0.25 ? (-0.25 - v0) * 2.2 : 0))
    if gesicht <= 0 { return haardeck > 0 ? (haar, haardeck) : nil }

    let y = v, e = 0.004
    var n = simd_normalize(SIMD3(-(hoehe(x + e, y, k) - hoehe(x - e, y, k)) / (2 * e), -(hoehe(x, y + e, k) - hoehe(x, y - e, k)) / (2 * e), 1))
    n = simd_normalize(SIMD3(n.x * c + n.z * s, n.y, n.z * c - n.x * s))
    n = simd_normalize(SIMD3(n.x, n.y * cn + n.z * sn, n.z * cn - n.y * sn))
    let kl = simd_normalize(SIMD3(k.lichtVon, 0.6, 0.75)), fl = simd_normalize(SIMD3(0.7, 0.1, 0.6))
    let diffus = 0.36 + 0.62 * max(0, simd_dot(n, kl)) + 0.2 * max(0, simd_dot(n, fl)), glanz = pow(max(0, simd_dot(n, simd_normalize(kl + SIMD3(0, 0, 1)))), 28) * 0.10
    let a = abs(x), seite = x < 0 ? -1.0 : 1.0
    var f = k.haut * (0.965 + 0.07 * wolke(x * 45 + 9, y * 45, 11)) * (0.97 + 0.06 * wolke(x * 9, y * 9 + 4, 12))
    f = simd_mix(f, f * SIMD3(1.04, 0.80, 0.78), SIMD3(repeating: 0.45 * g(a - 0.38, y + 0.2, 0.16, 0.12) + 0.3 * g(x, y + 0.23, 0.1, 0.08)))
    f *= 1 - 0.22 * g(a - 0.21, y - 0.10, 0.09, 0.09) - 0.10 * g(a - 0.29, y + 0.02, 0.13, 0.04)
    f *= 1 - 0.65 * g(a - 0.06, y + 0.285, 0.032, 0.018) - 0.16 * g(x, y + 0.325, 0.12, 0.025)                  // Nasenlöcher
    f *= 1 - 0.14 * g(a - (0.19 + 0.5 * (-0.24 - y)), y + 0.34, 0.03, 0.1) * k.lacht                           // Lachfalte
    // Brauen
    let by = 0.265 - 0.35 * pow(a - 0.30, 2) * 3
    f = simd_mix(f, k.haar * 0.9, SIMD3(repeating: 0.8 * (1 - stufe(0.022, 0.042, abs(y - by))) * stufe(0.12, 0.17, a) * (1 - stufe(0.42, 0.50, a)) * (0.7 + 0.5 * wolke(x * 110, y * 40, 21))))
    // Mund
    let m = 0.22 + 0.075 * k.lacht, t = x / m, ml = -0.50 + 0.075 * k.lacht * (t * t - 0.35)
    if abs(t) < 1.05 {
        let h = max(0, 1 - t * t), oben = 0.052 * sqrt(h) * (1 - 0.25 * g(x, 0, 0.03, 1)), unten = 0.075 * sqrt(h), auf = 0.055 * max(0, k.lacht - 0.3) * h
        let lippe = (1 - stufe(oben + auf - 0.008, oben + auf + 0.008, y - ml)) * stufe(-unten - auf - 0.01, -unten - auf + 0.01, y - ml)
        f = simd_mix(f, SIMD3(0.72, 0.36, 0.34) * (0.6 + 0.5 * k.haut.x), SIMD3(repeating: 0.85 * lippe * stufe(0, 0.12, h)))
        if auf > 0.004 {
            let innen = 1 - stufe(auf * 0.85, auf * 1.1, abs(y - ml)), zahn = stufe(-auf * 0.55, -auf * 0.3, y - ml)
            f = simd_mix(f, simd_mix(SIMD3(0.25, 0.08, 0.08), SIMD3(0.93, 0.9, 0.84), SIMD3(repeating: zahn)), SIMD3(repeating: innen))
        }
        f *= 1 - 0.6 * (1 - stufe(0.004, 0.013, abs(abs(y - ml) - auf))) * stufe(0, 0.05, h + 0.02)
    }
    var farbe = f * diffus + SIMD3(repeating: glanz)
    // Augen
    let ex = (a - 0.29) / 0.125
    if abs(ex) < 1.15 {
        let h = max(0, 1 - ex * ex), ob = 0.09 + 0.062 * pow(h, 0.6) * k.offen - 0.028 * (1 - k.offen) * h, un = 0.09 - 0.036 * pow(h, 0.7) * (0.35 + 0.65 * k.offen) - 0.012 * (1 - k.offen) * h
        if k.offen > 0.05, abs(ex) < 1 {
            let innen = stufe(un - 0.004, un + 0.004, y) * (1 - stufe(ob - 0.004, ob + 0.004, y))
            let d = hypot(x - seite * 0.29, y - 0.098), dunkel = 0.62 + 0.38 * stufe(ob, ob - 0.045, y)
            var auge = SIMD3(0.90, 0.88, 0.86) * dunkel * (0.72 + 0.28 * h)
            auge = simd_mix(auge, k.iris * (0.8 + 0.7 * stufe(0.02, 0.05, d)), SIMD3(repeating: 1 - stufe(0.050, 0.056, d)))
            auge = simd_mix(auge, SIMD3(repeating: 0.03), SIMD3(repeating: 1 - stufe(0.021, 0.026, d)))
            auge = simd_mix(auge, SIMD3(repeating: 1), SIMD3(repeating: 1 - stufe(0.008, 0.013, hypot(x - seite * 0.29 + 0.018, y - 0.118))))
            farbe = simd_mix(farbe, auge * 0.98, SIMD3(repeating: innen))
        }
        let linie = k.offen > 0.05 ? ob : un, wimper = (1 - stufe(0.006, 0.016, abs(y - linie))) * (1 - stufe(0.95, 1.1, abs(ex)))
        farbe = simd_mix(farbe, SIMD3(0.09, 0.06, 0.05), SIMD3(repeating: 0.85 * wimper))
        let falte = (1 - stufe(0.004, 0.013, abs(y - (ob + 0.032 + 0.02 * (1 - k.offen))))) * (1 - stufe(0.7, 1.05, abs(ex)))
        farbe *= 1 - 0.28 * falte
        if k.offen > 0.05 { farbe *= 1 - 0.18 * (1 - stufe(0.004, 0.012, abs(y - un))) * (1 - stufe(0.8, 1.05, abs(ex))) }
    }
    // Haaransatz
    let ansatz = stufe(0.60, 0.70, y + 0.35 * a * a + 0.05 * wolke(x * 25, 1, 31)) 
    farbe = simd_mix(farbe, haar, SIMD3(repeating: ansatz))
    if gesicht < 1 { return haardeck > 0 ? (simd_mix(haar, farbe, SIMD3(repeating: gesicht)), max(gesicht, haardeck)) : (farbe, gesicht) }
    return (farbe, 1)
}

public func rendere(_ f: Aufnahme) -> CGImage {
    let W = f.breite, H = f.hoehe, kurz = Double(min(W, H))
    var px = [UInt8](repeating: 255, count: W * H * 4)
    px.withUnsafeMutableBufferPointer { zeiger in
        nonisolated(unsafe) let p = zeiger
        DispatchQueue.concurrentPerform(iterations: H) { j in
            for i in 0..<W {
                var summe = SIMD3<Double>(repeating: 0)
                for q in 0..<2 {
                    // Weltkoordinaten: Kamera bewegt sich, Leute und Hintergrund bleiben stehen
                    let sx = (Double(i) + 0.25 + 0.5 * Double(q)) / Double(W), sy = (Double(j) + 0.25 + 0.5 * Double(q)) / Double(H)
                    let wx = (sx - 0.5) / f.zoom + 0.5 + f.dx, wy = (sy - 0.5) / f.zoom + 0.5 + f.dy
                    // Hintergrund: unscharfe Wand mit Büschen und Struktur
                    let tief = wolke(wx * 9, wy * 7, 41) * 0.6 + wolke(wx * 23, wy * 19, 42) * 0.3 + wolke(wx * 90, wy * 70, 43) * 0.1
                    var c = simd_mix(SIMD3(0.42, 0.53, 0.40), SIMD3(0.78, 0.82, 0.76), SIMD3(repeating: tief)) * (1.05 - 0.35 * wy)
                    for k in f.koepfe {
                        let r = k.r * kurz, rx = (wx - k.x) * Double(W) / r, ry = (k.y - wy) * Double(H) / r
                        if ry < -0.5, abs(rx) < 2.2 {                         // Hals und Schultern
                            let hals = (1 - stufe(0.33, 0.36, abs(rx))) * (1 - stufe(-0.7, -0.5, ry)), schulter = 1 - stufe(0, 0.03, ry + 1.22 + 0.32 * pow(abs(rx) / 1.2, 3))
                            c = simd_mix(c, k.haut * (0.62 + 0.12 * (1 - rx * rx * 4)), SIMD3(repeating: hals))
                            c = simd_mix(c, k.kleid * (0.75 + 0.25 * wolke(rx * 8, ry * 8, 51) - 0.12 * rx * rx * 0.4), SIMD3(repeating: schulter * (1 - stufe(1.62, 1.68, abs(rx)))))
                        }
                        let cn = cos(k.neigung), sn = sin(k.neigung), u = rx * cn - ry * sn, v = rx * sn + ry * cn
                        if abs(u) < 1.1, abs(v) < 1.3, let (kf, a) = kopffarbe(u, v, k) { c = simd_mix(c, kf, SIMD3(repeating: a)) }
                        if k.hand { let d = hypot((u - 0.42) / 0.34, (v + 0.35) / 0.5); c = simd_mix(c, k.haut * (1.02 - 0.35 * d), SIMD3(repeating: 1 - stufe(0.95, 1, d))) }
                    }
                    summe += c * 0.5
                }
                summe *= SIMD3(1 + f.warm, 1, 1 - f.warm) * f.licht
                let r = (hash(i, j, f.saat) + hash(i, j, f.saat &+ 99) - 1) * f.rauschen
                let o = (j * W + i) * 4
                for q in 0..<3 { p[o + q] = UInt8(max(0, min(255, (summe[q] + r) * 255 + 0.5))) }
            }
        }
    }
    return px.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! }
}

public func schreibe(_ b: CGImage, _ url: URL, zeit: String = "2026:07:12 12:30:10") {
    let z = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(z, b, [kCGImageDestinationLossyCompressionQuality: 0.93, kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: zeit]] as CFDictionary)
    _ = CGImageDestinationFinalize(z)
}

/// Drei Leute, drei Aufnahmen: Auf keiner haben alle die Augen offen, zusammen aber schon.
public func gruppe() -> [Aufnahme] {
    var a = Kopf(), b = Kopf(), c = Kopf()
    a.x = 0.22; a.y = 0.44
    b.x = 0.50; b.y = 0.40; b.haut = SIMD3(0.55, 0.37, 0.27); b.haar = SIMD3(0.08, 0.06, 0.05); b.kleid = SIMD3(0.7, 0.35, 0.25); b.breit = 0.70
    c.x = 0.78; c.y = 0.45; c.haut = SIMD3(0.90, 0.73, 0.63); c.haar = SIMD3(0.55, 0.38, 0.2); c.kleid = SIMD3(0.75, 0.65, 0.35); c.iris = SIMD3(0.3, 0.45, 0.55); c.breit = 0.78
    let offen: [[Double]] = [[1, 1, 0], [0, 1, 1], [1, 0, 1]], lacht = [[0.7, 0.4, 0.6], [0.5, 0.7, 0.8], [0.9, 0.5, 0.5]]
    let bewegt: [[(Double, Double, Double, Double)]] = [      // x, y, gier, neigung
        [(0, 0, 0, 0), (0, 0, 0, 0), (0, 0, 0, 0)],
        [(0.004, 0.003, 0.05, 0.03), (-0.005, 0.002, -0.04, -0.02), (0.006, -0.004, 0.06, 0.04)],
        [(-0.005, 0, -0.06, -0.03), (0.004, 0.004, 0.05, 0.03), (-0.004, 0.003, -0.05, -0.03)]]
    return (0..<3).map { s in
        var f = Aufnahme(); f.saat = UInt64(s + 1)
        f.koepfe = [a, b, c].enumerated().map { i, k in var k = k; let m = bewegt[s][i]; k.x += m.0; k.y += m.1; k.gier = m.2; k.neigung = m.3; k.offen = offen[s][i]; k.lacht = lacht[s][i]; return k }
        (f.licht, f.warm, f.dx, f.dy, f.zoom) = [(1, 0, 0, 0, 1), (1.09, 0.025, 0.012, -0.006, 1.01), (0.92, -0.02, -0.009, 0.007, 0.99)][s]
        return f
    }
}
