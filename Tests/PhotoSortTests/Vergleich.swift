import Foundation
import Testing
@testable import PhotoSort

/// Vergleicht mit den Daten der früheren Webversion. Läuft nur, wenn VERGLEICH auf deren Ordner "daten" zeigt.
extension Alle { @Suite struct Vergleich {
    static let quelle = ProcessInfo.processInfo.environment["VERGLEICH"]

    @Test(.enabled(if: quelle != nil)) func serienUndPunkte() throws {
        Ablage.wurzel = URL(fileURLWithPath: Self.quelle!).deletingLastPathComponent()
        var aus: [String: [String: [[String: Int]]]] = [:]
        for o in try FileManager.default.contentsOfDirectory(at: Ablage.daten, includingPropertiesForKeys: nil) {
            guard FileManager.default.fileExists(atPath: o.appendingPathComponent("album.json").path) else { continue }
            let b = try Bereich(o.lastPathComponent)
            let bilder = bilderLaden(b, try b.album()!, try b.analyse(), schutz: ["muster"])
            let serien = Serien.bilde(bilder, Regler(), gruppen: try b.entscheidungen().gruppen)
            aus[b.id] = ["serien": serien.map { s in Dictionary(uniqueKeysWithValues: s.fotos.map { ($0.id, $0.punkte) }) }]
        }
        try JSONEncoder().encode(aus).write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["AUSGABE"]!))
    }

    @Test(.enabled(if: quelle != nil)) func analyseGleich() throws {
        Ablage.wurzel = URL(fileURLWithPath: Self.quelle!).deletingLastPathComponent()
        var n = 0, weit = 0.0, gesichter = 0
        for o in try FileManager.default.contentsOfDirectory(at: Ablage.daten, includingPropertiesForKeys: nil).prefix(8) {
            guard FileManager.default.fileExists(atPath: o.appendingPathComponent("album.json").path) else { continue }
            let b = try Bereich(o.lastPathComponent)
            for (id, a) in try b.analyse().sorted(by: { $0.key < $1.key }).prefix(4) {
                guard let u = b.bild(id), u.lastPathComponent == a.datei else { continue }
                let neu = analysiere(u); n += 1
                #expect(neu.dhash == a.dhash && neu.width == a.width && abs(neu.sharp - a.sharp) < 0.01)
                if a.v == Bildanalyse.version, neu.faces.count != a.faces.count { gesichter += 1 }
                weit = max(weit, bildabstand(neu.fp, a.fp) ?? 9)
            }
        }
        print("ANALYSE", n, "Fotos, größter Merkmalsabstand", weit, "andere Gesichterzahl", gesichter)
        #expect(weit < 0.05 && gesichter == 0)
    }

    /// Was die heutige Erkennung gegenüber den gespeicherten Ergebnissen ändert. Gibt nur Zahlen aus.
    @Test(.enabled(if: quelle != nil)) func erkennungMessen() throws {
        Ablage.wurzel = URL(fileURLWithPath: Self.quelle!).deletingLastPathComponent()
        var alle: [(URL, Bildanalyse)] = []
        for o in try FileManager.default.contentsOfDirectory(at: Ablage.daten, includingPropertiesForKeys: nil) {
            guard FileManager.default.fileExists(atPath: o.appendingPathComponent("album.json").path) else { continue }
            let b = try Bereich(o.lastPathComponent)
            for (id, a) in try b.analyse() { if let u = b.bild(id), u.lastPathComponent == a.datei { alle.append((u, a)) } }
        }
        alle.sort { $0.0.lastPathComponent < $1.0.lastPathComponent }
        let probe = stride(from: 0, to: alle.count, by: max(1, (alle.count + 199) / 200)).map { alle[$0] }, z = Kasten([String: Int]()), t = Date()
        func haupt(_ g: [Gesicht]) -> [Gesicht] { let m = g.map(\.flaeche).max() ?? 0; return g.filter { $0.flaeche >= 0.3 * m && $0.flaeche >= 0.0015 } }
        func frueher(_ f: Gesicht) -> Double? { augenAlt([f.leftEye, f.rightEye].compactMap { $0 }, f.ciLeftClosed == true && f.ciRightClosed == true) }
        DispatchQueue.concurrentPerform(iterations: 6) { k in
            for i in stride(from: k, to: probe.count, by: 6) {
                let (u, a) = probe[i], n = autoreleasepool { analysiere(u) }, h = haupt(n.faces), g = haupt(a.faces)
                z.aendere { z in
                    func plus(_ s: String, _ d: Int) { z[s, default: 0] += d }
                    plus("Fotos", 1); plus("Gesichter vorher", a.faces.count); plus("Gesichter jetzt", n.faces.count); plus("Hauptgesichter vorher", g.count); plus("Hauptgesichter jetzt", h.count)
                    plus("verloren", a.faces.filter { f in !n.faces.contains { $0.trifft(f) } }.count)
                    plus("Augen zu vorher", g.filter { (frueher($0) ?? 1) < 0.35 }.count); plus("Augen zu jetzt", h.filter { (Serien.augen($0) ?? 1) < 0.35 }.count)
                    plus("Fotos mit Augen zu vorher", g.contains { (frueher($0) ?? 1) < 0.35 } ? 1 : 0); plus("Fotos mit Augen zu jetzt", h.contains { (Serien.augen($0) ?? 1) < 0.35 } ? 1 : 0)
                    plus("Core Image kennt das Gesicht vorher", g.filter { $0.ciSmile != nil }.count); plus("Core Image kennt das Gesicht jetzt", h.filter { $0.ciSmile != nil }.count)
                    plus("ohne Augenmass jetzt", h.filter { $0.leftEye == nil }.count)
                }
            }
        }
        for (k, v) in z.wert.sorted(by: { $0.key < $1.key }) { print("MESSUNG", k, v) }
        print("MESSUNG Sekunden", String(format: "%.1f", Date().timeIntervalSince(t)))
        #expect(z.wert["Gesichter jetzt"]! > z.wert["Gesichter vorher"]!)
    }
    private func augenAlt(_ v: [Double], _ zu: Bool) -> Double? { v.min().map { k in let e = max(0, min(1, ((v.reduce(0, +) / Double(v.count) + k) / 2 - 0.12) / 0.18)); return zu ? min(e, 0.25) : e } }
} }
