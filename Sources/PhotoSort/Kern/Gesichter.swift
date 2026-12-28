import CoreGraphics
import Foundation
import Kombinieren

/// Von Hand gezeigte Gesichter: Rahmen an der Klickstelle, dann dieselbe Person auf den anderen Fotos der Serie. Alles auf diesem Mac.
enum Gesichtersuche {
    struct Fund: Sendable { var erkannt: Bool; var orte: [String: CGRect] }
    /// `rahmen`: schon bekannt, dann zählt der Punkt nicht. `andere`: wo sonst noch gesucht wird
    static func dazu(_ p: Bild, _ ort: CGPoint, rahmen: CGRect? = nil, andere: [Bild]) throws -> Fund {
        let b = try Datei.lies(p.datei), breiten = p.hauptgesichter.map(\.w).sorted()
        let (r, erkannt) = rahmen.map { ($0, true) } ?? Suche.gesicht(an: ort, in: b, breite: breiten.isEmpty ? 0.12 : breiten[breiten.count / 2])
        var orte = [p.id: r]
        for q in andere { if let c = try? Datei.lies(q.datei), let w = Suche.wieder(r, von: b, in: c) { orte[q.id] = w } }
        return Fund(erkannt: erkannt, orte: orte)
    }
}
