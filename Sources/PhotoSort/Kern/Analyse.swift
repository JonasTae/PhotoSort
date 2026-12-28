// Bildanalyse mit Apple Vision und Core Image. Läuft komplett auf dem Mac, nichts verlässt das Gerät.

import CoreImage
import Foundation
import ImageIO
import Kombinieren
import Vision

/// Bild auf feste Größe (gestreckt) in Graustufen bringen.
private func tinyGray(_ img: CGImage, w: Int, h: Int) -> [UInt8]? {
    var px = [UInt8](repeating: 0, count: w * h)
    let ok: Bool = px.withUnsafeMutableBytes { buf in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    return ok ? px : nil
}

private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

// MARK: Graustufen + Schärfe

private struct Gray { var px: [UInt8]; var w: Int; var h: Int }

private func grayscale(_ img: CGImage, maxSide: Int) -> Gray? {
    let scale = min(1.0, Double(maxSide) / Double(max(img.width, img.height)))
    let w = max(1, Int(Double(img.width) * scale)), h = max(1, Int(Double(img.height) * scale))
    var px = [UInt8](repeating: 0, count: w * h)
    let ok: Bool = px.withUnsafeMutableBytes { buf in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    return ok ? Gray(px: px, w: w, h: h) : nil
}

/// Varianz des Laplace-Operators im Bereich (Pixel, Ursprung oben links). Höher = schärfer.
private func laplaceVariance(_ g: Gray, x0: Int, y0: Int, x1: Int, y1: Int) -> Double {
    let xa = max(1, x0), ya = max(1, y0), xb = min(g.w - 2, x1), yb = min(g.h - 2, y1)
    guard xb > xa, yb > ya else { return 0 }
    var sum = 0.0, sum2 = 0.0, n = 0.0
    for y in ya...yb {
        let r = y * g.w
        for x in xa...xb {
            let c = Double(g.px[r + x])
            let l = Double(g.px[r + x - 1]) + Double(g.px[r + x + 1]) + Double(g.px[r - g.w + x]) + Double(g.px[r + g.w + x]) - 4 * c
            sum += l; sum2 += l * l; n += 1
        }
    }
    let mean = sum / n
    return sum2 / n - mean * mean
}

// MARK: Geometrie der Gesichtspunkte

private typealias P = CGPoint

private func farthestPair(_ pts: [P]) -> (P, P)? {
    guard pts.count >= 2 else { return nil }
    var best = (pts[0], pts[1]), bd = -1.0
    for i in 0..<pts.count { for j in (i + 1)..<pts.count {
        let d = hypot(pts[i].x - pts[j].x, pts[i].y - pts[j].y)
        if d > bd { bd = d; best = (pts[i], pts[j]) }
    } }
    return best
}

private func centroid(_ pts: [P]) -> P {
    let n = CGFloat(max(1, pts.count))
    return P(x: pts.reduce(0) { $0 + $1.x } / n, y: pts.reduce(0) { $0 + $1.y } / n)
}

/// Öffnung einer Kontur: Ausdehnung quer zur Verbindungslinie der äußersten Punkte, geteilt durch deren Abstand.
private func opening(_ pts: [P]) -> Double? {
    guard let (a, b) = farthestPair(pts) else { return nil }
    let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
    guard len > 0 else { return nil }
    var lo = 0.0, hi = 0.0
    for p in pts {
        let d = Double(((p.x - a.x) * dy - (p.y - a.y) * dx) / len)
        lo = min(lo, d); hi = max(hi, d)
    }
    return (hi - lo) / Double(len)
}

/// Augen, Mund und Lächeln aus einem Bild. `f` ist das Gesicht darin.
private func misst(_ cg: CGImage, _ f: VNFaceObservation, _ ci: [CIFaceFeature], _ fo: inout Gesicht) -> Bool {
    let size = CGSize(width: cg.width, height: cg.height), lmReq = VNDetectFaceLandmarksRequest()
    lmReq.inputFaceObservations = [f]
    try? VNImageRequestHandler(cgImage: cg).perform([lmReq])
    guard let o = lmReq.results?.first, let lm = o.landmarks else { return false }
    if let y = o.yaw ?? f.yaw { fo.yaw = y.doubleValue }
    if let r = o.roll ?? f.roll { fo.roll = r.doubleValue }
    let le = lm.leftEye?.pointsInImage(imageSize: size) ?? [], re = lm.rightEye?.pointsInImage(imageSize: size) ?? []
    fo.leftEye = opening(le); fo.rightEye = opening(re)
    let outer = lm.outerLips?.pointsInImage(imageSize: size) ?? [], inner = lm.innerLips?.pointsInImage(imageSize: size) ?? []
    if let (c1, c2) = farthestPair(outer), !le.isEmpty, !re.isEmpty {
        let mouthW = Double(hypot(c2.x - c1.x, c2.y - c1.y)), ec1 = centroid(le), ec2 = centroid(re)
        let eyeDist = Double(hypot(ec2.x - ec1.x, ec2.y - ec1.y)), mc = centroid(outer), eyeMid = P(x: (ec1.x + ec2.x) / 2, y: (ec1.y + ec2.y) / 2)
        // „Oben“ im Gesicht ist die Richtung vom Mund zu den Augen
        var ux = Double(eyeMid.x - mc.x), uy = Double(eyeMid.y - mc.y); let ul = hypot(ux, uy)
        if ul > 0 && mouthW > 0 {
            ux /= ul; uy /= ul
            let cornerMid = P(x: (c1.x + c2.x) / 2, y: (c1.y + c2.y) / 2)
            fo.smileCurve = (Double(cornerMid.x - mc.x) * ux + Double(cornerMid.y - mc.y) * uy) / mouthW
        }
        if eyeDist > 0 { fo.mouthWidth = mouthW / eyeDist }
        // Höhe der Innenlippen im Verhältnis zur Mundbreite
        if let o = opening(inner), mouthW > 0, let (i1, i2) = farthestPair(inner) { fo.mouthOpen = o * Double(hypot(i2.x - i1.x, i2.y - i1.y)) / mouthW }
    }
    // Core Image rechnet in Pixeln, Ursprung unten links
    let b = f.boundingBox, r = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
    func gemeinsam(_ c: CIFaceFeature) -> Double { let s = c.bounds.intersection(r); return s.isNull ? 0 : s.width * s.height }
    if let c = ci.max(by: { gemeinsam($0) < gemeinsam($1) }), gemeinsam(c) > 0.3 * r.width * r.height { fo.ciSmile = c.hasSmile; fo.ciLeftClosed = c.leftEyeClosed; fo.ciRightClosed = c.rightEyeClosed }
    return true
}

private func analyseFaces(cg: CGImage, gray: Gray) -> [Gesicht] {
    guard let faces = try? Gesichtsfinder.suche(cg), !faces.isEmpty else { return [] }
    // Die Güte vergleicht Vision am ganzen Foto, damit sie für alle Gesichter dasselbe bedeutet
    let guete = VNDetectFaceCaptureQualityRequest(); guete.inputFaceObservations = faces
    try? VNImageRequestHandler(cgImage: cg).perform([guete])
    let detector = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    func ci(_ b: CGImage) -> [CIFaceFeature] { (detector?.features(in: CIImage(cgImage: b), options: [CIDetectorSmile: true, CIDetectorEyeBlink: true]) ?? []).compactMap { $0 as? CIFaceFeature } }
    lazy var ciGanz = ci(cg)
    return faces.map { f in
        let bb = f.boundingBox                   // im Verhältnis zur Bildgröße, Ursprung unten links
        var fo = Gesicht(x: Double(bb.minX), y: Double(1 - bb.maxY), w: Double(bb.width), h: Double(bb.height))
        if let q = guete.results?.first(where: { $0.uuid == f.uuid })?.faceCaptureQuality { fo.quality = Double(q) }
        if let y = f.yaw { fo.yaw = y.doubleValue }
        if let r = f.roll { fo.roll = r.doubleValue }
        // Aus der Nähe sind Augen und Mund genauer zu sehen. Klappt das nicht, gilt das ganze Foto.
        var gemessen = false
        if let n = Gesichtsfinder.ausDerNaehe(cg, bb) { gemessen = misst(n.bild, n.gesicht, ci(n.bild), &fo) }
        if !gemessen { _ = misst(cg, f, ciGanz, &fo) }

        // Schärfe im Gesicht (Graustufenbild, Ursprung oben links)
        let gx0 = Int(bb.minX * CGFloat(gray.w)), gx1 = Int(bb.maxX * CGFloat(gray.w))
        let gy0 = Int((1 - bb.maxY) * CGFloat(gray.h)), gy1 = Int((1 - bb.minY) * CGFloat(gray.h))
        fo.sharp = laplaceVariance(gray, x0: gx0, y0: gy0, x1: gx1, y1: gy1)
        return fo
    }
}

private func featurePrint(_ cg: CGImage) -> [Float]? {
    let req = VNGenerateImageFeaturePrintRequest()
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    guard (try? handler.perform([req])) != nil, let obs = req.results?.first else { return nil }
    guard obs.elementType == .float else { return nil }
    let n = obs.elementCount
    return obs.data.withUnsafeBytes { raw in
        Array(raw.bindMemory(to: Float.self).prefix(n)).map { ($0 * 10000).rounded() / 10000 }
    }
}

func analysiere(_ url: URL) -> Bildanalyse {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        return Bildanalyse(ok: false, error: "Bild nicht lesbar")
    }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceThumbnailMaxPixelSize: 2048]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
        return Bildanalyse(ok: false, error: "Bild nicht dekodierbar")
    }
    var o = Bildanalyse()
    o.width = cg.width; o.height = cg.height
    if let g = grayscale(cg, maxSide: 1024) {
        o.sharp = laplaceVariance(g, x0: 0, y0: 0, x1: g.w, y1: g.h)
        var s = 0.0, clip = 0
        for p in g.px { s += Double(p); if p < 6 || p > 249 { clip += 1 } }
        o.brightness = s / Double(g.px.count) / 255
        o.clipped = Double(clip) / Double(g.px.count)
        o.faces = analyseFaces(cg: cg, gray: g)
    }
    o.fp = featurePrint(cg)
    if let m = tinyGray(cg, w: 24, h: 24) { o.mini = hex(m) }
    if let d = tinyGray(cg, w: 9, h: 8) {
        var bits = [UInt8](repeating: 0, count: 8)
        for y in 0..<8 { for x in 0..<8 where d[y * 9 + x] > d[y * 9 + x + 1] { bits[y] |= UInt8(1 << x) } }
        o.dhash = hex(bits)
    }
    return o
}
