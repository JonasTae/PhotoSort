import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Gezeichnete Fotos zum Ausprobieren. Sie liegen als gewöhnlicher Ordner im Datenordner, damit alles geht wie mit echten.
enum Beispiel {
    private static let namen = (de: "Beispielalbum", en: "Sample Album")
    private static var deutsch: Bool { sprache.language.languageCode == .german }
    /// Gibt es das Album schon, behält es seinen Namen, auch wenn die Sprache inzwischen gewechselt hat
    static var name: String {
        let n = deutsch ? [namen.de, namen.en] : [namen.en, namen.de]
        return n.first { FileManager.default.fileExists(atPath: Ablage.wurzel.appendingPathComponent($0).path) } ?? n[0]
    }
    static var ordner: URL { Ablage.wurzel.appendingPathComponent(name, isDirectory: true) }

    struct Person { var lacht = true, zu = false }
    struct Motiv {
        var de: String, en: String, zeit: String, szene: Int, personen: [Person] = [], versatz = 0.0, hoch = false, unscharf = false, klein = false
    }
    static let motive: [Motiv] = {
        typealias P = Person
        let ernst = P(lacht: false), zu = P(zu: true), froh = P()
        return [
            Motiv(de: "See 1", en: "Lake 1", zeit: "2025:07:12 10:14:03", szene: 0, personen: [ernst]),
            Motiv(de: "See 2", en: "Lake 2", zeit: "2025:07:12 10:14:07", szene: 0, personen: [froh], versatz: 0.03),
            Motiv(de: "See 3", en: "Lake 3", zeit: "2025:07:12 10:14:11", szene: 0, personen: [zu], versatz: -0.03),
            Motiv(de: "Aussicht", en: "View point", zeit: "2025:07:12 11:02:40", szene: 4),
            Motiv(de: "Gruppe 1", en: "Group 1", zeit: "2025:07:12 12:30:10", szene: 1, personen: [froh, ernst, zu]),
            Motiv(de: "Gruppe 2", en: "Group 2", zeit: "2025:07:12 12:30:14", szene: 1, personen: [ernst, froh, froh], versatz: 0.03),
            Motiv(de: "Gruppe 3", en: "Group 3", zeit: "2025:07:12 12:30:19", szene: 1, personen: [froh, froh, froh], versatz: -0.03),
            Motiv(de: "Gruppe 4", en: "Group 4", zeit: "2025:07:12 12:30:23", szene: 1, personen: [zu, froh, ernst], versatz: 0.06),
            Motiv(de: "Zu zweit 1", en: "Together 1", zeit: "2025:07:12 17:45:00", szene: 2, personen: [froh, froh], hoch: true, unscharf: true),
            Motiv(de: "Zu zweit 2", en: "Together 2", zeit: "2025:07:12 17:45:05", szene: 2, personen: [froh, froh], versatz: 0.03, hoch: true),
            Motiv(de: "Zu zweit 3", en: "Together 3", zeit: "2025:07:12 17:45:09", szene: 2, personen: [froh, ernst], versatz: -0.03, hoch: true),
            Motiv(de: "Abend 1", en: "Evening 1", zeit: "2025:07:12 20:10:30", szene: 3, personen: [froh, zu]),
            Motiv(de: "Abend 2", en: "Evening 2", zeit: "2025:07:12 20:10:35", szene: 3, personen: [froh, froh], versatz: 0.04),
            Motiv(de: "Abend 2 aus dem Chat", en: "Evening 2 from the chat", zeit: "2025:07:12 20:10:35", szene: 3, personen: [froh, froh], versatz: 0.04, klein: true),
            Motiv(de: "Heimweg", en: "Way home", zeit: "2025:07:12 21:05:12", szene: 5),
        ]
    }()

    /// Kennung wie bei jedem anderen Ordner
    static var kennung: String { Ordner.albumKennung(pfad) }
    static var pfad: String {
        guard let p = realpath(ordner.path, nil) else { return ordner.path }
        defer { free(p) }
        return String(cString: p)
    }

    /// Zeichnet die Fotos, wenn es den Ordner noch nicht gibt
    static func anlegen() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: ordner.path) { return }
        let tmp = Ablage.wurzel.appendingPathComponent(".\(name).neu", isDirectory: true)
        try? fm.removeItem(at: tmp)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        for m in motive {
            let u = tmp.appendingPathComponent((deutsch ? m.de : m.en) + ".jpg")
            guard let b = zeichne(m), let z = CGImageDestinationCreateWithURL(u as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Fehler("Das Beispielalbum ließ sich nicht anlegen.") }
            CGImageDestinationAddImage(z, b, [kCGImageDestinationLossyCompressionQuality: m.klein ? 0.7 : 0.9, kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: m.zeit]] as CFDictionary)
            guard CGImageDestinationFinalize(z) else { throw Fehler("Das Beispielalbum ließ sich nicht anlegen.") }
        }
        try fm.moveItem(at: tmp, to: ordner)
    }

    /// Gezeichnete Gesichter erkennt Apples Bilderkennung nicht. Deshalb kommen sie hier aus der Zeichnung, alles andere wird wirklich gemessen.
    static func analysieren(_ b: Bereich) throws {
        var a = try b.analyse()
        let je = Dictionary(uniqueKeysWithValues: motive.flatMap { [($0.de + ".jpg", $0), ($0.en + ".jpg", $0)] })
        for f in try b.album()?.fotos ?? [] where b.drehung[f.id] == nil {
            guard let m = je[f.name], !m.personen.isEmpty, let u = b.bild(f.id), a[f.id]?.datei != u.lastPathComponent || a[f.id]?.v != Bildanalyse.version else { continue }
            var x = analysiere(u)
            x.faces = gesichter(m); x.datei = u.lastPathComponent; x.v = Bildanalyse.version
            a[f.id] = x
        }
        try b.speichere(analyse: a)
        // Verwischte Zeichnungen wirken auf die Bilderkennung fremd, echte Fotos kaum. Die Serie „Zu zweit“ steht deshalb fest.
        var e = try b.entscheidungen()
        let fest = (try b.album()?.fotos ?? []).filter { ["Zu zweit 2", "Zu zweit 3"].contains(je[$0.name]?.de) && e.gruppen[$0.id] == nil }
        if !fest.isEmpty { for f in fest { e.gruppen[f.id] = false }; try b.speichere(entscheidungen: e) }
    }

    // MARK: Zeichnen

    private static func masse(_ m: Motiv) -> (Double, Double) { let k = m.klein ? 0.5 : 1; return m.hoch ? (1200 * k, 1600 * k) : (1600 * k, 1200 * k) }
    /// Mitte und Größe des Kopfs
    private static func kopf(_ m: Motiv, _ i: Int, _ W: Double, _ H: Double) -> (x: Double, y: Double, r: Double) {
        let n = Double(m.personen.count), r = min(W, H) * (n == 1 ? 0.17 : n == 2 ? 0.145 : 0.125)
        return (W * ((Double(i) + 1) / (n + 1) + m.versatz), H * (m.hoch ? 0.42 : 0.46) + (i % 2 == 1 ? -r * 0.35 : 0), r)
    }
    private static func gesichter(_ m: Motiv) -> [Gesicht] {
        let (W, H) = masse(m)
        return m.personen.enumerated().map { i, p in
            let k = kopf(m, i, W, H), auge = p.zu ? 0.05 : 0.33
            return Gesicht(x: (k.x - k.r) / W, y: (k.y - k.r) / H, w: 2 * k.r / W, h: 2.2 * k.r / H, quality: m.unscharf ? 0.35 : p.zu ? 0.5 : 0.62, leftEye: auge, rightEye: auge,
                           smileCurve: p.lacht ? 0.17 : 0, mouthWidth: p.lacht ? 1.05 : 0.7, mouthOpen: p.lacht ? 0.2 : 0, ciSmile: p.lacht, ciLeftClosed: p.zu, ciRightClosed: p.zu, yaw: 0, roll: 0, sharp: m.unscharf ? 8 : 150)
        }
    }
    private static func farbe(_ h: UInt32) -> CGColor { CGColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1) }
    // Himmel oben, Himmel unten, Sonne, drei Hügel von hinten nach vorn
    private static let szenen: [[UInt32]] = [
        [0x7FB8DE, 0xDCEEF5, 0xFFF3C4, 0x9DBFA8, 0x6E9F7C, 0x4C7D5C], [0x8CC5E8, 0xF3F1DF, 0xFFF0B0, 0xB9CF8F, 0x8DB267, 0x628C48],
        [0xE9B58F, 0xFBE6C8, 0xFFE09A, 0xC69A86, 0x9A7568, 0x6B5450], [0x3E4C7D, 0xE58F6F, 0xFFD27F, 0x6A5C85, 0x4A4469, 0x2E2F4C],
        [0x6FA8D6, 0xE6F0F2, 0xFFF6D0, 0xA9B8C6, 0x7E93A5, 0x55707F], [0x27305A, 0x9A6A8C, 0xF6E3C0, 0x4D4470, 0x352F56, 0x201F3D],
    ]
    private static let kleider: [UInt32] = [0xC8553D, 0x2F6690, 0xE0A030], haare: [UInt32] = [0x5A3825, 0x2A2220, 0xB9803F], haut: [UInt32] = [0xF0C6A2, 0xA8734D, 0xF4D3B5]

    private static func zeichne(_ m: Motiv) -> CGImage? {
        let (W, H) = masse(m), f = szenen[m.szene].map(farbe), raum = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: raum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1)
        var z = UInt64(m.szene * 7919 + 101)                       // je Szene immer dieselbe Landschaft
        func zufall() -> Double { z = z &* 6364136223846793005 &+ 1442695040888963407; return Double(z >> 33) / Double(UInt64(1) << 31) }
        func kreis(_ x: Double, _ y: Double, _ a: Double, _ b: Double) { c.fillEllipse(in: CGRect(x: x - a, y: y - b, width: 2 * a, height: 2 * b)) }

        if let g = CGGradient(colorsSpace: raum, colors: [f[0], f[1]] as CFArray, locations: [0, 1]) { c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H * 0.7), options: .drawsAfterEndLocation) }
        let schieben = m.versatz * W * 0.4                          // die Kamera bewegt sich etwas mit
        c.setFillColor(f[2]); kreis(W * (0.15 + zufall() * 0.7) + schieben, H * 0.16, min(W, H) * 0.06, min(W, H) * 0.06)
        for i in 0..<3 {
            let basis = H * (0.48 + Double(i) * 0.13), p1 = zufall() * 6, p2 = zufall() * 6
            c.setFillColor(f[3 + i]); c.move(to: CGPoint(x: 0, y: H))
            for s in 0...80 { let x = Double(s) / 80; c.addLine(to: CGPoint(x: x * W, y: basis + H * 0.05 * sin(x * 5 + p1 + schieben / W * 5) + H * 0.02 * sin(x * 13 + p2))) }
            c.addLine(to: CGPoint(x: W, y: H)); c.fillPath()
        }
        for _ in 0..<140 { c.setFillColor(farbe([0xFFFFFF, 0xF2C14E, 0xE4735B][Int(zufall() * 2.99)])); let r = H * (0.002 + zufall() * 0.004); kreis(zufall() * W + schieben, H * (0.8 + zufall() * 0.2), r, r) }

        for (i, p) in m.personen.enumerated() {
            let (x, y, r) = kopf(m, i, W, H), lang = i % 2 == 1
            // Haare hinten, Hals, Schultern
            c.setFillColor(farbe(haare[i])); kreis(x, y - r * 0.12, r * 1.12, r * 1.14)
            if lang { c.addPath(CGPath(roundedRect: CGRect(x: x - r * 1.12, y: y - r * 0.1, width: r * 2.24, height: r * 1.9), cornerWidth: r * 0.5, cornerHeight: r * 0.5, transform: nil)); c.fillPath() }
            c.setFillColor(farbe(kleider[i])); c.addPath(CGPath(roundedRect: CGRect(x: x - r * 1.75, y: y + r * 1.4, width: r * 3.5, height: H), cornerWidth: r * 0.95, cornerHeight: r * 0.95, transform: nil)); c.fillPath()
            c.setFillColor(farbe(haut[i])); c.addPath(CGPath(roundedRect: CGRect(x: x - r * 0.36, y: y + r * 0.7, width: r * 0.72, height: r * 1.05), cornerWidth: r * 0.34, cornerHeight: r * 0.34, transform: nil)); c.fillPath()
            kreis(x, y + r * 0.08, r * 0.88, r)
            // Pony
            c.setFillColor(farbe(haare[i])); c.saveGState(); c.addEllipse(in: CGRect(x: x - r * 0.9, y: y - r * 0.94, width: r * 1.8, height: r * 2)); c.clip(); kreis(x + (lang ? -r * 0.5 : r * 0.35), y - r * 1.05, r * 1.15, r * 0.72); c.restoreGState()
            // Gesicht
            c.setLineCap(.round); c.setStrokeColor(farbe(0x3A2A22)); c.setLineWidth(r * 0.07)
            for s in [-1.0, 1.0] {
                let ax = x + s * r * 0.36, ay = y + r * 0.02
                if p.zu { c.move(to: CGPoint(x: ax - r * 0.15, y: ay)); c.addQuadCurve(to: CGPoint(x: ax + r * 0.15, y: ay), control: CGPoint(x: ax, y: ay + r * 0.13)); c.strokePath() } else {
                    c.setFillColor(farbe(0xFFFFFF)); kreis(ax, ay, r * 0.16, r * 0.13); c.setFillColor(farbe(0x3A2A22)); kreis(ax, ay, r * 0.085, r * 0.1)
                }
                if p.lacht { c.setFillColor(CGColor(srgbRed: 0.9, green: 0.35, blue: 0.3, alpha: 0.28)); kreis(x + s * r * 0.55, y + r * 0.36, r * 0.17, r * 0.12) }
            }
            if p.lacht {
                c.setFillColor(farbe(0x8E2F2A)); c.move(to: CGPoint(x: x - r * 0.4, y: y + r * 0.44)); c.addQuadCurve(to: CGPoint(x: x + r * 0.4, y: y + r * 0.44), control: CGPoint(x: x, y: y + r * 1.02)); c.closePath(); c.fillPath()
                c.setFillColor(farbe(0xFFFFFF)); c.addPath(CGPath(roundedRect: CGRect(x: x - r * 0.3, y: y + r * 0.44, width: r * 0.6, height: r * 0.09), cornerWidth: r * 0.03, cornerHeight: r * 0.03, transform: nil)); c.fillPath()
            } else { c.move(to: CGPoint(x: x - r * 0.24, y: y + r * 0.58)); c.addLine(to: CGPoint(x: x + r * 0.24, y: y + r * 0.58)); c.strokePath() }
        }
        guard let b = c.makeImage(), m.unscharf else { return c.makeImage() }
        let q = CIImage(cgImage: b)
        return CIContext().createCGImage(q.clampedToExtent().applyingGaussianBlur(sigma: 3.5), from: q.extent, format: .RGBA8, colorSpace: raum) ?? b
    }
}
