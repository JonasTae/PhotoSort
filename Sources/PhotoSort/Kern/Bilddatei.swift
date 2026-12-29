import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lesen, Verkleinern und Drehen von Bilddateien
enum Bilddatei {
    struct Angaben { var breite: Int?; var hoehe: Int?; var zeit: String? }

    // Dateien werden immer gelesen, nie eingeblendet (mmap): Verschwindet ein Netzlaufwerk oder eine Speicherkarte mittendrin, würde die App sonst abstürzen.

    /// Breite und Höhe wie angezeigt, dazu die Aufnahmezeit
    static func lies(_ url: URL) -> Angaben {
        // Meist genügt der Anfang der Datei. Das spart auf Netzlaufwerken viel Zeit.
        let n = 512 << 10
        guard let f = try? FileHandle(forReadingFrom: url), let kopf = try? f.read(upToCount: n) else { return Angaben() }
        try? f.close()
        let a = angaben(kopf)
        if kopf.count < n || a.breite != nil && a.zeit != nil { return a }
        return (try? Data(contentsOf: url)).map(angaben) ?? a
    }
    /// Die Kennung, die ein Live Photo mit seinem Video teilt. Sie steht in Apples eigenen Angaben unter 17.
    static func liveKennung(_ url: URL) -> String? {
        guard let q = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let e = CGImageSourceCopyPropertiesAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), nil) as? [CFString: Any],
              let k = (e[kCGImagePropertyMakerAppleDictionary] as? [String: Any])?["17"] as? String, k.count >= 16 else { return nil }
        return k
    }
    private static func angaben(_ d: Data) -> Angaben {
        guard let q = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let e = CGImageSourceCopyPropertiesAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), nil) as? [CFString: Any] else { return Angaben() }
        var b = e[kCGImagePropertyPixelWidth] as? Int, h = e[kCGImagePropertyPixelHeight] as? Int
        if (e[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&b, &h) }
        let x = e[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var zeit: String?
        if let s = (x[kCGImagePropertyExifDateTimeOriginal] ?? x[kCGImagePropertyExifDateTimeDigitized]) as? String, s.count >= 19 {
            let z = Array(s)
            var iso = String(z[0..<4]) + "-" + String(z[5..<7]) + "-" + String(z[8..<10]) + "T" + String(z[11..<19])
            if let o = x[kCGImagePropertyExifOffsetTimeOriginal] as? String, o.wholeMatch(of: #/[+-]\d\d:\d\d/#) != nil { iso += o }
            if Zeit.lies(iso) != nil { zeit = iso }
        }
        return Angaben(breite: b, hoehe: h, zeit: zeit)
    }

    /// Bild in höchstens `seite` Pixeln, richtig herum
    static func klein(_ url: URL, _ seite: Int) -> CGImage? {
        guard let d = try? Data(contentsOf: url), let q = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(q, CGImageSourceGetPrimaryImageIndex(q), [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: seite] as CFDictionary)
    }

    /// Einheitlich als sRGB mit 8 Bit
    static func jpeg(_ bild: CGImage, guete: Double = 0.86) throws -> Data {
        let r = CGRect(x: 0, y: 0, width: bild.width, height: bild.height), d = NSMutableData()
        guard let c = CGContext(data: nil, width: bild.width, height: bild.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Fehler("Das Bild ist nicht lesbar.") }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r); c.draw(bild, in: r)
        guard let fertig = c.makeImage(), let z = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Fehler("Das Bild ist nicht lesbar.") }
        CGImageDestinationAddImage(z, fertig, [kCGImageDestinationLossyCompressionQuality: guete] as CFDictionary)
        guard CGImageDestinationFinalize(z) else { throw Fehler("Das Vorschaubild konnte nicht gespeichert werden.") }
        return d as Data
    }

    static func richtung(_ grad: Int) -> CGImagePropertyOrientation { grad == 90 ? .right : grad == 180 ? .down : .left }

    /// Schreibt das Bild um `grad` im Uhrzeigersinn gedreht als JPEG nach `ziel` (für Vorschaubilder)
    static func drehe(_ url: URL, grad: Int, nach ziel: URL) throws {
        guard let klein = klein(url, 4096) else { throw Fehler("Das Bild ist nicht lesbar.") }
        try jpeg(gedreht(klein, grad, CGColorSpace(name: CGColorSpace.sRGB)!), guete: 0.9).write(to: ziel, options: .atomic)
    }
    static func gedreht(_ klein: CGImage, _ grad: Int, _ raum: CGColorSpace) throws -> CGImage {
        let quer = grad % 180 != 0, b = quer ? klein.height : klein.width, h = quer ? klein.width : klein.height
        guard let c = CGContext(data: nil, width: b, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: raum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Fehler("Das Bild ließ sich nicht drehen.") }
        c.translateBy(x: Double(b) / 2, y: Double(h) / 2)
        c.rotate(by: -Double(grad) * .pi / 180)
        c.draw(klein, in: CGRect(x: -Double(klein.width) / 2, y: -Double(klein.height) / 2, width: Double(klein.width), height: Double(klein.height)))
        guard let fertig = c.makeImage() else { throw Fehler("Das Bild ließ sich nicht drehen.") }
        return fertig
    }

    // MARK: Verlustfrei drehen

    private static let viertel: [Int: Int] = [1: 6, 6: 3, 3: 8, 8: 1, 2: 7, 7: 4, 4: 5, 5: 2]   // EXIF-Ausrichtung nach 90° nach rechts

    /// Dreht ein JPEG verlustfrei: Nur die Angabe zur Ausrichtung ändert sich, die Bilddaten bleiben gleich.
    /// Ein Abbruch mittendrin hinterlässt immer eine vollständige Datei, entweder die alte oder die neue.
    static func dreheJPEG(_ url: URL, grad: Int) throws {
        var vorher = stat()
        guard lstat(url.path, &vorher) == 0 else { throw Fehler("gibt es nicht mehr") }
        var b = [UInt8](try Data(contentsOf: url))
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { throw Fehler("geht verlustfrei nur bei JPEG-Dateien") }
        let kaputt = Fehler("hat beschädigte Bildangaben")
        func u16(_ p: Int, _ klein: Bool) throws -> Int {
            guard p >= 0, p + 2 <= b.count else { throw kaputt }
            return klein ? Int(b[p]) | Int(b[p + 1]) << 8 : Int(b[p]) << 8 | Int(b[p + 1])
        }
        func u32(_ p: Int, _ klein: Bool) throws -> Int {
            klein ? try u16(p, true) | u16(p + 2, true) << 16 : try u16(p, false) << 16 | u16(p + 2, false)
        }
        func p16(_ v: Int, _ klein: Bool) -> [UInt8] { let a = UInt8(v & 255), c = UInt8(v >> 8 & 255); return klein ? [a, c] : [c, a] }
        func p32(_ v: Int, _ klein: Bool) -> [UInt8] { klein ? p16(v & 0xFFFF, true) + p16(v >> 16, true) : p16(v >> 16, false) + p16(v & 0xFFFF, false) }

        var pos = 2, einfuegen = 2, exif: (pos: Int, n: Int, klein: Bool)?, stelle: Int?
        while pos + 4 <= b.count, b[pos] == 0xFF, b[pos + 1] != 0xDA {
            let n = try u16(pos + 2, false)
            if b[pos + 1] == 0xE0 { einfuegen = pos + 2 + n }                                  // JFIF bleibt vorn
            if b[pos + 1] == 0xE1, pos + 18 <= b.count, Array(b[pos + 4..<pos + 10]) == [69, 120, 105, 102, 0, 0] {
                let t = pos + 10, klein = b[t] == 0x49
                exif = (pos, n, klein)
                let ifd = t + (try u32(t + 4, klein))
                for i in 0..<(try u16(ifd, klein)) where try u16(ifd + 2 + 12 * i, klein) == 0x0112 { stelle = ifd + 10 + 12 * i }
                break
            }
            pos += 2 + n
        }
        var lage = 1
        if let s = stelle, let e = exif, viertel[try u16(s, e.klein)] != nil { lage = try u16(s, e.klein) }
        for _ in 0..<((grad / 90 % 4 + 4) % 4) { lage = viertel[lage]! }
        if let s = stelle, let e = exif {
            let alt = Array(b[s..<s + 2]), neu = p16(lage, e.klein), unten = e.klein ? 0 : 1
            if alt == neu { return }
            // Fast immer ändert sich nur ein einziges Byte. An Ort und Stelle geschrieben kann dabei nichts halb fertig werden,
            // und alles andere an der Datei bleibt: Zusatzangaben, Tags, Erstellungsdatum und ihre Verbindung zur Cloud.
            if alt[1 - unten] == neu[1 - unten], vorher.st_nlink == 1, try setze(neu[unten], statt: alt[unten], an: s + unten, url, vorher) { return }
            b.replaceSubrange(s..<s + 2, with: neu)
        }
        else if let e = exif {
            // Das Verzeichnis mit dem zusätzlichen Eintrag ans Ende des EXIF-Blocks schreiben und darauf verweisen
            let t = e.pos + 10, ende = e.pos + 2 + e.n, ifd = t + (try u32(t + 4, e.klein)), z = try u16(ifd, e.klein)
            guard ifd + 6 + 12 * z <= b.count, ende <= b.count else { throw kaputt }
            var felder = (0..<z).map { Array(b[ifd + 2 + 12 * $0..<ifd + 14 + 12 * $0]) }
            felder.append(p16(0x0112, e.klein) + p16(3, e.klein) + p32(1, e.klein) + p16(lage, e.klein) + [0, 0])
            felder.sort { (e.klein ? Int($0[0]) | Int($0[1]) << 8 : Int($0[0]) << 8 | Int($0[1])) < (e.klein ? Int($1[0]) | Int($1[1]) << 8 : Int($1[0]) << 8 | Int($1[1])) }
            let rand = (ende - t) % 2
            let neu = [UInt8](repeating: 0, count: rand) + p16(z + 1, e.klein) + felder.flatMap { $0 } + Array(b[ifd + 2 + 12 * z..<ifd + 6 + 12 * z])
            guard e.n + neu.count <= 0xFFFF else { throw Fehler("hat keinen Platz für die Angabe zur Ausrichtung") }
            b.replaceSubrange(t + 4..<t + 8, with: p32(ende - t + rand, e.klein))
            b.replaceSubrange(e.pos + 2..<e.pos + 4, with: p16(e.n + neu.count, false))
            b.insert(contentsOf: neu, at: ende)
        } else {
            let block: [UInt8] = [69, 120, 105, 102, 0, 0, 77, 77, 0, 42, 0, 0, 0, 8, 0, 1] + p16(0x0112, false) + p16(3, false) + p32(1, false) + p16(lage, false) + [0, 0, 0, 0, 0, 0]
            b.insert(contentsOf: [0xFF, 0xE1] + p16(block.count + 2, false) + block, at: einfuegen)
        }
        try ersetze(url, durch: Data(b), vorher)
    }

    /// Schreibt ein Byte. false: Die Datei lässt sich so nicht öffnen, etwa weil sie schreibgeschützt ist.
    private static func setze(_ neu: UInt8, statt alt: UInt8, an stelle: Int, _ url: URL, _ vorher: stat) throws -> Bool {
        let fd = open(url.path, O_RDWR | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        var zu = false; defer { if !zu { close(fd) } }
        var s = stat(), da: UInt8 = 0, wert = neu
        guard fstat(fd, &s) == 0, gleich(s, vorher), pread(fd, &da, 1, off_t(stelle)) == 1, da == alt else { throw Fehler("wurde inzwischen geändert") }
        guard pwrite(fd, &wert, 1, off_t(stelle)) == 1 else { throw Fehler("ließ sich nicht speichern") }
        stempeln(fd, vorher)
        guard sichern(fd) else { throw Fehler("ließ sich nicht sicher speichern") }
        zu = true
        guard close(fd) == 0 else { throw Fehler("ließ sich nicht sicher speichern") }
        return true
    }

    /// Schreibt den neuen Inhalt erst vollständig daneben, prüft ihn und tauscht dann in einem Schritt.
    private static func ersetze(_ url: URL, durch d: Data, _ vorher: stat) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).photosort").path, schlecht = Fehler("ließ sich nicht speichern")
        let fd = open(tmp, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw schlecht }
        var zu = false
        defer {
            if !zu { close(fd) }
            // Nur wegräumen, solange das Original da ist: Auf manchen Laufwerken ist das Tauschen kein einzelner Schritt
            var s = stat(); if lstat(url.path, &s) == 0, s.st_size > 0 { unlink(tmp) }
        }
        let ok = d.withUnsafeBytes { p in
            var n = 0
            while n < p.count { let k = write(fd, p.baseAddress! + n, p.count - n); if k <= 0 { return false }; n += k }
            return true
        }
        guard ok else { throw schlecht }
        uebertrage(von: url.path, nach: tmp, vorher)
        fchmod(fd, vorher.st_mode & 0o7777)
        stempeln(fd, vorher)
        guard sichern(fd) else { throw schlecht }
        zu = true
        guard close(fd) == 0, try Data(contentsOf: URL(fileURLWithPath: tmp)) == d else { throw schlecht }
        var s = stat()
        guard lstat(url.path, &s) == 0, gleich(s, vorher) else { throw Fehler("wurde inzwischen geändert") }
        guard rename(tmp, url.path) == 0 else { throw schlecht }
    }
    private static func gleich(_ a: stat, _ b: stat) -> Bool { a.st_size == b.st_size && a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec }
    private static func sichern(_ fd: Int32) -> Bool { fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0 }     // Netzlaufwerke kennen oft nur fsync

    /// Setzt die Änderungszeit selbst, auf eine gerade Sekunde: So speichern sie alle Laufwerke gleich, auch FAT, und sie ist sicher eine andere als vorher.
    private static func stempeln(_ fd: Int32, _ vorher: stat) {
        let zeit = max(time(nil), vorher.st_mtimespec.tv_sec + 2) & ~1
        let t = [timeval(tv_sec: vorher.st_atimespec.tv_sec, tv_usec: 0), timeval(tv_sec: zeit, tv_usec: 0)]
        _ = futimes(fd, t)
    }
    /// Zusatzangaben wie Tags, Zugriffsrechte und Erstellungsdatum. Was ein Laufwerk nicht kann, fehlt dort ohnehin.
    private static func uebertrage(von: String, nach: String, _ vorher: stat) {
        let n = listxattr(von, nil, 0, XATTR_NOFOLLOW)
        if n > 0 {
            var namen = [CChar](repeating: 0, count: n)
            let k = listxattr(von, &namen, n, XATTR_NOFOLLOW)
            for x in namen.prefix(max(0, k)).split(separator: 0) {
                let name = String(decoding: x.map(UInt8.init(bitPattern:)), as: UTF8.self)
                guard xattr_preserve_for_intent(name, xattr_operation_intent_t(XATTR_OPERATION_INTENT_SAVE)) != 0 else { continue }
                let g = getxattr(von, name, nil, 0, 0, XATTR_NOFOLLOW); guard g >= 0 else { continue }
                var wert = [UInt8](repeating: 0, count: max(1, g))
                let m = getxattr(von, name, &wert, g, 0, XATTR_NOFOLLOW)
                if m >= 0 { setxattr(nach, name, wert, m, 0, XATTR_NOFOLLOW) }
            }
        }
        copyfile(von, nach, nil, copyfile_flags_t(COPYFILE_ACL))
        let geburt = Double(vorher.st_birthtimespec.tv_sec) + Double(vorher.st_birthtimespec.tv_nsec) / 1e9
        if geburt > 0 { try? FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: geburt)], ofItemAtPath: nach) }
    }
}
