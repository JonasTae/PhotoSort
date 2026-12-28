import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoSort

/// Künstliche Fotos: Landschaft mit gezeichneten Personen, je Serie eine andere Szene
enum Testbilder {
    static func bild(szene: Int, variante: Int, breite: Int = 1200, hoehe: Int = 800, personen: Int = 0) -> (CGImage, [Gesicht]) {
        let W = Double(breite), H = Double(hoehe)
        let c = CGContext(data: nil, width: breite, height: hoehe, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1)
        var z = UInt64(szene * 7919 + 13)
        func zufall() -> Double { z = z &* 6364136223846793005 &+ 1442695040888963407; return Double(z >> 33) / Double(UInt64(1) << 31) }
        let t = Double(szene) * 0.17
        func farbe(_ h: Double, _ s: Double, _ l: Double) -> CGColor {
            func k(_ n: Double) -> Double { let k = (n + h.truncatingRemainder(dividingBy: 1) * 12).truncatingRemainder(dividingBy: 12); return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1)) }
            return CGColor(srgbRed: k(0), green: k(8), blue: k(4), alpha: 1)
        }
        c.setFillColor(farbe(0.52 + t, 0.5, 0.78)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        c.setFillColor(farbe(0.12, 0.9, 0.8)); let sx = zufall() * W; c.fillEllipse(in: CGRect(x: sx, y: H * 0.1, width: H * 0.14, height: H * 0.14))
        for i in 0..<3 {
            c.setFillColor(farbe(0.3 + t + Double(i) * 0.05, 0.35, 0.6 - Double(i) * 0.12)); c.move(to: CGPoint(x: 0, y: H))
            for x in stride(from: 0.0, through: 1.0, by: 0.1) { c.addLine(to: CGPoint(x: x * W, y: H * (0.45 + Double(i) * 0.13 + zufall() * 0.12))) }
            c.addLine(to: CGPoint(x: W, y: H)); c.fillPath()
        }
        for _ in 0..<60 { c.setFillColor(farbe(zufall(), 0.6, 0.5)); let r = 4 + zufall() * 10; c.fillEllipse(in: CGRect(x: zufall() * W, y: H * (0.75 + zufall() * 0.25), width: r, height: r)) }
        var g: [Gesicht] = []
        for p in 0..<personen {
            let r = min(W, H) * 0.13, x = W * (Double(p) + 1) / Double(personen + 1) + Double(variante) * 6, y = H * 0.42, laechelt = (variante + p) % 3 != 1, zu = (variante + p) % 4 == 3
            c.setFillColor(farbe(0.6 + Double(p) * 0.23, 0.55, 0.5)); c.fill(CGRect(x: x - r * 1.3, y: y + r * 0.95, width: r * 2.6, height: H))
            c.setFillColor(farbe(0.07, 0.6, 0.3)); c.fillEllipse(in: CGRect(x: x - r * 1.1, y: y - r * 1.3, width: r * 2.2, height: r * 2.2))
            c.setFillColor(farbe(0.075, 0.65, 0.78)); c.fillEllipse(in: CGRect(x: x - r * 0.9, y: y - r, width: r * 1.8, height: r * 2.1))
            c.setStrokeColor(farbe(0.05, 0.4, 0.2)); c.setLineWidth(r * 0.07); c.setLineCap(.round)
            for s in [-1.0, 1.0] {
                if zu { c.move(to: CGPoint(x: x + s * r * 0.36 - r * 0.14, y: y - r * 0.1)); c.addLine(to: CGPoint(x: x + s * r * 0.36 + r * 0.14, y: y - r * 0.1)); c.strokePath() }
                else { c.setFillColor(farbe(0.05, 0.4, 0.2)); c.fillEllipse(in: CGRect(x: x + s * r * 0.36 - r * 0.1, y: y - r * 0.2, width: r * 0.2, height: r * 0.2)) }
            }
            c.move(to: CGPoint(x: x - r * 0.38, y: y + r * 0.42)); c.addQuadCurve(to: CGPoint(x: x + r * 0.38, y: y + r * 0.42), control: CGPoint(x: x, y: y + r * (laechelt ? 0.85 : 0.4))); c.strokePath()
            g.append(Gesicht(x: (x - r * 0.9) / W, y: (y - r) / H, w: r * 1.8 / W, h: r * 2.1 / H, quality: 0.5 + zufall() * 0.3, leftEye: zu ? 0.08 : 0.34, rightEye: zu ? 0.08 : 0.34, smileCurve: laechelt ? 0.18 : 0, mouthWidth: laechelt ? 0.95 : 0.7, mouthOpen: 0.05, ciSmile: laechelt, ciLeftClosed: zu, ciRightClosed: zu, yaw: 0, roll: 0, sharp: 60))
        }
        return (c.makeImage()!, g)
    }

    static func schreibe(_ b: CGImage, _ url: URL, zeit: String, richtung: Int = 1) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let z = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(z, b, [kCGImageDestinationLossyCompressionQuality: 0.9, kCGImagePropertyOrientation: richtung,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: zeit]] as CFDictionary)
        guard CGImageDestinationFinalize(z) else { throw Fehler("Testbild nicht geschrieben") }
    }

    /// Serien aus je `n` ähnlichen Fotos, dazu Einzelfotos. Liefert die gezeichneten Gesichter je Dateiname.
    @discardableResult static func ordner(_ ziel: URL, serien: [Int], einzelne: Int = 2, hoch: Set<Int> = [], personen: Int = 0, schutz: Bool = false) throws -> [String: [Gesicht]] {
        var r: [String: [Gesicht]] = [:], nr = 1
        func zeit(_ s: Int, _ v: Int) -> String { String(format: "2025:07:%02d %02d:%02d:%02d", 10 + s / 4, 9 + s % 4 * 3, 12, v * 4) }
        for (s, n) in (serien + Array(repeating: 1, count: einzelne)).enumerated() {
            for v in 0..<n {
                let h = hoch.contains(s), (b, g) = bild(szene: s, variante: v, breite: h ? 900 : 1350, hoehe: h ? 1200 : 900, personen: personen == 0 ? 0 : s % personen + 1)
                let name = schutz && s == 1 && v == 0 ? "Muster_\(nr).jpg" : String(format: "IMG_%04d.jpg", nr); nr += 1
                try schreibe(b, ziel.appendingPathComponent(name), zeit: zeit(s, v)); r[name] = g
            }
        }
        return r
    }
}
