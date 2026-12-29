import Accelerate
import Foundation
import Kombinieren

/// Regler aus den Einstellungen
struct Regler: Codable, Equatable, Sendable {
    var gap = 40.0        // Sekunden zwischen zwei Fotos einer Serie
    var dist = 0.4        // größter Bildabstand innerhalb einer Serie
    var wSmile = 3.0, wEyes = 3.0, wSharp = 2.0, wFace = 1.5, wExp = 1.0

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), s = Regler()
        gap = try c.decodeIfPresent(Double.self, forKey: .gap) ?? s.gap
        dist = try c.decodeIfPresent(Double.self, forKey: .dist) ?? s.dist
        wSmile = try c.decodeIfPresent(Double.self, forKey: .wSmile) ?? s.wSmile
        wEyes = try c.decodeIfPresent(Double.self, forKey: .wEyes) ?? s.wEyes
        wSharp = try c.decodeIfPresent(Double.self, forKey: .wSharp) ?? s.wSharp
        wFace = try c.decodeIfPresent(Double.self, forKey: .wFace) ?? s.wFace
        wExp = try c.decodeIfPresent(Double.self, forKey: .wExp) ?? s.wExp
    }
}

enum Merkmal: String, CaseIterable, Sendable {
    case laecheln, augen, schaerfe, gesicht, belichtung
    var name: String { switch self { case .laecheln: L("Lächeln"); case .augen: L("Augen"); case .schaerfe: L("Schärfe"); case .gesicht: L("Gesicht"); case .belichtung: L("Belichtung") } }
}

/// Ein Foto mit allem, was die Oberfläche braucht
struct Bild: Identifiable, Equatable, Sendable {
    enum Ausrichtung: Sendable { case quer, hoch, quadrat, unbekannt }
    struct Kopie: Equatable, Sendable { var von: String; var kleiner: Bool }

    var foto: Foto               // Breite und Höhe schon in der gezeigten Lage
    var datei: URL
    var stand: Date              // Änderungszeit der Vorschaudatei
    var dreh = 0
    var datum: Date?
    var geschuetzt = false
    var entfernt = false         // aussortiert und nicht mehr im Album, lässt sich aber zurückholen
    var ausrichtung = Ausrichtung.unbekannt
    var kopie: Kopie?
    var breite = 0, hoehe = 0    // Vorschaubild
    var schaerfe = 0.0, helligkeit: Double?, abgeschnitten = 0.0
    var gesichter: [Gesicht] = []
    var eigene: [Gesicht] = []   // von Hand gezeigt. Sie zählen nicht für die Punkte.
    var merkmale: [Float]?
    // je Serie berechnet
    var punkte = 0
    var werte: [Merkmal: Double] = [:]

    var id: String { foto.id }
    static func == (a: Bild, b: Bild) -> Bool {
        a.foto == b.foto && a.datei == b.datei && a.stand == b.stand && a.geschuetzt == b.geschuetzt && a.entfernt == b.entfernt && a.punkte == b.punkte && a.werte == b.werte && a.kopie == b.kopie && a.eigene == b.eigene
    }
    var verhaeltnis: Double {
        if breite > 0, hoehe > 0 { return Double(breite) / Double(hoehe) }
        if let b = foto.breite, let h = foto.hoehe, b > 0, h > 0 { return Double(b) / Double(h) }
        return 1.5
    }
    /// Die Gesichter, um die es geht: keine Leute im Hintergrund
    var hauptgesichter: [Gesicht] {
        guard let m = gesichter.map(\.flaeche).max() else { return [] }
        return gesichter.filter { $0.flaeche >= 0.3 * m && $0.flaeche >= 0.0015 }
    }
    private func ohneEigene(_ g: [Gesicht]) -> [Gesicht] { eigene.isEmpty ? g : g.filter { f in !eigene.contains { $0.trifft(f) } } }
    /// Höchstens drei, von links nach rechts, damit Personen zwischen den Fotos vergleichbar stehen. Dahinter die von Hand gezeigten.
    var gezeigteGesichter: [Gesicht] { ohneEigene(hauptgesichter).prefix(3).sorted { $0.x < $1.x } + eigene.prefix(4) }
    /// Alle, auch Leute im Hintergrund
    var alleGesichter: [Gesicht] { (ohneEigene(gesichter) + eigene).sorted { $0.x < $1.x } }
    /// Das Gesicht unter der Maus, das kleinste zuerst
    func gesicht(bei p: CGPoint) -> Gesicht? { alleGesichter.filter { $0.rahmen.insetBy(dx: -0.08 * $0.w, dy: -0.08 * $0.h).contains(p) }.min { $0.flaeche < $1.flaeche } }

    /// Liegen alle Gesichter gleich auf der Seite, liegt vermutlich das Foto. Ergebnis: nötige Drehung nach rechts in Grad.
    var liegtUm: Int {
        let g = hauptgesichter
        guard dreh == 0, let erstes = g.first, erstes.roll != nil else { return 0 }
        let w = g.map { f -> Int in
            guard let r = f.roll else { return -1 }
            return ((Int((r * 2 / .pi + 0.5).rounded(.down)) * 90) % 360 + 360) % 360
        }
        return w.allSatisfy { $0 == w[0] } ? max(0, w[0]) : 0
    }
}

extension Gesicht {
    /// Meinen beide Rahmen dasselbe Gesicht?
    func trifft(_ b: Gesicht) -> Bool { let s = rahmen.intersection(b.rahmen); return !s.isNull && s.width * s.height > 0.35 * min(flaeche, b.flaeche) }
}

struct Serie: Identifiable, Equatable, Sendable {
    var fotos: [Bild]            // bestes zuerst
    var bestes: String?          // nil: Es wird ohne Vorschlag entschieden
    var id: String               // Kennung des frühesten Fotos
    var beginn: Date?
    var mehrere: Bool { fotos.count > 1 }
    var da: [Bild] { fotos.filter { !$0.entfernt } }        // noch im Album
    var nurGeschuetzt: Bool { fotos.allSatisfy(\.geschuetzt) }
    var vorschlag: Bild { fotos.first { $0.id == bestes } ?? fotos[0] }
    /// Ohne Vorschlag und in der Reihenfolge der Aufnahme, denn auch die Reihenfolge nach Punkten würde ihn verraten
    var blind: Serie {
        var s = self; s.bestes = nil
        s.fotos.sort { a, b in
            if a.entfernt != b.entfernt { return b.entfernt }
            let x = a.datum ?? .distantPast, y = b.datum ?? .distantPast
            return x != y ? x < y : a.foto.name != b.foto.name ? a.foto.name.localizedStandardCompare(b.foto.name) == .orderedAscending : a.id < b.id
        }
        return s
    }
}

private func klemme(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { max(a, min(b, v)) }
private func mittel(_ xs: [Double?]) -> Double? {
    let v = xs.compactMap { $0 }
    return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
}

func bildabstand(_ a: [Float]?, _ b: [Float]?) -> Double? {
    guard let a, let b, !a.isEmpty, a.count == b.count else { return nil }
    return Double(vDSP.distanceSquared(a, b)).squareRoot()
}

/// Auf 8 Bit gerundet wie in der früheren Webversion, damit fertige Serien genau gleich bleiben
private func gerundet(_ f: [Float]) -> [Float] {
    guard let m = f.map({ abs(Double($0)) }).max(), m > 0 else { return f }
    return f.map { Float((Double($0) / m * 127).rounded(.toNearestOrEven) * m / 127) }
}

// MARK: Kopien (gleiches Bild, zum Beispiel per WhatsApp verkleinert)

enum Kopien {
    // Gemessen: WhatsApp-artige Kopien weichen 0,2 bis 0,45 ab, ein um 2 % verschobenes Bild schon mindestens 0,65.
    static let hashMax = 10          // Vorfilter: abweichende Bits im Differenzhash
    static let inhaltMax = 0.50      // grober Abstand der Bildmerkmale
    static let pixelMax = 1.5        // mittlere Helligkeitsabweichung im Minibild, Auflösung verschieden
    static let pixelGleich = 0.6     // bei gleicher Auflösung strenger, damit Serienbilder sicher bleiben
    static let seitenTol = 0.03
    // Ein anderer Gesichtsausdruck ändert nur eine kleine Stelle und geht im Mittel unter. Deshalb zählt auch die Stelle mit der größten Abweichung.
    // Gemessen an 4.880 echten Fotos: Kopien gleicher Größe höchstens 1,2 und Merkmale bis 0,10, andere Fotos derselben Szene ab 3,7 und 0,15.
    static let stelleMax = 8.0, stelleGleich = 2.5
    static let inhaltGleich = 0.13

    /// Von gleichen Bildern bleibt das mit der höchsten Auflösung das Original, die anderen gelten als Kopie.
    static func finde(_ bilder: inout [Bild], _ analyse: [String: Bildanalyse], nie: Set<String> = []) {
        struct Info { var i: Int; var hash: UInt64; var mini: [UInt8]; var r: Double }
        var infos: [Info] = []
        for (i, b) in bilder.enumerated() where !nie.contains(b.id) {
            guard let a = analyse[b.id], let h = a.dhash.flatMap({ UInt64($0, radix: 16) }), let m = a.mini.flatMap(bytes), a.height > 0 else { continue }
            infos.append(Info(i: i, hash: h, mini: m, r: Double(a.width) / Double(a.height)))
        }
        func rang(_ i: Int) -> (Int, Int, Int) { (bilder[i].foto.pixel, bilder[i].foto.bytes ?? 0, bilder[i].foto.zeit.isEmpty ? 0 : 1) }
        // Größte zuerst. Jedes Foto wird Kopie eines Originals, dem es direkt gleicht. Ketten soll es nicht geben.
        let sortiert = infos.enumerated().sorted { a, b in
            let x = rang(a.element.i), y = rang(b.element.i)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
        var originale: [Info] = []
        for f in sortiert {
            var bester: (i: Int, diff: Double)?
            for o in originale {
                if (f.hash ^ o.hash).nonzeroBitCount > hashMax || abs(f.r - o.r) / max(f.r, o.r) > seitenTol { continue }
                let a = bilder[f.i].foto.pixel, b = bilder[o.i].foto.pixel
                let kleiner = a > 0 && b > 0 && Double(b) / Double(a) >= 1.2
                let diff = zip(f.mini, o.mini).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(f.mini.count)
                if diff > (kleiner ? pixelMax : pixelGleich) { continue }
                if groessteStelle(f.mini, o.mini) > (kleiner ? stelleMax : stelleGleich) { continue }
                if let d = bildabstand(bilder[f.i].merkmale, bilder[o.i].merkmale), d > (kleiner ? inhaltMax : inhaltGleich) { continue }
                if bester == nil || diff < bester!.diff { bester = (o.i, diff) }
            }
            if let b = bester { bilder[f.i].kopie = .init(von: bilder[b.i].id, kleiner: bilder[f.i].foto.pixel < bilder[b.i].foto.pixel) }
            else { originale.append(f) }
        }
    }
    /// Größte mittlere Abweichung in einem Feld von 3 × 3 Punkten des quadratischen Minibilds
    static func groessteStelle(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let n = Int(Double(a.count).squareRoot()); guard n > 2, n * n == a.count, a.count == b.count else { return 0 }
        var m = 0
        for y in 0..<n - 2 { for x in 0..<n - 2 {
            var s = 0
            for j in 0..<3 { for i in 0..<3 { let k = (y + j) * n + x + i; s += abs(Int(a[k]) - Int(b[k])) } }
            m = max(m, s)
        } }
        return Double(m) / 9
    }
    private static func bytes(_ hex: String) -> [UInt8]? {
        let z = Array(hex.utf8); guard z.count % 2 == 0, !z.isEmpty else { return nil }
        func w(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c >= 65 ? c - 55 : c - 48 }
        return stride(from: 0, to: z.count, by: 2).map { w(z[$0]) << 4 | w(z[$0 + 1]) }
    }
}

// MARK: Bilder eines Albums zusammenstellen

func bilderLaden(_ bereich: Bereich, _ album: AlbumDatei, _ analyse: [String: Bildanalyse], schutz: Schutz) -> [Bild] {
    let da = Set(album.fotos.map(\.id)), eigene = (try? bereich.eigene()) ?? [:]
    var bilder: [Bild] = (album.fotos + bereich.entfernte(ohne: da)).compactMap { f in
        guard let datei = bereich.bild(f.id) else { return nil }
        let a = analyse[f.id], grad = bereich.drehung[f.id] ?? 0
        var foto = f
        if grad % 180 != 0 { (foto.breite, foto.hoehe) = (f.hoehe, f.breite) }
        var b = Bild(foto: foto, datei: datei, stand: (try? datei.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        b.dreh = grad
        b.datum = Zeit.lies(f.zeit)
        b.eigene = (eigene[f.id] ?? []).map { $0.gesicht(bei: grad) }.sorted { $0.person! < $1.person! }
        b.entfernt = !da.contains(f.id)
        b.geschuetzt = !b.entfernt && schutz.gilt(f)
        if let a {
            (b.breite, b.hoehe, b.schaerfe, b.abgeschnitten, b.gesichter, b.merkmale) = (a.width, a.height, a.sharp, a.clipped, a.faces, a.fp.map(gerundet))
            b.helligkeit = a.ok ? a.brightness : nil
            let w = Double(a.width), h = Double(a.height)
            b.ausrichtung = w > h * 1.03 ? .quer : h > w * 1.03 ? .hoch : w > 0 ? .quadrat : .unbekannt
        }
        return b
    }
    bilder = bilder.enumerated().sorted { x, y in
        let a = x.element, b = y.element
        switch (a.datum, b.datum) {
        case (nil, .some): return false
        case (.some, nil): return true
        case let (s?, t?) where s != t: return s < t
        default: return a.foto.name != b.foto.name ? a.foto.name < b.foto.name : x.offset < y.offset
        }
    }.map(\.element)
    Kopien.finde(&bilder, analyse, nie: (try? bereich.entscheidungen())?.zusammengesetzt ?? [])
    // Ist das Original schon aussortiert, zählt das Foto im Album nicht mehr als Kopie
    let weg = Set(bilder.filter(\.entfernt).map(\.id))
    for i in bilder.indices where !bilder[i].entfernt { if let k = bilder[i].kopie, weg.contains(k.von) { bilder[i].kopie = nil } }
    return bilder
}

// MARK: Serien

enum Serien {
    /// Quer- und Hochformat werden nie gemischt. Ein Foto kommt nur in eine Serie, wenn es jedem Foto darin ähnlich ist und
    /// höchstens `gap` Sekunden nach dem letzten entstand. Abwechselnde Motive (A1 B1 A2 B2) bilden so eigene Serien.
    static func bilde(_ bilder: [Bild], _ r: Regler, gruppen: [String: Bool]) -> [Serie] {
        var serien: [[Int]] = [], je: [Bild.Ausrichtung: [Int]] = [:], ort: [String: Int] = [:]
        for (i, p) in bilder.enumerated() where p.kopie == nil {
            let liste = je[p.ausrichtung] ?? []
            var ziel: Int?
            if gruppen[p.id] == false { ziel = liste.last }
            else if gruppen[p.id] != true, let t = p.datum {
                var bestes = Double.infinity
                for s in liste.suffix(20).reversed() {
                    guard let letztes = bilder[serien[s].last!].datum, t.timeIntervalSince(letztes) <= r.gap else { continue }
                    var weit = 0.0
                    for q in serien[s] {
                        guard let d = bildabstand(p.merkmale, bilder[q].merkmale), d <= r.dist else { weit = .infinity; break }
                        weit = max(weit, d)
                    }
                    if weit < bestes { bestes = weit; ziel = s }
                }
            }
            if ziel == nil { ziel = serien.count; serien.append([]); je[p.ausrichtung] = liste + [ziel!] }
            serien[ziel!].append(i); ort[p.id] = ziel
        }
        // Kopien zum Original legen
        for (i, p) in bilder.enumerated() { if let k = p.kopie, let s = ort[k.von] { serien[s].append(i) } }
        return serien.map { bewerte($0.map { bilder[$0] }, r) }
    }

    static func augen(_ f: Gesicht) -> Double? {
        augenOffen([f.leftEye, f.rightEye].compactMap { $0 }, zu: f.ciLeftClosed.flatMap { $0 == f.ciRightClosed ? $0 : nil })
    }
    static func laecheln(_ f: Gesicht) -> Double? {
        if f.smileCurve == nil && f.ciSmile == nil { return nil }
        var s = 0.0
        if let k = f.smileCurve {
            let breit = f.mouthWidth.flatMap { $0 == 0 ? nil : $0 } ?? 0.8
            s = 0.5 * klemme(k / 0.12) + 0.3 * klemme((breit - 0.8) / 0.3) + 0.2 * klemme((f.mouthOpen ?? 0) / 0.3)
        }
        if f.ciSmile == true { s = 0.5 * s + 0.5 } else if f.ciSmile == false { s *= 0.85 }
        return klemme(s)
    }

    /// Wie gut ist dieses Gesicht getroffen? 0 Augen zu, um 0,55 offen und ernst, 1 lächelnd, offen und klar. nil: nicht gemessen, zum Beispiel von Hand gezeigt.
    static func gesichtswert(_ f: Gesicht) -> Double? {
        guard let a = augen(f) else { return nil }
        if a < Augenpruefung.zu { return 0.2 * a / Augenpruefung.zu }
        return 0.35 + 0.65 * (0.6 * (laecheln(f) ?? 0) + 0.2 * klemme((a - Augenpruefung.zu) / 0.35) + 0.2 * klemme((f.quality ?? 0) / 0.6))
    }

    static func bewerte(_ zeitfolge: [Bild], _ r: Regler) -> Serie {
        var ps = zeitfolge
        let gesichter = ps.map(\.hauptgesichter), meiste = gesichter.map(\.count).max() ?? 0
        let scharf = zip(ps, gesichter).map { p, g in log10(1 + (g.isEmpty ? p.schaerfe : mittel(g.map(\.sharp)) ?? 0)) }
        let smin = scharf.min() ?? 0, smax = scharf.max() ?? 0
        let guete = gesichter.map { mittel($0.map(\.quality)) }, gv = guete.compactMap { $0 }
        let gmin = gv.min() ?? 0, gmax = gv.max() ?? 0
        func rel(_ v: Double, _ a: Double, _ b: Double) -> Double { b - a > 1e-6 ? (v - a) / (b - a) : 1 }
        for i in ps.indices {
            let g = gesichter[i]
            var c: [Merkmal: Double] = [:]
            c[.schaerfe] = 0.5 * klemme((scharf[i] - 1.2) / 1.4) + 0.5 * (smax - smin > 0.1 ? rel(scharf[i], smin, smax) : 1)
            c[.belichtung] = klemme(1 - klemme((abs((ps[i].helligkeit ?? 0.5) - 0.5) - 0.2) / 0.25) - 0.5 * klemme((ps[i].abgeschnitten - 0.05) / 0.25))
            if meiste > 0 {
                if g.isEmpty { c[.laecheln] = 0; c[.augen] = 0; c[.gesicht] = 0 }
                else {
                    c[.laecheln] = mittel(g.map(laecheln))
                    let a = g.compactMap(augen)
                    if let m = a.min(), let d = mittel(a) { c[.augen] = (m + d) / 2 }
                    if let q = guete[i] { c[.gesicht] = (0.5 * q + 0.5 * (gv.count > 1 ? rel(q, gmin, gmax) : 1)) * Double(g.count) / Double(meiste) }
                }
            }
            let gewichte: [(Merkmal, Double)] = [(.laecheln, r.wSmile), (.augen, r.wEyes), (.schaerfe, r.wSharp), (.gesicht, r.wFace), (.belichtung, r.wExp)]
            var s = 0.0, w = 0.0
            for (m, g) in gewichte { if let v = c[m], g > 0 { s += g * v; w += g } }
            ps[i].werte = c
            ps[i].punkte = w > 0 ? Int((100 * s / w + 0.5).rounded(.down)) : 0
            if ps[i].kopie != nil { ps[i].punkte = min(ps[i].punkte, 1) }     // eine Kopie nie vorschlagen
        }
        let gereiht = ps.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.entfernt != y.entfernt { return y.entfernt }          // aussortierte ans Ende
            return x.punkte != y.punkte ? x.punkte > y.punkte : x.foto.pixel != y.foto.pixel ? x.foto.pixel > y.foto.pixel : a.offset < b.offset
        }.map(\.element)
        return Serie(fotos: gereiht, bestes: (gereiht.first { $0.kopie == nil && !$0.entfernt } ?? gereiht[0]).id, id: zeitfolge[0].id, beginn: zeitfolge[0].datum)
    }
}
