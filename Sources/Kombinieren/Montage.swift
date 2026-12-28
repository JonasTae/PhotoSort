import CoreGraphics
import Foundation
import simd

public enum Urteil: Sendable {
    case gut, pruefen, schlecht
    public var text: String { switch self { case .gut: L("passt gut"); case .pruefen: L("bitte genau ansehen"); case .schlecht: L("passt weniger") } }
}

public struct Kandidat: Sendable, Identifiable {
    public var foto: Int, offen: Double, urteil: Urteil, nurAugen: Bool, naht: Double, spitze: Double, passung: Double, fleck: Double, umfeld: Double, schaerfe: Double
    public var gesicht: CGRect
    public var warum: String?    // was gegen dieses Gesicht spricht
    public var id: Int { foto }
    var wert: Double
    public var fraglich = false  // vielleicht jemand anderes, steht deshalb ganz hinten
}
public struct Person: Sendable, Identifiable {
    public var id: Int           // von links nach rechts
    public var gesicht: CGRect, offen: Double
    public var kandidaten: [Kandidat] = []       // bester zuerst
    public var gewaehlt: Int?    // Foto, aus dem das Gesicht kommt. nil: bleibt, wie es ist
    public var zu: Bool { offen < Montage.zu }
}

/// Setzt aus mehreren Aufnahmen derselben Gruppe ein Foto zusammen. Rechnet nur auf diesem Mac und erfindet nichts:
/// Jedes Gesicht stammt aus einem der Fotos.
public final class Montage: @unchecked Sendable {
    public static let zu = 0.35, offenGenug = 0.5
    public let bilder: [CGImage]
    public private(set) var grund = 0
    public private(set) var personen: [Person] = []
    let pixel: [Pixel]
    private(set) var gesichter: [[Gesicht]]
    private var einsaetze: [String: Einsatz] = [:]

    /// Ohne `grund` sucht sich die Montage das beste Grundfoto selbst
    public init(_ eingabe: [CGImage], grund: Int? = nil) throws {
        guard eingabe.count > 1 else { throw Fehler("Es braucht mindestens zwei Fotos derselben Gruppe.") }
        pixel = try Self.dekodiere(eingabe)
        bilder = pixel.map { $0.bild() }
        gesichter = try bilder.map { try findeGesichter($0) }
        guard let meiste = gesichter.map(\.count).max(), meiste > 0 else { throw Fehler("Auf den Fotos ist kein Gesicht zu erkennen.") }
        if let grund { try waehle(grund: grund); return }
        // Grundfoto: möglichst alle drauf, möglichst wenige zu ersetzen, dann die beste Aufnahme
        func rang(_ g: [Gesicht]) -> Double { Double(g.count) * 10 - Double(g.filter { $0.offen < Self.zu }.count) * 2 + g.reduce(0) { $0 + $1.guete + 0.3 * $1.offen } / Double(max(1, g.count)) }
        try waehle(grund: gesichter.indices.max { rang(gesichter[$0]) < rang(gesichter[$1]) }!)
    }

    public func waehle(grund n: Int) throws {
        guard gesichter.indices.contains(n) else { return }
        guard !gesichter[n].isEmpty else { throw Fehler("Auf diesem Foto ist kein Gesicht zu erkennen.") }
        grund = n
        personen = gesichter[n].enumerated().map { Person(id: $0.offset, gesicht: $0.element.rahmen, offen: $0.element.offen) }
        for f in gesichter.indices where f != n {
            for (i, j) in ordneZu(gesichter[n], gesichter[f]).enumerated() {
                guard let j, let e = Einsetzer(grund: pixel[n], g: gesichter[n][i], quelle: pixel[f], q: gesichter[f][j]).setzeEin() else { continue }
                einsaetze["\(n)/\(i)/\(f)"] = e
                personen[i].kandidaten.append(Self.bewerte(e, f, gesichter[n][i], gesichter[f][j]))
            }
        }
        for i in personen.indices {
            personen[i].kandidaten.sort { $0.wert > $1.wert }
            guard personen[i].zu else { continue }
            personen[i].gewaehlt = personen[i].kandidaten.first { $0.offen >= Self.offenGenug && $0.offen > personen[i].offen + 0.2 && $0.urteil != .schlecht }?.foto
        }
    }
    private static func dekodiere(_ eingabe: [CGImage]) throws -> [Pixel] {
        let raeume = eingabe.map { $0.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)! }
        let raum = raeume.allSatisfy { $0 == raeume[0] } && raeume[0].supportsOutput ? raeume[0] : CGColorSpace(name: CGColorSpace.displayP3)!
        return try eingabe.map { try Pixel($0, raum) }
    }
    private static func bewerte(_ e: Einsatz, _ f: Int, _ g: Gesicht, _ q: Gesicht) -> Kandidat {
        let gier = abs(q.gier - g.gier)
        let u: Urteil = e.naht > Grenzen.nahtSchlecht || e.spitze > Grenzen.spitzeSchlecht || e.passung > Grenzen.passungSchlecht || e.umfeld > Grenzen.umfeldSchlecht || e.schaerfe < 0.3 || gier > 0.45 ? .schlecht
            : e.naht > Grenzen.nahtGut || e.spitze > Grenzen.spitzeGut || e.passung > Grenzen.passungGut || e.fleck > Grenzen.fleckGut || e.umfeld > Grenzen.umfeldGut || gier > 0.25 || e.schaerfe < 0.6 ? .pruefen : .gut
        return Kandidat(foto: f, offen: q.offen, urteil: u, nurAugen: e.nurAugen, naht: e.naht, spitze: e.spitze, passung: e.passung, fleck: e.fleck, umfeld: e.umfeld, schaerfe: e.schaerfe, gesicht: q.rahmen, warum: u == .gut ? nil : warum(e, gier, u == .schlecht),
                        wert: min(q.offen, 0.8) + 0.3 * q.guete - 12 * e.naht - 3 * e.spitze - 6 * e.passung - (u == .schlecht ? 5 : u == .pruefen ? 0.5 : 0) + 0.2 * min(1, e.schaerfe))
    }

    /// Nur ein Gesicht des ersten Fotos, dafür jedes, auch ein kleines oder von Hand gezeigtes. Alle Orte im Verhältnis zur Bildgröße, von oben links.
    /// `orte`: wo dieselbe Person auf anderen Fotos schon bekannt ist. `fremd`: Fotos aus einer anderen Serie, dort kann die Person irgendwo stehen.
    public init(_ eingabe: [CGImage], gesicht r: CGRect, orte: [Int: CGRect] = [:], fremd: Set<Int> = [], melde: (Int, Int) throws -> Void = { _, _ in }) throws {
        guard eingabe.count > 1 else { throw Fehler("Es gibt kein anderes Foto, aus dem ein Gesicht kommen könnte.") }
        pixel = try Self.dekodiere(eingabe)
        bilder = pixel.map { $0.bild() }
        gesichter = bilder.map { _ in [] }
        func px(_ r: CGRect, _ b: CGImage) -> CGRect { CGRect(x: r.minX * Double(b.width), y: r.minY * Double(b.height), width: r.width * Double(b.width), height: r.height * Double(b.height)) }
        guard let g = try findeGesicht(bilder[0], bei: px(r, bilder[0])) else { throw Fehler("Dieses Gesicht ist zu undeutlich zu sehen, um es auszutauschen.") }
        gesichter[0] = [g] + (try findeGesichter(bilder[0], alle: true)).filter { simd_distance($0.mitte, g.mitte) > 0.5 * g.breite }
        var person = Person(id: 0, gesicht: g.rahmen, offen: g.offen)
        for f in bilder.indices.dropFirst() {
            try melde(f, bilder.count - 1)
            var wer: [Gesicht] = [], sicher = false
            if let o = orte[f] { wer = [try findeGesicht(bilder[f], bei: px(o, bilder[f]))].compactMap { $0 }; sicher = true } else {
                let alle = try findeGesichter(bilder[f], alle: true), j = ordneZu(gesichter[0], alle)[0]
                if let j { wer = [alle[j]] }
                // Steht hier alles anders, kommen auch die übrigen infrage. Ob es dieselbe Person ist, zeigt der Vergleich.
                if j == nil || fremd.contains(f) { wer += alle.enumerated().filter { $0.offset != j && $0.element.breite > 0.5 * g.breite && $0.element.breite < 2.5 * g.breite }.map(\.element).sorted { abs($0.breite - g.breite) < abs($1.breite - g.breite) }.prefix(5) }
                sicher = j != nil && !fremd.contains(f)
            }
            gesichter[f] = wer
            var beste: (Kandidat, Einsatz, weit: Double)?
            for (n, q) in wer.enumerated() {
                guard let e = Einsetzer(grund: pixel[0], g: g, quelle: pixel[f], q: q).setzeEin() else { continue }
                var k = Self.bewerte(e, f, g, q)
                // Ob es dieselbe Person ist, entscheidet der Mensch. Unähnliche kommen nur nach hinten.
                if !sicher { if k.urteil == .schlecht { k.fraglich = true; k.warum = L("Ist es dieselbe Person?"); k.wert -= 5 } else if k.urteil == .gut { k.urteil = .pruefen; k.warum = L("Ist es dieselbe Person?"); k.wert -= 0.5 } }
                let weit = e.umfeld + e.passung - (n == 0 ? 0.01 : 0) + (k.fraglich ? 10 : 0)
                if beste.map({ weit < $0.weit }) ?? true { beste = (k, e, weit) }
            }
            if let (k, e, _) = beste { person.kandidaten.append(k); einsaetze["0/0/\(f)"] = e }
        }
        person.kandidaten.sort { $0.wert > $1.wert }
        person.gewaehlt = (person.kandidaten.first { $0.urteil != .schlecht && $0.offen >= Self.offenGenug } ?? person.kandidaten.first { !$0.fraglich })?.foto
        personen = [person]
    }
    /// Der wichtigste Grund, so wie er in der Oberfläche steht
    private static func warum(_ e: Einsatz, _ gier: Double, _ schlecht: Bool) -> String {
        let g = Grenzen.self
        if gier > (schlecht ? 0.45 : 0.25) { return L("der Kopf ist dort anders gedreht") }
        if e.schaerfe < (schlecht ? 0.3 : 0.6) { return L("das Gesicht ist dort unschärfer") }
        if e.umfeld > (schlecht ? g.umfeldSchlecht : g.umfeldGut) { return L("Haare und Umgebung sehen dort anders aus") }
        if e.passung > (schlecht ? g.passungSchlecht : g.passungGut) { return L("das Gesicht hat dort eine andere Haltung") }
        if e.fleck > g.fleckGut, !schlecht { return L("etwas verdeckt dort vielleicht das Gesicht") }
        return L("der Übergang wäre zu sehen")
    }
    /// Von Hand ein anderes Gesicht nehmen, nil lässt das ursprüngliche
    public func setze(person: Int, foto: Int?) {
        guard personen.indices.contains(person), foto == nil || personen[person].kandidaten.contains(where: { $0.foto == foto }) else { return }
        personen[person].gewaehlt = foto
    }
    public func ergebnis() -> CGImage {
        let p = Pixel(kopie: pixel[grund])
        for q in personen { if let f = q.gewaehlt, let e = einsaetze["\(grund)/\(q.id)/\(f)"] { p.blende(e.flicken) } }
        return p.bild()
    }
    /// Gegenprobe: Wie offen sind die Augen im fertigen Foto wirklich?
    public func nachgemessen(_ b: CGImage) throws -> [Double?] {
        let g = try findeGesichter(b)
        return personen.map { p in g.min { abs($0.rahmen.midX - p.gesicht.midX) < abs($1.rahmen.midX - p.gesicht.midX) }.flatMap { abs($0.rahmen.midX - p.gesicht.midX) < p.gesicht.width / 2 ? $0.offen : nil } }
    }
}

/// Ab wann ein eingesetztes Gesicht auffällt. An gerechneten Testgesichtern eingestellt, an echten Fotos noch nicht.
enum Grenzen {
    static let nahtGut = 0.018, nahtSchlecht = 0.045
    static let spitzeGut = 0.05, spitzeSchlecht = 0.14
    static let passungGut = 0.035, passungSchlecht = 0.06
    static let umfeldGut = 0.035, umfeldSchlecht = 0.055      // darüber ist es vermutlich jemand anderes
    static let fleckGut = 0.09
}
