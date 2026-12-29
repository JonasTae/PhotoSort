import CoreML
import CoreGraphics
import Foundation
import simd

/// Wer ist es? Ein kleines Netz (SFace, liegt der App bei) macht aus einem Gesicht 128 Zahlen, die sich bei derselben Person gleichen.
/// Gerechnet wird nur auf diesem Mac, gespeichert wird davon nichts.
enum Wiedererkennen {
    /// An echten Vorschaubildern gemessen, sicher fremde Gesichter gegen sicher gleiche: Ab `sicher` kam 1 von 1000 fremden durch und 9 von 10 richtigen blieben.
    static let sicher = 0.45
    /// Reicht, wenn das Gesicht auch an der Stelle sitzt, an der die Person in der Serie zu erwarten ist: 2 von 100 fremden, bevor der Ort zählt
    static let amPlatz = 0.36
    /// Gleicht das Gesicht jemand anderem auf dem Foto um so viel mehr, ist es der andere. Das trennt Geschwister.
    static let abstand = 0.1

    typealias Merkmal = [Float]
    /// 1 gleich, um 0 ohne Zusammenhang
    static func gleicht(_ a: Merkmal, _ b: Merkmal) -> Double { Double(zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }) }

    /// nil, wenn das Gesicht zu klein ist oder das Netz fehlt
    static func merkmal(_ b: CGImage, _ g: Gesicht) -> Merkmal? {
        guard let netz, g.breite >= 24, g.augen.count == 2, winkel(g.mund).count == 2, let a = gerade(b, g, spiegel: false), let c = gerade(b, g, spiegel: true) else { return nil }
        // Mit dem Spiegelbild zusammen stört eine Kopfdrehung weniger
        guard let x = netz.rechne(a), let y = netz.rechne(c) else { return nil }
        let s = zip(x, y).map { $0 + $1 }, l = s.reduce(0) { $0 + $1 * $1 }.squareRoot(); return l > 0 ? s.map { $0 / l } : nil
    }

    /// Welches Gesicht aus `b` ist welche Person aus `a`? Ergebnis je Person: Stelle in `b` und ob es sicher ist.
    /// `platz`: wo die Person nach der Aufstellung zu erwarten ist. Lässt sich ein Gesicht nicht vergleichen, zählt nur der Platz.
    static func ordne(_ a: [Merkmal?], _ b: [Merkmal?], platz: [Int?]) -> [(stelle: Int, sicher: Bool)?] {
        var paare: [(Double, Int, Int, Bool)] = []
        for (i, x) in a.enumerated() { for (j, y) in b.enumerated() {
            let hier = platz[i] == j
            guard let x, let y else { if hier { paare.append((0, i, j, false)) }; continue }
            let v = gleicht(x, y); guard v >= (hier ? amPlatz : sicher) else { continue }
            if a.enumerated().contains(where: { k, z in k != i && z.map { gleicht($0, y) > v + abstand } == true }) { continue }
            paare.append((v + (hier ? abstand : 0), i, j, v >= sicher))
        } }
        var r: [(stelle: Int, sicher: Bool)?] = a.map { _ in nil }, belegt = Set<Int>()
        for (_, i, j, s) in paare.sorted(by: { $0.0 > $1.0 }) where r[i] == nil && !belegt.contains(j) { r[i] = (j, s); belegt.insert(j) }
        return r
    }

    /// Das Gesicht aufrecht und immer gleich groß: Augen und Mundwinkel kommen auf die Plätze, mit denen das Netz gelernt hat
    private static func gerade(_ b: CGImage, _ g: Gesicht, spiegel: Bool) -> CVPixelBuffer? {
        let um = g.rahmen.insetBy(dx: -0.8 * g.breite, dy: -0.8 * g.breite).intersection(CGRect(x: 0, y: 0, width: b.width, height: b.height)).integral
        guard !um.isEmpty, let c = b.cropping(to: um) else { return nil }
        let m = winkel(g.mund), von = [schwerpunkt(g.augen[0]), schwerpunkt(g.augen[1]), m[0], m[1]].map { $0 - P(um.minX, um.minY) }
        let nach = [P(38.2946, 51.6963), P(73.5318, 51.5014), P(41.5493, 92.3655), P(70.7299, 92.2041)], p = schwerpunkt(von), q = schwerpunkt(nach)
        var x = 0.0, y = 0.0, n = 0.0
        for (s, t) in zip(von, nach) { let u = s - p, v = t - q; x += simd_dot(u, v); y += u.x * v.y - u.y * v.x; n += simd_length_squared(u) }
        guard n > 0 else { return nil }; x /= n; y /= n
        var puffer: CVPixelBuffer?; CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA, nil, &puffer)
        guard let z = puffer else { return nil }; CVPixelBufferLockBaseAddress(z, []); defer { CVPixelBufferUnlockBaseAddress(z, []) }
        guard let k = CGContext(data: CVPixelBufferGetBaseAddress(z), width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(z), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        k.interpolationQuality = .high; k.setFillColor(gray: 0, alpha: 1); k.fill(CGRect(x: 0, y: 0, width: 112, height: 112))
        if spiegel { k.translateBy(x: 112, y: 0); k.scaleBy(x: -1, y: 1) }
        k.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 112))
        k.concatenate(CGAffineTransform(a: x, b: y, c: -y, d: x, tx: q.x - x * p.x + y * p.y, ty: q.y - y * p.x - x * p.y))
        k.translateBy(x: 0, y: Double(c.height)); k.scaleBy(x: 1, y: -1); k.draw(c, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return z
    }

    private static let netz: Netz? = {
        var ort = Bundle.main.url(forResource: "SFace", withExtension: "mlmodelc")
        #if DEBUG
        // Tests laufen ohne App, dann wird es aus dem Quellordner übersetzt
        if ort == nil { ort = try? MLModel.compileModel(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Bau/SFace.mlpackage").standardizedFileURL) }
        #endif
        let c = MLModelConfiguration(); c.computeUnits = .cpuOnly        // so klein, dass das Laden auf die Neural Engine länger dauert als das Rechnen
        return ort.flatMap { try? MLModel(contentsOf: $0, configuration: c) }.map(Netz.init)
    }()
    private final class Netz: @unchecked Sendable {
        private let modell: MLModel, schloss = NSLock()
        init(_ m: MLModel) { modell = m }
        func rechne(_ p: CVPixelBuffer) -> Merkmal? {
            schloss.lock(); defer { schloss.unlock() }
            guard let e = try? MLDictionaryFeatureProvider(dictionary: ["gesicht": p]), let m = try? modell.prediction(from: e).featureValue(for: "merkmal")?.multiArrayValue else { return nil }
            return (0..<m.count).map { m[$0].floatValue }
        }
    }
}
