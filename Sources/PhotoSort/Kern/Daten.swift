import Foundation

/// Eine Meldung, die so in der Oberfläche stehen kann.
struct Fehler: LocalizedError {
    let text: String
    init(_ text: String.LocalizationValue) { self.text = L(text) }
    init(fertig text: String) { self.text = text }        // schon übersetzt oder von einem Server
    var errorDescription: String? { text }
}

func meldung(_ e: Error) -> String { (e as? Fehler)?.text ?? e.localizedDescription }

// MARK: Dateien im Datenordner (das Format bleibt, damit nichts verloren geht)

struct Foto: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var zeit: String
    var breite: Int?
    var hoehe: Int?
    var bytes: Int?
    var pfad: String?            // nur bei Ordnern: Ort innerhalb des Ordners
    var favorit: Bool?           // in der Fotos-App oder in Immich mit einem Herz markiert, sonst nil
    var stand: String?           // ändert sich, wenn das Foto an der Quelle bearbeitet wird und die Kennung gleich bleibt. Wird nicht gespeichert, siehe Bereich.staende

    private enum CodingKeys: String, CodingKey { case id, name, zeit, breite, hoehe, bytes, pfad, favorit }

    init(id: String, name: String, zeit: String, breite: Int? = nil, hoehe: Int? = nil, bytes: Int? = nil, pfad: String? = nil, favorit: Bool? = nil, stand: String? = nil) {
        (self.id, self.name, self.zeit, self.breite, self.hoehe, self.bytes, self.pfad, self.favorit, self.stand) = (id, name, zeit, breite, hoehe, bytes, pfad, favorit, stand)
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        zeit = try c.decodeIfPresent(String.self, forKey: .zeit) ?? ""
        breite = try c.decodeIfPresent(Int.self, forKey: .breite)
        hoehe = try c.decodeIfPresent(Int.self, forKey: .hoehe)
        bytes = try c.decodeIfPresent(Int.self, forKey: .bytes)
        pfad = try c.decodeIfPresent(String.self, forKey: .pfad)
        favorit = try c.decodeIfPresent(Bool.self, forKey: .favorit)
    }
    var pixel: Int { (breite ?? 0) * (hoehe ?? 0) }
}

struct AlbumDatei: Codable, Sendable {
    var id: String
    var name: String
    var quelle: QuellenID
    var aenderbar: Bool
    var abgeglichen: String?
    var fotos: [Foto]

    init(id: String, name: String, quelle: QuellenID, aenderbar: Bool, abgeglichen: String?, fotos: [Foto]) {
        (self.id, self.name, self.quelle, self.aenderbar, self.abgeglichen, self.fotos) = (id, name, quelle, aenderbar, abgeglichen, fotos)
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        quelle = try c.decodeIfPresent(QuellenID.self, forKey: .quelle) ?? .immich   // sehr alte Alben kommen aus Immich
        aenderbar = try c.decodeIfPresent(Bool.self, forKey: .aenderbar) ?? true
        abgeglichen = try c.decodeIfPresent(String.self, forKey: .abgeglichen)
        fotos = try c.decodeIfPresent([Foto].self, forKey: .fotos) ?? []
    }
}

struct Gesicht: Codable, Equatable, Sendable {
    var x: Double, y: Double, w: Double, h: Double   // normiert, Ursprung oben links
    var quality: Double?        // Vision: Qualität der Gesichtsaufnahme 0…1
    var leftEye: Double?        // Augenöffnung (Höhe durch Breite)
    var rightEye: Double?
    var smileCurve: Double?     // Mundwinkel über der Mundmitte, relativ zur Mundbreite
    var mouthWidth: Double?     // Mundbreite durch Augenabstand
    var mouthOpen: Double?      // Höhe der Innenlippen durch Mundbreite
    var ciSmile: Bool?
    var ciLeftClosed: Bool?
    var ciRightClosed: Bool?
    var yaw: Double?
    var roll: Double?
    var sharp: Double?
    var person: String?         // von Hand gezeigt: wer es ist, auf allen Fotos der Serie gleich. Steht nicht in der Analyse.
    var flaeche: Double { w * h }
    var rahmen: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    private enum CodingKeys: String, CodingKey { case x, y, w, h, quality, leftEye, rightEye, smileCurve, mouthWidth, mouthOpen, ciSmile, ciLeftClosed, ciRightClosed, yaw, roll, sharp }
}

/// gesichter.json: {Foto: [Gesicht]}. Von Hand gezeigte Gesichter, so wie das Vorschaubild lag, als es um `grad` gedreht war.
struct EigenesGesicht: Codable, Equatable, Sendable {
    var person: String, x: Double, y: Double, w: Double, h: Double
    var grad = 0
    init(_ r: CGRect, _ person: String, grad: Int) { (x, y, w, h, self.person, self.grad) = (r.minX, r.minY, r.width, r.height, person, grad) }
    /// So, wie das Foto jetzt gezeigt wird
    func gesicht(bei jetzt: Int) -> Gesicht {
        var g = Gesicht(x: x, y: y, w: w, h: h); g.person = person
        for _ in 0..<(((jetzt - grad) % 360 + 360) % 360 / 90) { (g.x, g.y, g.w, g.h) = (1 - g.y - g.h, g.x, g.h, g.w) }
        return g
    }
}

struct Bildanalyse: Codable, Sendable {
    static let version = 3
    var ok = true
    var error: String?
    var width = 0
    var height = 0
    var sharp = 0.0
    var brightness = 0.0
    var clipped = 0.0
    var faces: [Gesicht] = []
    var fp: [Float]?            // Bildmerkmale von Vision
    var mini: String?           // 24×24 Graustufen, hex, zum Erkennen von Kopien
    var dhash: String?          // 64-Bit-Differenzhash, hex
    var datei: String?          // zu welcher Vorschaudatei die Analyse gehört
    var v: Int?
}

struct Entscheidung: Codable, Equatable, Sendable {
    var keep: Bool
    var done: Bool
    var blind: Bool?             // ohne Vorschlag und Punkte bestätigt, sonst nil
    init(keep: Bool, done: Bool, blind: Bool? = nil) { self.keep = keep; self.done = done; self.blind = blind }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        keep = try c.decode(Bool.self, forKey: .keep)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        blind = try c.decodeIfPresent(Bool.self, forKey: .blind)
    }
}

/// entscheidungen.json: {Foto: {keep, done, blind}, "_gruppen": {Foto: neue Serie ja/nein}, "_zusammengesetzt": [Foto]}
struct Entscheidungen: Codable, Equatable, Sendable {
    var fotos: [String: Entscheidung] = [:]
    var gruppen: [String: Bool] = [:]
    var zusammengesetzt: Set<String> = []       // hier entstandene Fotos: gleichen dem ursprünglichen fast ganz und sind doch keine Kopien

    init() {}
    private struct Name: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Name.self)
        for k in c.allKeys {
            if k.stringValue == "_gruppen" { gruppen = try c.decode([String: Bool].self, forKey: k) }
            else if k.stringValue == "_zusammengesetzt" { zusammengesetzt = Set(try c.decode([String].self, forKey: k)) }
            else if let e = try? c.decode(Entscheidung.self, forKey: k) { fotos[k.stringValue] = e }
        }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: Name.self)
        for (k, v) in fotos { try c.encode(v, forKey: Name(stringValue: k)) }
        if !gruppen.isEmpty { try c.encode(gruppen, forKey: Name(stringValue: "_gruppen")) }
        if !zusammengesetzt.isEmpty { try c.encode(zusammengesetzt.sorted(), forKey: Name(stringValue: "_zusammengesetzt")) }
    }
    mutating func umbenennen(_ alt: String, _ neu: String) {
        guard alt != neu else { return }
        if let e = fotos.removeValue(forKey: alt) { fotos[neu] = e }
        if let g = gruppen.removeValue(forKey: alt) { gruppen[neu] = g }
        if zusammengesetzt.remove(alt) != nil { zusammengesetzt.insert(neu) }
    }
}

/// Eine Datei je Anwenden, damit sich entfernte Fotos zurückholen lassen.
struct Sicherung: Codable, Sendable {
    var album_id: String
    var album: String
    var quelle: QuellenID?
    var entfernt: [String]
    var album_vorher: [String]?
    var pfade: [String: String]?
    var verschoben: [String: String]?
    var begleiter: [String: [String: String]]?      // je Foto: Dateien, die mitgezogen sind, alter Ort -> neuer Ort
    var art: Aktion?                // nil: der Standard der Quelle
    var fotos: [Foto]?              // Angaben zu den entfernten Fotos, damit sie in ihrer Serie stehen bleiben
}

// MARK: JSON

enum JSONDatei {
    /// nil, wenn es die Datei nicht gibt. Eine kaputte Datei ist ein Fehler, damit sie nie überschrieben wird.
    static func lies<T: Decodable>(_ typ: T.Type, _ url: URL) throws -> T? {
        let d: Data
        do { d = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw Fehler("\(url.lastPathComponent) lässt sich nicht lesen: \(error.localizedDescription)") }
        do { return try JSONDecoder().decode(typ, from: d) }
        catch { throw Fehler("\(url.lastPathComponent) ist beschädigt: \(error.localizedDescription)") }
    }
    static func schreibe<T: Encodable>(_ wert: T, _ url: URL, nurFuerMich: Bool = false, lesbar: Bool = false) throws {
        let e = JSONEncoder()
        e.outputFormatting = lesbar ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
        let d = try e.encode(wert)
        guard nurFuerMich else { return try d.write(to: url, options: .atomic) }
        // Von Anfang an nur für dich lesbar
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try? FileManager.default.removeItem(at: tmp)
        guard FileManager.default.createFile(atPath: tmp.path, contents: d, attributes: [.posixPermissions: 0o600])
        else { throw Fehler("\(url.lastPathComponent) ließ sich nicht speichern.") }
        if rename(tmp.path, url.path) != 0 { throw Fehler("\(url.lastPathComponent) ließ sich nicht speichern.") }
    }
}

// MARK: Zeit

enum Zeit {
    /// Liest "2024-05-01T12:00:03", auch mit Bruchteilen und mit "Z" oder "+02:00". Ohne Zone gilt die Ortszeit.
    static func lies(_ s: String) -> Date? {
        let z = Array(s.utf8)
        func zahl(_ a: Int, _ n: Int) -> Int? {
            guard a + n <= z.count else { return nil }
            var r = 0
            for c in z[a..<a + n] { guard c >= 48, c <= 57 else { return nil }; r = r * 10 + Int(c) - 48 }
            return r
        }
        guard z.count >= 19, z[4] == 45, z[7] == 45, z[13] == 58, z[16] == 58,
              let j = zahl(0, 4), let m = zahl(5, 2), let t = zahl(8, 2), let h = zahl(11, 2), let mi = zahl(14, 2), let se = zahl(17, 2),
              (1...12).contains(m), (1...31).contains(t), j > 0, h < 24, mi < 60, se < 61 else { return nil }
        var i = 19, bruch = 0.0
        if i < z.count, z[i] == 46 {
            i += 1; var f = 0.1
            while i < z.count, z[i] >= 48, z[i] <= 57 { bruch += Double(z[i] - 48) * f; f /= 10; i += 1 }
        }
        var zone: TimeZone? = nil
        if i < z.count {
            if z[i] == 90 { zone = TimeZone(secondsFromGMT: 0) }
            else if z[i] == 43 || z[i] == 45, let a = zahl(i + 1, 2) {
                let b = (i + 3 < z.count && z[i + 3] == 58 ? zahl(i + 4, 2) : zahl(i + 3, 2)) ?? 0
                zone = TimeZone(secondsFromGMT: (z[i] == 45 ? -1 : 1) * (a * 3600 + b * 60))
            }
            if zone == nil { return nil }
        }
        var k = zone == nil ? Self.ort : Self.welt
        if let zone { k.timeZone = zone }
        return k.date(from: DateComponents(year: j, month: m, day: t, hour: h, minute: mi, second: se))?.addingTimeInterval(bruch)
    }
    private static let ort = Calendar(identifier: .gregorian)
    private static let welt = Calendar(identifier: .gregorian)

    static func iso(_ d: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return f.string(from: d)
    }
}
