import Foundation
import simd

/// Abbildung vom Grundfoto ins andere Foto: s = A · (p - um) + nach + weg · Tiefe(p).
/// Der letzte Teil gleicht aus, dass der Kopf dort zur Seite gedreht oder geneigt ist: Was weiter vorn liegt, verschiebt sich mehr.
struct Lage: Sendable {
    var a = simd_double2x2(1), um = P.zero, nach = P.zero, weg = P.zero, tiefe = Tiefe()
    @inline(__always) func callAsFunction(_ p: P) -> P { let s = a * (p - um) + nach; return weg == .zero ? s : s + weg * tiefe(p) }
    /// Vom anderen Foto zurück ins Grundfoto, die Tiefe in wenigen Schritten gesucht
    func zurueck(_ s: P) -> P {
        let i = a.inverse; var p = i * (s - nach) + um
        if weg != .zero { for _ in 0..<8 { p = i * (s - nach - weg * tiefe(p)) + um } }
        return p
    }
}
/// Wie weit vorn eine Stelle im Gesicht liegt: allgemeine Kopfform mit Nase, 0 am Rand, 1 in der Mitte
struct Tiefe: Sendable {
    var mitte = P.zero, quer = P(1, 0), breite = 1.0, nase = P.zero
    @inline(__always) func callAsFunction(_ p: P) -> Double {
        let hoch = P(-quer.y, quer.x), d = (p - mitte) / breite, e = (p - nase) / breite, u = simd_dot(d, quer), v = simd_dot(d, hoch), x = simd_dot(e, quer), y = simd_dot(e, hoch)
        return max(0, 1 - u * u / 0.36 - v * v / 0.64).squareRoot() + 0.22 * exp(-x * x / 0.006 - y * y / 0.012)
    }
}
/// Was aus dem anderen Foto kommt
public enum Teil: Sendable { case gesicht, augen }

/// Was beim Einsetzen herauskam
struct Einsatz: Sendable {
    var flicken: @Sendable () -> Feld       // fertige Farben, Deckkraft im vierten Wert. Gerechnet wird erst, wenn das Gesicht gewählt ist.
    var naht: Double             // mittlere sichtbare Abweichung entlang der Naht, 0 bis 1
    var spitze: Double           // die schlechteste Stelle (95 %)
    var passung: Double          // Abweichung im ganzen Gesicht ohne Augen und Mund
    var fleck: Double            // das schlechteste Zehntel des Gesichts, schlägt etwa bei einer Hand an
    var umfeld: Double           // Haare ringsum: Ist es dieselbe Person?
    var teil: Teil
    var schaerfe: Double         // eingesetztes Gesicht im Verhältnis zum Grundfoto
}

private func loese(_ m: [[Double]], _ r: [Double]) -> [Double]? {
    let n = r.count; var a = m, b = r
    for i in 0..<n {
        let p = (i..<n).max { abs(a[$0][i]) < abs(a[$1][i]) }!
        guard abs(a[p][i]) > 1e-12 else { return nil }
        a.swapAt(i, p); b.swapAt(i, p)
        for j in i + 1..<n { let f = a[j][i] / a[i][i]; if f != 0 { for k in i..<n { a[j][k] -= f * a[i][k] }; b[j] -= f * b[i] } }
    }
    var x = [Double](repeating: 0, count: n)
    for i in stride(from: n - 1, through: 0, by: -1) { x[i] = (b[i] - (i + 1..<n).reduce(0) { $0 + a[i][$1] * x[$1] }) / a[i][i] }
    return x
}

private func huelle(_ p: [P]) -> [P] {
    let s = p.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }; guard s.count > 2 else { return s }
    func kreuz(_ o: P, _ a: P, _ b: P) -> Double { let u = a - o, v = b - o; return u.x * v.y - u.y * v.x }
    func zug(_ s: [P]) -> [P] { var h: [P] = []; for q in s { while h.count > 1, kreuz(h[h.count - 2], h[h.count - 1], q) <= 0 { h.removeLast() }; h.append(q) }; return h.dropLast() }
    return zug(s) + zug(s.reversed())
}
/// Abstand vom Punkt c zum Rand der Hülle in Richtung w
private func strahl(_ h: [P], _ c: P, _ w: Double) -> Double {
    let d = P(cos(w), sin(w)); var r = 0.0
    for i in h.indices {
        let a = h[i] - c, e = h[(i + 1) % h.count] - h[i], n = d.x * e.y - d.y * e.x
        guard abs(n) > 1e-9 else { continue }
        let t = (a.x * e.y - a.y * e.x) / n, u = (a.x * d.y - a.y * d.x) / n
        if u >= -1e-9, u <= 1 + 1e-9, t > r { r = t }
    }
    return r
}
private func weich(_ x: Double) -> Double { let t = max(0, min(1, x)); return t * t * (3 - 2 * t) }

/// Setzt das Gesicht `q` aus `quelle` an die Stelle von `g` in `grund`.
struct Einsetzer {
    let grund: Pixel, g: Gesicht, quelle: Pixel, q: Gesicht
    private let augenfelder: [(m: P, r: P)], mundfeld: (m: P, r: P)       // Mitte und halbe Größe, einmal gerechnet
    init(grund: Pixel, g: Gesicht, quelle: Pixel, q: Gesicht) {
        (self.grund, self.g, self.quelle, self.q) = (grund, g, quelle, q)
        augenfelder = g.augen.compactMap { a in let e = winkel(a); guard e.count == 2 else { return nil }; let l = simd_distance(e[0], e[1]); return ((e[0] + e[1]) / 2, P(l * 0.8, l * 0.55)) }
        let b = g.mund.map(\.x).max()! - g.mund.map(\.x).min()!; mundfeld = (schwerpunkt(g.mund), P(b * 0.75, b * 0.5))
    }
    private var bereich: CGRect { g.rahmen.insetBy(dx: -0.45 * g.breite, dy: -0.45 * g.rahmen.height) }
    private var quellbereich: CGRect { q.rahmen.insetBy(dx: -0.7 * q.breite, dy: -0.7 * q.rahmen.height) }

    // MARK: 1. Ausrichten

    /// Erste Lage aus Punkten, die beim Blinzeln und Lachen bleiben, wo sie sind
    private func grob() -> Lage? {
        var paare: [(P, P, Double)] = []
        for (x, y) in zip(g.augen, q.augen) { for (a, b) in zip(winkel(x), winkel(y)) { paare.append((a, b, 3)) } }
        if g.nase.count == q.nase.count { for (a, b) in zip(g.nase, q.nase) { paare.append((a, b, 1)) } }
        if g.kontur.count == q.kontur.count { for (a, b) in zip(g.kontur, q.kontur) { paare.append((a, b, 0.3)) } }
        let s = paare.reduce(0) { $0 + $1.2 }; guard paare.count > 3 else { return nil }
        let ma = paare.reduce(P.zero) { $0 + $1.0 * $1.2 } / s, mb = paare.reduce(P.zero) { $0 + $1.1 * $1.2 } / s
        var c = 0.0, d = 0.0, n = 0.0
        for (a, b, w) in paare { let u = a - ma, v = b - mb; c += w * (u.x * v.x + u.y * v.y); d += w * (u.x * v.y - u.y * v.x); n += w * simd_length_squared(u) }
        guard n > 0 else { return nil }
        let augen = schwerpunkt(g.augen[1]) - schwerpunkt(g.augen[0]), quer = simd_length(augen) > 0 ? simd_normalize(augen) : P(1, 0), hoch = P(-quer.y, quer.x)
        let spitze = g.nase.max { simd_dot($0, hoch) < simd_dot($1, hoch) } ?? g.mitte
        return Lage(a: simd_double2x2(rows: [P(c / n, -d / n), P(d / n, c / n)]), um: ma, nach: mb, tiefe: Tiefe(mitte: g.mitte, quer: quer, breite: g.breite, nase: schwerpunkt(g.nase) * 0.4 + spitze * 0.6))
    }

    /// Wie sehr zählt eine Stelle beim Ausrichten? Augen und Mund ändern sich und zählen nicht.
    private func gewicht(_ p: P) -> Double {
        let u = (p - g.mitte) / P(g.rahmen.width * 0.62, g.rahmen.height * 0.68), r = simd_length(u)
        if r > 1 { return 0 }
        for a in augenfelder where simd_length((p - a.m) / a.r) < 1 { return 0 }
        if simd_length((p - mundfeld.m) / mundfeld.r) < 1 { return 0 }
        return 1 - 0.5 * r
    }

    /// Feine Lage: verschiebt, dreht und dehnt in kleinen Schritten, bis die Helligkeiten möglichst gleich sind.
    /// `raum`: gleicht dazu die Kopfdrehung aus. Dann zählt nur die Zeichnung des Gesichts, denn mit der Drehung ändern sich die Schatten.
    private func fein(_ anfang: Lage, _ stufen: [Double] = [40, 90, 180], raum: Zeichnungen? = nil) -> (Lage, passung: Double) {
        var l = anfang; let b = g.breite, N = raum == nil ? 8 : 10; var hebung = 1.0, sockel = 0.0, rest = 1.0
        for ziel in stufen {
            let k = max(1, Int(b / ziel)), schritt = Double(k), (G, Q) = raum?[k] ?? (grund.feld(bereich, k), quelle.feld(quellbereich, k))
            var stellen: [(P, Double, Double)] = []
            for j in 0..<G.h { for i in 0..<G.w { let p = G.ort(i, j), w = gewicht(p); if w > 0 { stellen.append((p, hell(G.px[j * G.w + i]), w)) } } }
            guard stellen.count > 60 else { continue }
            var grenze = 0.12
            for _ in 0..<14 {
                var summe = [SIMD16<Double>](repeating: .zero, count: N), rechts = SIMD16<Double>.zero, reste: [Double] = []
                reste.reserveCapacity(stellen.count)
                for (p, z, w) in stellen {
                    let s = l(p); guard Q.enthaelt(s) else { continue }
                    let v = hell(Q.wert(s)), gx = (hell(Q.wert(s + P(schritt, 0))) - hell(Q.wert(s - P(schritt, 0)))) / (2 * schritt), gy = (hell(Q.wert(s + P(0, schritt))) - hell(Q.wert(s - P(0, schritt)))) / (2 * schritt)
                    let e = hebung * v + sockel - z, d = (p - l.um) / b, x = hebung * gx * b, y = hebung * gy * b
                    reste.append(abs(e))
                    var J = SIMD16<Double>(x * d.x, x * d.y, y * d.x, y * d.y, x, y, v, 1, 0, 0, 0, 0, 0, 0, 0, 0); let h = w * (abs(e) < grenze ? 1 : grenze / abs(e))
                    if N == 10 { let z = l.tiefe(p); J[8] = x * z; J[9] = y * z }
                    for m in 0..<N { summe[m] += J * (h * J[m]) }; rechts -= J * (h * e)
                }
                var M = summe.map { z in (0..<N).map { z[$0] } }, R = (0..<N).map { rechts[$0] }
                guard reste.count > 40 else { break }
                // Reine Ähnlichkeit bevorzugen: Verzerren kostet, ebenso ein Weglaufen von der ersten Lage
                let t = Double(reste.count) * 0.02, a11 = l.a.columns.0.x, a21 = l.a.columns.0.y, a12 = l.a.columns.1.x, a22 = l.a.columns.1.y
                for (i, j, s, v) in [(0, 3, -1.0, a11 - a22), (1, 2, 1.0, a12 + a21)] { M[i][i] += t; M[j][j] += t; M[i][j] += s * t; M[j][i] += s * t; R[i] -= t * v; R[j] -= t * s * v }
                for i in 0..<N { M[i][i] += Double(reste.count) * 1e-5 }
                if N == 10 { let t = Double(reste.count) * 0.0005; for (i, v) in [(8, l.weg.x), (9, l.weg.y)] { M[i][i] += t; R[i] -= t * v / b } }
                guard let x = loese(M, R) else { break }
                l.a += simd_double2x2(rows: [P(x[0], x[1]), P(x[2], x[3])]); l.nach += P(x[4], x[5]) * b
                if N == 10 { l.weg += P(x[8], x[9]) * b; let w = simd_length(l.weg) / b; if w > 0.5 { l.weg *= 0.5 / w } }
                hebung = max(0.5, min(2, hebung + x[6])); sockel = max(-0.3, min(0.3, sockel + x[7]))
                reste.sort(); rest = reste.reduce(0, +) / Double(reste.count); grenze = max(0.02, reste[reste.count / 2] * 2)
                if x[0..<6].allSatisfy({ abs($0) < 0.0002 }) { break }
            }
        }
        // Ist die feine Lage weit weggelaufen, stimmt etwas nicht. Dann gilt die grobe.
        let weit = simd_distance(l(g.mitte), anfang(g.mitte)) / b, e = l.a * anfang.a.inverse, verzerrt = max(abs(e.columns.0.x - 1), abs(e.columns.1.y - 1), abs(e.columns.0.y), abs(e.columns.1.x))
        return weit > (raum == nil ? 0.15 : 0.3) || verzerrt > 0.2 ? (anfang, max(rest, 0.1)) : (l, rest)
    }

    // MARK: 2. Naht suchen, Farbe angleichen, einblenden

    private static let richtungen = 240, stufen = 36

    /// Naht als Abstand je Richtung. Sie sucht sich zwischen `innen` und `aussen` den Weg, auf dem beide Fotos am ähnlichsten sind.
    private func naht(_ c: P, _ innen: [Double], _ aussen: [Double], _ kosten: (P) -> Double) -> [Double] {
        let n = Self.richtungen, m = Self.stufen
        func r(_ i: Int, _ t: Int) -> Double { innen[i] + (aussen[i] - innen[i]) * Double(t) / Double(m - 1) }
        let K = (0..<n).map { i -> [Double] in let w = Double(i) / Double(n) * 2 * .pi; return (0..<m).map { t in kosten(c + P(cos(w), sin(w)) * r(i, t)) + 0.01 * Double(m - 1 - t) / Double(m) } }
        var beste = (Double.infinity, [Int]())
        for start in stride(from: 0, to: m, by: 3) {
            var d = [Double](repeating: .infinity, count: m), her: [[Int]] = []; d[start] = K[0][start]
            for i in 1...n {
                var e = [Double](repeating: .infinity, count: m), h = [Int](repeating: 0, count: m)
                for t in 0..<m { for s in max(0, t - 2)...min(m - 1, t + 2) { let v = d[s] + 0.004 * Double(abs(s - t)); if v < e[t] { e[t] = v; h[t] = s } }; e[t] += K[i % n][t] }
                d = e; her.append(h)
            }
            if d[start] < beste.0 { var weg = [Int](repeating: start, count: n), t = start; for i in stride(from: n, to: 0, by: -1) { t = her[i - 1][t]; weg[i - 1] = t }; beste = (d[start], weg) }
        }
        let weg = beste.1.enumerated().map { r($0.offset, $0.element) }
        return (0..<n).map { i in (-2...2).reduce(0) { $0 + weg[(i + $1 + n) % n] } / 5 }       // leicht glätten
    }

    /// Wie verschieden sind die Zeichnungen beider Gesichter in dieser Lage?
    private func abstand(_ l: Lage, _ G: Feld, _ Q: Feld) -> Double {
        var s = 0.0, n = 0.0
        for j in 0..<G.h { for i in 0..<G.w { let p = G.ort(i, j), w = gewicht(p), q = l(p); if w > 0, Q.enthaelt(q) { s += w * abs(Double(G.px[j * G.w + i].x - Q.wert(q).x)); n += w } } }
        return n > 0 ? s / n : .infinity
    }
    /// Die Lage mit ausgeglichener Kopfdrehung, falls sie wirklich besser passt. Gesucht wird ab der gemessenen Drehung und ab der einfachen Lage.
    private func gedreht(_ anfang: Lage, _ steif: Lage) -> Lage {
        let k = max(1, Int(g.breite / 90)), z = Zeichnungen(self); guard let (G, Q) = z[k] else { return steif }
        var start = anfang; start.weg = P(0.9 * sin(q.gier - g.gier) * q.breite, 0); start.nach -= start.weg * 0.7
        let versuche = [start, steif].map { a in let l = fein(a, [40, 90], raum: z).0; return (l, abstand(l, G, Q)) }, l = fein(versuche.min { $0.1 < $1.1 }!.0, [180], raum: z).0
        return abstand(l, G, Q) < 0.97 * abstand(steif, G, Q) ? l : steif
    }
    /// Beide Gesichter als bloße Zeichnung, je Stufe einmal gerechnet
    private final class Zeichnungen {
        private let e: Einsetzer; private var da: [Int: (Feld, Feld)] = [:]
        init(_ e: Einsetzer) { self.e = e }
        subscript(_ k: Int) -> (Feld, Feld)? {
            if let z = da[k] { return z }
            let z = (e.grund.feld(e.bereich, k).zeichnung(e.g.breite * 0.1), e.quelle.feld(e.quellbereich, k).zeichnung(e.q.breite * 0.1)); da[k] = z; return z
        }
    }
    /// Farbstich und Belichtung aus der Haut, die in beiden Fotos gleich ist
    private func farbton(_ l: Lage, _ G: Feld, _ Q: Feld) -> F4? {
        var sg = F4.zero, sq = F4.zero
        for j in stride(from: 0, to: G.h, by: 2) { for i in stride(from: 0, to: G.w, by: 2) { let p = G.ort(i, j), w = Float(gewicht(p)); if w > 0.55, Q.enthaelt(l(p)) { sg += G.px[j * G.w + i] * w; sq += Q.wert(l(p)) * w } } }
        guard sq.x > 0, sq.y > 0, sq.z > 0 else { return nil }
        return F4(sg.x / sq.x, sg.y / sq.y, sg.z / sq.z, 1).clamped(lowerBound: F4(repeating: 0.6), upperBound: F4(repeating: 1.7))
    }
    /// Licht und Schatten: weiches Verhältnis beider Fotos auf der Haut. Augen und Mund zählen nicht mit und bekommen, was ringsum gilt.
    private func lichtfeld(_ l: Lage, _ ton: F4) -> Feld {
        let b = g.breite, k = max(1, Int(b / 40)), Q = quelle.feld(quellbereich, k); var oben = grund.feld(bereich, k), unten = oben
        for j in 0..<oben.h { for i in 0..<oben.w {
            let p = oben.ort(i, j), o = j * oben.w + i, w = Q.enthaelt(l(p)) ? Float(gewicht(p)) : 0
            oben.px[o] *= w; unten.px[o] = Q.wert(l(p)) * ton * w
        } }
        oben = oben.weich(b * 0.07); unten = unten.weich(b * 0.07)
        for o in oben.px.indices { var v = (oben.px[o] + 0.02) / (unten.px[o] + 0.02); v.w = 1; oben.px[o] = v.clamped(lowerBound: F4(repeating: 0.6), upperBound: F4(repeating: 1.6)) }
        // Das Weiß der Augen wirkt schnell zu hell oder zu dunkel, dort gilt nur ein Teil davon
        for a in augenfelder {
            for j in 0..<oben.h { for i in 0..<oben.w { let t = Float(weich(1.6 - simd_length((oben.ort(i, j) - a.m) / (a.r * 0.9)))); if t > 0 { let o = j * oben.w + i; oben.px[o] = 1 + (oben.px[o] - 1) * (1 - 0.6 * t) } } } }
        return oben
    }
    /// Gleicht Schärfe und Rauschen an: Feine, mittlere und gröbere Zeichnung des Flickens werden so stark wie im Grundfoto.
    /// Zu scharfes wird weicher, zu weiches nur ein wenig schärfer, denn was die Quelle nicht zeigt, lässt sich nicht zurückholen.
    private func gleicheSchaerfe(_ f: inout Feld, _ grund: Feld, _ drin: (P) -> Bool) {
        var stellen: [Int] = []; for j in stride(from: 0, to: f.h, by: 2) { for i in stride(from: 0, to: f.w, by: 2) { let p = f.ort(i, j); if gewicht(p) > 0, drin(p) { stellen.append(j * f.w + i) } } }
        guard stellen.count > 200 else { return }
        var a = f, b = grund; for i in a.px.indices { a.px[i].w = 1; b.px[i].w = 1 }
        for r in [1.0, 2, 4] where r < g.breite / 30 {
            func band(_ v: Feld) -> (Feld, [F4]) { let w = v.weich(r); return (w, v.px.indices.map { v.px[$0] - w.px[$0] / max(0.01, w.px[$0].w) }) }
            func staerke(_ z: [F4]) -> Double { stellen.reduce(0) { $0 + abs(hell(z[$1])) } / Double(stellen.count) }
            let (wa, za) = band(a), (wb, zb) = band(b), v = staerke(zb) / max(1e-6, staerke(za)), m = Float(max(0.2, min(1.4, v)) - 1)
            if abs(m) > 0.08 { for i in f.px.indices { let d = f.px[i].w; f.px[i] += za[i] * m; f.px[i].w = d } }
            a = wa; b = wb
            for i in a.px.indices { a.px[i] /= max(0.01, a.px[i].w); b.px[i] /= max(0.01, b.px[i].w) }
        }
    }

    /// Der Rand des Gesichts samt Stirn und die Richtung vom Kinn zur Mitte der Augen
    private func umriss(_ am: P) -> ([P], hoch: P) {
        let mund = schwerpunkt(g.mund) - am, kinn = g.kontur.max { simd_dot($0 - am, mund) < simd_dot($1 - am, mund) }!, hoch = am - kinn, quer = P(-hoch.y, hoch.x) / max(1, simd_length(hoch))
        let weite = simd_distance(schwerpunkt(g.augen[0]), schwerpunkt(g.augen[1]))
        let stirn = [-0.75, -0.4, 0, 0.4, 0.75].map { (x: Double) -> P in let h: P = hoch * (0.44 - 0.16 * x * x), q: P = quer * (x * weite); return am + h + q }
        return (huelle(g.kontur + stirn), hoch)
    }

    /// `wunsch`: nur die Augen oder das ganze Gesicht. Ohne Wunsch gilt, was unauffälliger ist.
    func setzeEin(_ wunsch: Teil? = nil) -> Einsatz? {
        guard let g0 = grob() else { return nil }
        let (steif, starr) = fein(g0), l = gedreht(g0, steif), b = g.breite
        let k = max(1, Int(b / 200)), G = grund.feld(bereich, k), Q = quelle.feld(quellbereich, k)
        guard let ton = farbton(l, G, Q), let tonSteif = farbton(steif, G, Q) else { return nil }
        let licht = lichtfeld(l, ton)
        @Sendable func farbe(_ p: P) -> F4 { licht.wert(p) * ton }
        func abweichung(_ p: P) -> Double { let s = l(p); guard Q.enthaelt(s), G.enthaelt(p) else { return 1 }; let d = simd_abs(Q.wert(s) * farbe(p) - G.wert(p)); return Double(d.x + d.y + d.z) / 3 }
        // Wie gut passt das ganze Gesicht? Gemessen ohne Lichtausgleich, damit starke Unterschiede auffallen.
        var passung = starr
        if l.weg != .zero { var s = 0.0, n = 0.0; for j in 0..<G.h { for i in 0..<G.w { let p = G.ort(i, j), w = gewicht(p); if w > 0, Q.enthaelt(l(p)) { s += abs(hell(Q.wert(l(p)) * ton) - hell(G.px[j * G.w + i])); n += 1 } } }; if n > 0 { passung = min(starr, s / n) } }

        // Ränder: innen alles, was sich ändert, außen die Gesichtskante
        let augen = g.augen.flatMap { $0 } + q.augen.flatMap { $0 }.map(l.zurueck), brauen = g.brauen + q.brauen.map(l.zurueck), mund = g.mund + q.mund.map(l.zurueck)
        let am = schwerpunkt(augen), (gesicht, hoch) = umriss(am), n = Self.richtungen, w = (0..<n).map { Double($0) / Double(n) * 2 * .pi }

        // Haare rings um die obere Gesichtshälfte vergleichen, grob, damit einzelne Strähnen nicht zählen
        let kg = max(1, Int(b / 24)), GG = grund.feld(bereich, kg), QG = quelle.feld(quellbereich, kg)
        func grobAb(_ p: P, _ l: Lage, _ ton: F4) -> Double { let s = l(p); guard QG.enthaelt(s), GG.enthaelt(p) else { return 0 }; let d = simd_abs(QG.wert(s) * ton - GG.wert(p)); return Double(d.x + d.y + d.z) / 3 }
        var haare: [Double] = []; let mitte = schwerpunkt(g.augen.flatMap { $0 } + q.augen.flatMap { $0 }.map(steif.zurueck)), (rand, auf) = umriss(mitte)
        for v in w where simd_dot(P(cos(v), sin(v)), auf) > 0.15 * simd_length(auf) { let r = strahl(rand, mitte, v); for t in [1.12, 1.22, 1.32] { haare.append(grobAb(mitte + P(cos(v), sin(v)) * r * t, steif, tonSteif)) } }
        haare.sort(); let umfeld = haare.isEmpty ? 0 : haare[haare.count / 2]

        var beste: Einsatz?
        for nurAugen in wunsch.map({ [$0 == .augen] }) ?? [false, true] {
            let c = nurAugen ? am : (am + schwerpunkt(mund)) / 2
            var kern = augen + brauen; if !nurAugen { kern += mund + g.nase }
            let ih = huelle(kern), rand = nurAugen ? 0.08 : 0.05
            let aussen = w.map { v -> Double in
                var r = 0.95 * strahl(gesicht, c, v)
                if nurAugen { let d = P(cos(v), sin(v)), ab = simd_dot(d, -hoch) / simd_length(hoch); if ab > 0.05 { r = min(r, 0.52 * simd_length(hoch) / ab) } }       // nicht bis zum Mund
                return r
            }
            let innen = w.indices.map { min(aussen[$0] * 0.93, strahl(ih, c, w[$0]) + rand * b) }
            let s = naht(c, innen, aussen) { p in let e = b * 0.012; return (abweichung(p) * 2 + abweichung(p + P(e, 0)) + abweichung(p - P(e, 0)) + abweichung(p + P(0, e)) + abweichung(p - P(0, e))) / 6 }
            // Farbunterschied an der Naht, geglättet. Er läuft nach innen weich aus.
            var ab = (0..<n).map { i -> F4 in
                var d = F4.zero; for t in -2...2 { let p = c + P(cos(w[i]), sin(w[i])) * (s[i] + Double(t) * 0.012 * b); d += G.wert(p) - Q.wert(l(p)) * farbe(p) }
                return (d / 5).clamped(lowerBound: F4(repeating: -0.18), upperBound: F4(repeating: 0.18))
            }
            ab = (0..<n).map { i -> F4 in var m = F4.zero; for z in 0..<3 { m[z] = (-6...6).map { (k: Int) -> Float in ab[(i + k + n) % n][z] }.sorted()[6] }; return m }
            ab = (0..<n).map { i -> F4 in var m = F4.zero; for k in -5...5 { m += ab[(i + k + n) % n] }; return m / 11 }
            func je<T>(_ p: P, _ f: (Int, Int, Double) -> T) -> T { let d = p - c; var v = atan2(d.y, d.x) / (2 * .pi) * Double(n); if v < 0 { v += Double(n) }; let i = Int(v); return f(i % n, (i + 1) % n, v - Double(i)) }
            func grenze(_ p: P) -> Double { je(p) { s[$0] * (1 - $2) + s[$1] * $2 } }

            // Ausgleichsfläche innerhalb der Naht (Laplace-Gleichung, grob gerechnet)
            let kf = max(1, Int(b / 72)); var A = grund.feld(bereich, kf); var drin = [Bool](repeating: false, count: A.px.count)
            for j in 0..<A.h { for i in 0..<A.w { let p = A.ort(i, j), o = j * A.w + i; drin[o] = simd_distance(p, c) < grenze(p) && i > 0 && j > 0 && i < A.w - 1 && j < A.h - 1; A.px[o] = je(p) { ab[$0] * Float(1 - $2) + ab[$1] * Float($2) } } }
            for _ in 0..<260 { for j in 1..<max(2, A.h - 1) { for i in 1..<max(2, A.w - 1) { let o = j * A.w + i; if drin[o] { A.px[o] += 1.85 * ((A.px[o - 1] + A.px[o + 1] + A.px[o - A.w] + A.px[o + A.w]) / 4 - A.px[o]) } } } }

            // Wie gut passt es entlang der Naht?
            var an = (0..<n).map { i -> Double in let p = c + P(cos(w[i]), sin(w[i])) * s[i], d = simd_abs(Q.wert(l(p)) * farbe(p) + A.wert(p) - G.wert(p)); return Double(d.x + d.y + d.z) / 3 }
            an.sort(); let mittel = an.reduce(0, +) / Double(n), spitze = an[n * 95 / 100]
            var stellen: [Double] = []
            for j in 0..<GG.h { for i in 0..<GG.w { let p = GG.ort(i, j); if gewicht(p) > 0, simd_distance(p, c) < grenze(p) { stellen.append(grobAb(p, l, ton)) } } }
            stellen.sort(); let zehntel = stellen.suffix(max(1, stellen.count / 10)), fleck = zehntel.reduce(0, +) / Double(max(1, zehntel.count))
            // Das ganze Gesicht wirkt stimmiger. Nur die Augenpartie gewinnt erst, wenn sie deutlich besser passt.
            if let x = beste, mittel + spitze * 0.3 > (x.naht + x.spitze * 0.3) * 0.65 { continue }

            // Fertiger Flicken in voller Auflösung
            let AF = A
            @Sendable func flicken() -> Feld {
                var F = grund.feld(bereich, 1); let FF = F, V = quelle.feld(quellbereich, 1), feder = 0.045 * b, breiter = feder / 2 + 20
                F.px.withUnsafeMutableBufferPointer { z in
                    nonisolated(unsafe) let z = z
                    DispatchQueue.concurrentPerform(iterations: FF.h) { j in
                        for i in 0..<FF.w {
                            // Etwas über die Naht hinaus, damit beim Angleichen der Schärfe am Rand nichts fehlt
                            let p = FF.ort(i, j), t = grenze(p) - simd_distance(p, c), o = j * FF.w + i; guard t > -breiter else { z[o].w = 0; continue }
                            var f = V.scharf(l(p)) * farbe(p) + AF.wert(p); f.w = Float(weich(t / feder + 0.5)); z[o] = f
                        }
                    }
                }
                gleicheSchaerfe(&F, FF) { simd_distance($0, c) < grenze($0) }
                return F
            }
            func schaerfe(_ f: (P) -> F4) -> Double {
                var r = 0.0; let e = Double(k)
                for i in stride(from: 0, to: n, by: 3) { for t in [0.35, 0.5, 0.65, 0.8] { let p = c + P(cos(w[i]), sin(w[i])) * s[i] * t; guard gewicht(p) > 0 else { continue }
                    r += abs(4 * hell(f(p)) - hell(f(p + P(e, 0))) - hell(f(p - P(e, 0))) - hell(f(p + P(0, e))) - hell(f(p - P(0, e)))) } }
                return r
            }
            let sG = schaerfe { G.wert($0) }, sQ = schaerfe { Q.wert(l($0)) * farbe($0) }
            beste = Einsatz(flicken: flicken, naht: mittel, spitze: spitze, passung: passung, fleck: fleck, umfeld: umfeld, teil: nurAugen ? .augen : .gesicht, schaerfe: sG > 0 ? sQ / sG : 1)
        }
        return beste
    }
}
