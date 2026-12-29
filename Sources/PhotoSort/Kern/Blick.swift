import Foundation

/// Die vergrößerte Stelle. Sie gilt auf Wunsch für alle Fotos einer Serie.
struct Blick: Equatable, Sendable {
    static let nah = 2.4, hoechstens = 6.0
    var faktor = nah
    var ort: CGPoint             // 0 bis 1 von oben links
    var bild: String             // auf diesem Foto gemessen

    static func klemme(_ p: CGPoint) -> CGPoint { CGPoint(x: max(0, min(1, p.x)), y: max(0, min(1, p.y))) }

    /// Wo auf `b` dasselbe zu sehen ist wie auf `a` an der Stelle `o`.
    /// Auf einem Gesicht folgt die Stelle dem Gesicht. Weiter weg läuft das weich aus, damit beim Verschieben nichts springt.
    static func entsprechung(_ o: CGPoint, _ a: Bild, _ b: Bild) -> CGPoint {
        var dx = 0.0, dy = 0.0, summe = 0.3
        for (f, g) in paare(a, b) {
            let x = (o.x - f.x - f.w / 2) / max(0.001, f.w), y = (o.y - f.y - f.h / 2) / max(0.001, f.h), w = 1 / (x * x + y * y + 0.05)
            dx += w * (g.x + g.w / 2 - f.x - f.w / 2); dy += w * (g.y + g.h / 2 - f.y - f.h / 2); summe += w
        }
        return klemme(CGPoint(x: o.x + dx / summe, y: o.y + dy / summe))
    }
    /// Dieselben Personen auf beiden Fotos: von links nach rechts, wenn gleich viele da sind, sonst die nächstgelegenen
    static func paare(_ a: Bild, _ b: Bild) -> [(Gesicht, Gesicht)] {
        let hand = a.eigene.compactMap { f in f.person.flatMap { p in b.eigene.first { $0.person == p } }.map { (f, $0) } }
        let f = a.hauptgesichter.sorted { $0.x + $0.w / 2 < $1.x + $1.w / 2 }, g = b.hauptgesichter.sorted { $0.x + $0.w / 2 < $1.x + $1.w / 2 }
        if f.count == g.count { return hand + zip(f, g) }
        func weit(_ x: Gesicht, _ y: Gesicht) -> Double { hypot((x.x + x.w / 2 - y.x - y.w / 2) / max(x.w, y.w), (x.y + x.h / 2 - y.y - y.h / 2) / max(x.h, y.h)) }
        var frei = Set(g.indices), schon = Set<Int>(), r: [(Gesicht, Gesicht)] = []
        for (i, j, d) in f.indices.flatMap({ i in g.indices.map { (i, $0, weit(f[i], g[$0])) } }).sorted(by: { $0.2 < $1.2 }) where d < 2 && !schon.contains(i) && frei.contains(j) {
            schon.insert(i); frei.remove(j); r.append((f[i], g[j]))
        }
        return hand + r
    }
}
