import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

/// Die Übersetzungen liefert die App mit, der deutsche Text ist der Schlüssel
func L(_ text: String.LocalizationValue) -> String { String(localized: text) }
struct Fehler: LocalizedError { var errorDescription: String?; init(_ t: String.LocalizationValue) { errorDescription = L(t) } }
typealias P = SIMD2<Double>
typealias F4 = SIMD4<Float>

/// Dekodiertes Foto in voller Auflösung, aufrecht. Koordinaten: Ursprung oben links, Pixel i reicht von i bis i + 1.
final class Pixel: @unchecked Sendable {
    let w: Int, h: Int, raum: CGColorSpace
    private let speicher: UnsafeMutablePointer<UInt8>
    init(_ b: CGImage, _ raum: CGColorSpace) throws {
        (w, h, self.raum) = (b.width, b.height, raum)
        speicher = .allocate(capacity: w * h * 4)
        guard let c = Self.flaeche(speicher, w, h, raum) else { speicher.deallocate(); throw Fehler("Das Foto ließ sich nicht dekodieren.") }
        c.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    init(kopie p: Pixel) { (w, h, raum) = (p.w, p.h, p.raum); speicher = .allocate(capacity: w * h * 4); speicher.update(from: p.speicher, count: w * h * 4) }
    deinit { speicher.deallocate() }
    private static func flaeche(_ s: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ raum: CGColorSpace) -> CGContext? {
        CGContext(data: s, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: raum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
    func bild() -> CGImage { Self.flaeche(speicher, w, h, raum)!.makeImage()! }

    /// Ausschnitt als Kommazahlen. Je `k` × `k` Pixel werden gemittelt.
    func feld(_ r: CGRect, _ k: Int) -> Feld {
        let x0 = max(0, Int(r.minX.rounded(.down))), y0 = max(0, Int(r.minY.rounded(.down)))
        let nw = max(1, (min(w, Int(r.maxX.rounded(.up))) - x0) / k), nh = max(1, (min(h, Int(r.maxY.rounded(.up))) - y0) / k)
        var f = Feld(x0: x0, y0: y0, k: k, w: nw, h: nh, px: Array(repeating: .zero, count: nw * nh))
        let teil = 1 / Float(k * k * 255), s = speicher, breite = w, wMax = w - 1, hMax = h - 1
        f.px.withUnsafeMutableBufferPointer { z in
            nonisolated(unsafe) let z = z
            DispatchQueue.concurrentPerform(iterations: nh) { j in
                for i in 0..<nw {
                    var a = 0, b = 0, c = 0
                    for v in 0..<k { let y = min(hMax, y0 + j * k + v); for u in 0..<k { let o = (y * breite + min(wMax, x0 + i * k + u)) * 4; a += Int(s[o]); b += Int(s[o + 1]); c += Int(s[o + 2]) } }
                    z[j * nw + i] = F4(Float(a), Float(b), Float(c), 0) * teil
                }
            }
        }
        return f
    }
    /// Flicken einblenden, Deckkraft im vierten Wert
    func blende(_ f: Feld) {
        for j in 0..<f.h { let y = f.y0 + j; guard y >= 0, y < h else { continue }
            for i in 0..<f.w { let x = f.x0 + i, q = f.px[j * f.w + i]; guard q.w > 0, x >= 0, x < w else { continue }
                let o = (y * w + x) * 4
                for n in 0..<3 { speicher[o + n] = UInt8(max(0, min(255, Float(speicher[o + n]) * (1 - q.w) + q[n] * 255 * q.w + 0.5))) }
            } }
    }
}

struct Feld: Sendable {
    var x0: Int, y0: Int, k: Int, w: Int, h: Int
    var px: [F4]
    func ort(_ i: Int, _ j: Int) -> P { P(Double(x0) + (Double(i) + 0.5) * Double(k), Double(y0) + (Double(j) + 0.5) * Double(k)) }
    func enthaelt(_ p: P) -> Bool { p.x > Double(x0) && p.y > Double(y0) && p.x < Double(x0 + w * k) && p.y < Double(y0 + h * k) }
    @inline(__always) private func punkt(_ i: Int, _ j: Int) -> F4 { px[max(0, min(h - 1, j)) * w + max(0, min(w - 1, i))] }
    /// Wert an einer Stelle des ganzen Fotos, linear gemischt
    @inline(__always) func wert(_ p: P) -> F4 {
        let u = (p.x - Double(x0)) / Double(k) - 0.5, v = (p.y - Double(y0)) / Double(k) - 0.5, i = Int(u.rounded(.down)), j = Int(v.rounded(.down)), a = Float(u - Double(i)), b = Float(v - Double(j))
        return (punkt(i, j) * (1 - a) + punkt(i + 1, j) * a) * (1 - b) + (punkt(i, j + 1) * (1 - a) + punkt(i + 1, j + 1) * a) * b
    }
    /// Weichgezeichnet über etwa `r` Pixel des ganzen Fotos: dreimal der Mittelwert der Umgebung. Der vierte Wert zählt als Gewicht.
    func weich(_ r: Double) -> Feld {
        let n = max(1, Int((r / Double(k)).rounded())), teil = 1 / Float(2 * n + 1), (w, h) = (w, h); var f = self, g = self
        f.px.withUnsafeMutableBufferPointer { a in g.px.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let a = a, b = b
            for _ in 0..<3 {
                DispatchQueue.concurrentPerform(iterations: h) { j in
                    let o = j * w; var s = F4.zero; for i in 0..<min(n, w) { s += a[o + i] }
                    for i in 0..<w { if i + n < w { s += a[o + i + n] }; if i > n { s -= a[o + i - n - 1] }; b[o + i] = s * teil }
                }
                // Senkrecht in schmalen Streifen, Zeile für Zeile, das schont den Speicher
                DispatchQueue.concurrentPerform(iterations: (w + 63) / 64) { q in
                    let von = q * 64, bis = min(w, von + 64)
                    withUnsafeTemporaryAllocation(of: F4.self, capacity: 64) { s in
                        s.initialize(repeating: .zero)
                        for j in 0..<min(n, h) { for i in von..<bis { s[i - von] += b[j * w + i] } }
                        for j in 0..<h { for i in von..<bis {
                            if j + n < h { s[i - von] += b[(j + n) * w + i] }; if j > n { s[i - von] -= b[(j - n - 1) * w + i] }
                            a[j * w + i] = s[i - von] * teil
                        } }
                    }
                }
            }
        } }
        return f
    }
    /// Nur die Zeichnung: Helligkeit im Verhältnis zur Umgebung. Licht und Schatten fallen heraus.
    func zeichnung(_ r: Double) -> Feld {
        var f = self; for i in f.px.indices { let v = Float(hell(f.px[i])); f.px[i] = F4(v, v, v, 1) }
        let m = f.weich(r); for i in f.px.indices { let u = m.px[i].x / max(0.01, m.px[i].w), v = (f.px[i].x - u) / (u + 0.08); f.px[i] = F4(v, v, v, 0) }
        return f
    }
    /// Kubisch, damit das eingesetzte Gesicht nicht weicher wird
    @inline(__always) func scharf(_ p: P) -> F4 {
        let u = (p.x - Double(x0)) / Double(k) - 0.5, v = (p.y - Double(y0)) / Double(k) - 0.5, i = Int(u.rounded(.down)), j = Int(v.rounded(.down))
        func g(_ t: Float) -> F4 { let t2 = t * t, t3 = t2 * t; return F4(-0.5 * t + t2 - 0.5 * t3, 1 - 2.5 * t2 + 1.5 * t3, 0.5 * t + 2 * t2 - 1.5 * t3, -0.5 * t2 + 0.5 * t3) }
        let a = g(Float(u - Double(i))), b = g(Float(v - Double(j)))
        var s = F4.zero
        for n in 0..<4 { let y = j + n - 1; s += (punkt(i - 1, y) * a.x + punkt(i, y) * a.y + punkt(i + 1, y) * a.z + punkt(i + 2, y) * a.w) * b[n] }
        return s
    }
}
@inline(__always) func hell(_ c: F4) -> Double { Double(c.x * 0.299 + c.y * 0.587 + c.z * 0.114) }

// MARK: Lesen und Schreiben

public enum Datei {
    public static func lies(_ url: URL) throws -> CGImage {
        guard let q = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Fehler("„\(url.lastPathComponent)“ ist nicht lesbar.") }
        let n = CGImageSourceGetPrimaryImageIndex(q), e = CGImageSourceCopyPropertiesAtIndex(q, n, nil) as? [CFString: Any] ?? [:]
        let seite = max(e[kCGImagePropertyPixelWidth] as? Int ?? 0, e[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard seite > 0, let b = CGImageSourceCreateThumbnailAtIndex(q, n, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: seite, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw Fehler("„\(url.lastPathComponent)“ ist kein lesbares Foto.") }
        return b
    }
    /// Neues Foto mit Aufnahmezeit und Ort der Vorlage. Es ist als zusammengesetzt gekennzeichnet und überschreibt nie etwas.
    public static func schreibe(_ b: CGImage, _ ziel: URL, wie vorlage: URL?) throws {
        if FileManager.default.fileExists(atPath: ziel.path) { throw Fehler("„\(ziel.lastPathComponent)“ gibt es schon.") }
        var e: [CFString: Any] = [:]
        if let v = vorlage, let q = CGImageSourceCreateWithURL(v as CFURL, nil), let a = CGImageSourceCopyPropertiesAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), nil) as? [CFString: Any] {
            for k in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary] { if let d = a[k] { e[k] = d } }
        }
        if var t = e[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { t[kCGImagePropertyTIFFOrientation] = 1; e[kCGImagePropertyTIFFDictionary] = t }
        e[kCGImagePropertyOrientation] = 1
        e[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCExtDigitalSourceType: "http://cv.iptc.org/newscodes/digitalsourcetype/compositeCapture"]
        e[kCGImageDestinationLossyCompressionQuality] = 0.95
        guard let z = CGImageDestinationCreateWithURL(ziel as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Fehler("Dorthin lässt sich nicht schreiben.") }
        CGImageDestinationAddImage(z, b, e as CFDictionary)
        guard CGImageDestinationFinalize(z) else { throw Fehler("Das Foto ließ sich nicht speichern.") }
    }
}
