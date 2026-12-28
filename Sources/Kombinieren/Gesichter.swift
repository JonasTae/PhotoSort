import CoreImage
import Foundation
import Vision
import simd

/// Ein gefundenes Gesicht, alle Punkte in Pixeln des ganzen Fotos
struct Gesicht: Sendable {
    var rahmen: CGRect
    var augen: [[P]] = [], brauen: [P] = [], nase: [P] = [], mund: [P] = [], kontur: [P] = []
    var offen = 0.0              // 0 zu, 1 offen, gleiche Rechnung wie in PhotoSort
    var gier = 0.0, guete = 0.0
    var mitte: P { P(rahmen.midX, rahmen.midY) }
    var breite: Double { rahmen.width }
}

func schwerpunkt(_ p: [P]) -> P { p.reduce(.zero, +) / Double(max(1, p.count)) }
private func enden(_ p: [P]) -> (P, P)? {
    guard p.count > 1 else { return nil }
    var b = (p[0], p[1]), d = -1.0
    for i in p.indices { for j in p.indices.dropFirst(i + 1) { let e = simd_distance(p[i], p[j]); if e > d { d = e; b = (p[i], p[j]) } } }
    return b
}
/// Augenwinkel: bleiben beim Blinzeln, wo sie sind
func winkel(_ auge: [P]) -> [P] { enden(auge).map { $0.0.x < $0.1.x ? [$0.0, $0.1] : [$0.1, $0.0] } ?? [] }
private func oeffnung(_ p: [P]) -> Double? {
    guard let (a, b) = enden(p) else { return nil }
    let d = b - a, l = simd_length(d); guard l > 0 else { return nil }
    let q = p.map { (($0.x - a.x) * d.y - ($0.y - a.y) * d.x) / l }
    return (q.max()! - q.min()!) / l
}

/// Alle Gesichter von links nach rechts. Leute im Hintergrund bleiben außen vor, wie in PhotoSort, außer mit `alle`.
func findeGesichter(_ bild: CGImage, alle: Bool = false) throws -> [Gesicht] {
    // Zum Suchen reichen 3000 Pixel, die Punkte gelten danach fürs ganze Foto
    let W = Double(bild.width), H = Double(bild.height), m = min(1, 3000 / max(W, H))
    let g = try erkenne(m < 1 ? skaliert(bild, m) : bild, CGRect(x: 0, y: 0, width: W, height: H), gruendlich: true).sorted { $0.rahmen.midX < $1.rahmen.midX }
    let groesste = g.map { $0.rahmen.width * $0.rahmen.height }.max() ?? 0
    return alle ? g : g.filter { let a = $0.rahmen.width * $0.rahmen.height; return a >= 0.3 * groesste && a >= 0.0015 * W * H }
}

/// Das eine Gesicht an dieser Stelle, auch ein kleines. Übersieht Vision es, werden die Gesichtspunkte trotzdem in den Rahmen gelegt.
func findeGesicht(_ bild: CGImage, bei r: CGRect, erzwungen: Bool = true) throws -> Gesicht? {
    let aus = r.insetBy(dx: -r.width * 0.9, dy: -r.height * 0.9).intersection(CGRect(x: 0, y: 0, width: bild.width, height: bild.height)).integral
    guard r.width > 8, r.height > 8, aus.width > 16, aus.height > 16, let c = bild.cropping(to: aus) else { return nil }
    let m = max(0.05, min(4, 320 / r.width)), b = skaliert(c, m)
    func gleich(_ q: CGRect) -> Double { let s = q.intersection(r); return s.isNull ? 0 : s.width * s.height / (q.width * q.height + r.width * r.height - s.width * s.height) }
    if let g = try erkenne(b, aus).max(by: { gleich($0.rahmen) < gleich($1.rahmen) }), gleich(g.rahmen) > 0.2 { return g }
    guard erzwungen else { return nil }
    return try erkenne(b, aus, vorgabe: CGRect(x: (r.minX - aus.minX) / aus.width, y: 1 - (r.maxY - aus.minY) / aus.height, width: r.width / aus.width, height: r.height / aus.height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))).first
}

func skaliert(_ b: CGImage, _ m: Double) -> CGImage {
    guard abs(m - 1) > 0.01, let c = CGContext(data: nil, width: max(1, Int(Double(b.width) * m)), height: max(1, Int(Double(b.height) * m)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return b }
    c.interpolationQuality = .high; c.draw(b, in: CGRect(x: 0, y: 0, width: c.width, height: c.height)); return c.makeImage() ?? b
}

/// `b` zeigt den Ausschnitt `aus` des ganzen Fotos. `vorgabe`: Rahmen wie bei Vision (0 bis 1, von unten), wenn nicht gesucht werden soll
private func erkenne(_ b: CGImage, _ aus: CGRect, vorgabe: CGRect? = nil, gruendlich: Bool = false) throws -> [Gesicht] {
    let W = Double(aus.width), H = Double(aus.height), h = VNImageRequestHandler(cgImage: b), guete = VNDetectFaceCaptureQualityRequest(), punkte = VNDetectFaceLandmarksRequest()
    if let vorgabe { guete.inputFaceObservations = [VNFaceObservation(boundingBox: vorgabe)] }
    if gruendlich { let f = try Gesichtsfinder.suche(b); if f.isEmpty { return [] }; guete.inputFaceObservations = f }
    try h.perform([guete])
    punkte.inputFaceObservations = vorgabe.map { [VNFaceObservation(boundingBox: $0)] } ?? guete.results
    if punkte.inputFaceObservations?.isEmpty != false { return [] }
    try h.perform([punkte])
    let ci = (CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: CIImage(cgImage: b), options: [CIDetectorEyeBlink: true]) ?? []).compactMap { $0 as? CIFaceFeature }
    return (punkte.results ?? []).compactMap { f in
        guard let l = f.landmarks else { return nil }
        func p(_ r: VNFaceLandmarkRegion2D?) -> [P] { (r?.pointsInImage(imageSize: CGSize(width: W, height: H)) ?? []).map { P($0.x + aus.minX, H - $0.y + aus.minY) } }
        let q = f.boundingBox
        var g = Gesicht(rahmen: CGRect(x: q.minX * W + aus.minX, y: (1 - q.maxY) * H + aus.minY, width: q.width * W, height: q.height * H))
        g.augen = [p(l.leftEye), p(l.rightEye)].sorted { schwerpunkt($0).x < schwerpunkt($1).x }
        g.brauen = p(l.leftEyebrow) + p(l.rightEyebrow); g.nase = p(l.nose) + p(l.noseCrest); g.mund = p(l.outerLips); g.kontur = p(l.faceContour)
        let o = g.augen.compactMap(oeffnung)
        guard o.count == 2, !g.nase.isEmpty, !g.mund.isEmpty, g.kontur.count > 4, !g.brauen.isEmpty else { return nil }
        let r = CGRect(x: q.minX * Double(b.width), y: q.minY * Double(b.height), width: q.width * Double(b.width), height: q.height * Double(b.height))
        let c = ci.first { let s = $0.bounds.intersection(r); return !s.isNull && s.width * s.height > 0.3 * r.width * r.height }
        g.offen = augenOffen(o, zu: c.flatMap { $0.leftEyeClosed == $0.rightEyeClosed ? $0.leftEyeClosed : nil }) ?? 0
        g.gier = f.yaw?.doubleValue ?? 0
        g.guete = Double((guete.results ?? []).first { $0.uuid == f.uuid }?.faceCaptureQuality ?? f.faceCaptureQuality ?? 0)
        return g
    }
}

/// Wer ist wer? Nimmt an, dass sich alle zwischen zwei Aufnahmen ähnlich verschoben haben. Ergebnis je Gesicht in `a`: Stelle in `b`.
func ordneZu(_ a: [Gesicht], _ b: [Gesicht]) -> [Int?] {
    var beste: (kosten: Double, wahl: [Int?]) = (.infinity, a.map { _ in nil })
    for x in a { for y in b {
        let m = y.breite / x.breite, weg = y.mitte - x.mitte
        guard m > 0.7, m < 1.4, simd_length(weg) < 2 * x.breite else { continue }
        var paare: [(Double, Int, Int)] = []
        for (i, p) in a.enumerated() { for (j, q) in b.enumerated() {
            let d = simd_distance(y.mitte + (p.mitte - x.mitte) * m, q.mitte) / q.breite, s = q.breite / p.breite / m
            if d < 0.7, s > 0.75, s < 1.33 { paare.append((d, i, j)) }
        } }
        var wahl: [Int?] = a.map { _ in nil }, belegt = Set<Int>(), k = simd_length(weg) / x.breite * 0.05
        for (d, i, j) in paare.sorted(by: { $0.0 < $1.0 }) where wahl[i] == nil && !belegt.contains(j) { wahl[i] = j; belegt.insert(j); k += d - 1 }
        if k < beste.kosten { beste = (k, wahl) }
    } }
    return beste.wahl
}
