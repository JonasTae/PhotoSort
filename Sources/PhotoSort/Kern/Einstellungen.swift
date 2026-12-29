import Foundation

/// Welche Fotos immer bleiben: mit einem dieser Texte (klein geschrieben) im Dateinamen, dazu Favoriten
struct Schutz: Equatable, Sendable, ExpressibleByArrayLiteral {
    var texte: [String], favoriten = true
    init(texte: [String], favoriten: Bool = true) { self.texte = texte; self.favoriten = favoriten }
    init(arrayLiteral t: String...) { texte = t }
    func gilt(_ f: Foto) -> Bool { let n = f.name.lowercased(); return favoriten && f.favorit == true || texte.contains { n.contains($0) } }
}

/// einstellungen.json: eine lesbare Datei, nur für dich. Geändert wird sie über die App. Passwörter und Schlüssel liegen im Schlüsselbund.
struct EinstellungenDatei: Codable, Equatable {
    struct Zugang: Codable, Equatable, Sendable {
        var url = ""                    // ohne Schrägstrich am Ende
        var nutzer = ""
        var schluessel = ""             // API-Schlüssel, App-Passwort oder Token
        init(url: String = "", nutzer: String = "", schluessel: String = "") { (self.url, self.nutzer, self.schluessel) = (url, nutzer, schluessel) }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
            nutzer = try c.decodeIfPresent(String.self, forKey: .nutzer) ?? ""
            schluessel = try c.decodeIfPresent(String.self, forKey: .schluessel) ?? ""
        }
    }
    struct OrdnerEintrag: Codable, Equatable, Sendable { var pfad: String; var unterordner: Bool; var art: QuellenID? }   // art nil: gewöhnlicher Ordner
    struct AlbumStand: Codable, Equatable { var serien = 0; var fertig = 0; var raus = 0; var zuletzt: Double? }
    struct Ansicht: Codable, Equatable {
        var filter = "alle"
        var thema = "auto"
        var einzeln = false
        var gesichterfarben = false             // Rand um jedes Gesicht, grün bis rot
        var gemeinsam = true                    // Vergrößern gilt für alle Fotos der Serie
        var blind = false                       // ohne Vorschlag und Punkte entscheiden
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            filter = try c.decodeIfPresent(String.self, forKey: .filter) ?? "alle"
            thema = try c.decodeIfPresent(String.self, forKey: .thema) ?? "auto"
            einzeln = try c.decodeIfPresent(Bool.self, forKey: .einzeln) ?? false
            gesichterfarben = try c.decodeIfPresent(Bool.self, forKey: .gesichterfarben) ?? false
            gemeinsam = try c.decodeIfPresent(Bool.self, forKey: .gemeinsam) ?? true
            blind = try c.decodeIfPresent(Bool.self, forKey: .blind) ?? false
        }
    }
    struct Seite: Codable, Equatable {
        var cfg = Regler()
        var ansicht = Ansicht()
        var alben: [String: AlbumStand] = [:]
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            cfg = try c.decodeIfPresent(Regler.self, forKey: .cfg) ?? Regler()
            ansicht = try c.decodeIfPresent(Ansicht.self, forKey: .ansicht) ?? Ansicht()
            alben = try c.decodeIfPresent([String: AlbumStand].self, forKey: .alben) ?? [:]
        }
    }
    var immich = Zugang()
    var server: [String: Zugang] = [:]      // alle anderen Quellen mit Zugangsdaten
    var ordner: [String: OrdnerEintrag] = [:]
    var geschuetzt = ""
    var favoriten = true                        // Favoriten sind geschützt
    var mitteilen = true                        // Mitteilung, wenn im Hintergrund etwas Längeres fertig ist
    var speicherplatz = false                   // vor dem Löschen sagen, wie viel Platz frei wird
    var versionen = false                       // bei GitHub nach neuen Versionen fragen
    var versionGefragt: Double?                 // wann zuletzt, in Sekunden seit 1970
    var versionNeueste: String?                 // was GitHub zuletzt genannt hat
    var aussortieren: [String: String] = [:]    // Quelle -> Aktion, nur was vom Standard abweicht
    var kamera = false                          // iPhone und Kamera stehen in der Seitenleiste
    var fotosAus = false                        // Fotos-App aus der Seitenleiste genommen, die Erlaubnis von macOS bleibt
    var seite = Seite()

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        immich = try c.decodeIfPresent(Zugang.self, forKey: .immich) ?? Zugang()
        server = try c.decodeIfPresent([String: Zugang].self, forKey: .server) ?? [:]
        ordner = try c.decodeIfPresent([String: OrdnerEintrag].self, forKey: .ordner) ?? [:]
        geschuetzt = try c.decodeIfPresent(String.self, forKey: .geschuetzt) ?? ""
        favoriten = try c.decodeIfPresent(Bool.self, forKey: .favoriten) ?? true
        mitteilen = try c.decodeIfPresent(Bool.self, forKey: .mitteilen) ?? true
        speicherplatz = try c.decodeIfPresent(Bool.self, forKey: .speicherplatz) ?? false
        versionen = try c.decodeIfPresent(Bool.self, forKey: .versionen) ?? false
        versionGefragt = try c.decodeIfPresent(Double.self, forKey: .versionGefragt)
        versionNeueste = try c.decodeIfPresent(String.self, forKey: .versionNeueste)
        aussortieren = try c.decodeIfPresent([String: String].self, forKey: .aussortieren) ?? [:]
        kamera = try c.decodeIfPresent(Bool.self, forKey: .kamera) ?? false
        fotosAus = try c.decodeIfPresent(Bool.self, forKey: .fotosAus) ?? false
        seite = try c.decodeIfPresent(Seite.self, forKey: .seite) ?? Seite()
    }
    func zugang(_ q: QuellenID) -> Zugang? { q == .immich ? (immich.schluessel.isEmpty && immich.url.isEmpty ? nil : immich) : server[q.rawValue] }
    mutating func setze(_ q: QuellenID, _ z: Zugang?) { if q == .immich { immich = z ?? Zugang() } else { server[q.rawValue] = z } }
    /// Gehört dieses Album zu einer Quelle, die noch eingerichtet ist?
    func kennt(_ q: QuellenID, _ album: String) -> Bool {
        switch q { case .apple: !fotosAus; case .kamera: kamera; case .ordner, .synology, .qnap, .xmp: ordner[album] != nil; default: zugang(q) != nil }
    }
    func ordner(_ q: QuellenID) -> [String: OrdnerEintrag] { ordner.filter { ($0.value.art ?? .ordner) == q } }

    /// Was mit aussortierten Fotos geschieht. Unbekanntes und hier Unmögliches zählt als Standard, damit nie aus Versehen gelöscht wird.
    /// Zeiträume haben ihre eigene Einstellung, weil es dort kein Album gibt.
    func aktion(_ q: QuellenID, zeitraum: Bool = false) -> Aktion {
        let i = zeitraum ? q.zeitinfo ?? q.info : q.info
        if let a = aussortieren[Self.name(q, zeitraum)].flatMap(Aktion.init), i.arten.contains(a) { return a }
        return i.aktion ?? .album
    }
    mutating func setze(_ q: QuellenID, _ a: Aktion, zeitraum: Bool = false) { aussortieren[Self.name(q, zeitraum)] = a == (zeitraum ? q.zeitinfo ?? q.info : q.info).aktion ? nil : a.rawValue }
    private static func name(_ q: QuellenID, _ zeitraum: Bool) -> String { q.rawValue + (zeitraum ? ".zeitraum" : "") }

    var schutz: Schutz {
        Schutz(texte: geschuetzt.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }, favoriten: favoriten)
    }

    static var testTresor: Schluesselspeicher?
    /// nil in Tests: Dann stehen die Schlüssel mit in der Datei, und der echte Schlüsselbund bleibt unberührt
    private static var tresor: Schluesselspeicher? { testTresor ?? (Ablage.echt ? Schluesselbund() : nil) }
    private static var imTresor: [QuellenID: String] = [:]          // zuletzt gelesen oder geschrieben
    private static var unlesbar: Set<QuellenID> = []                // Eintrag da, aber der Zugriff ging nicht
    private static let server = QuellenID.allCases.filter { $0.server != nil }

    static func lies() throws -> EinstellungenDatei {
        var e = try JSONDatei.lies(EinstellungenDatei.self, Ablage.einstellungen) ?? EinstellungenDatei()
        (imTresor, unlesbar) = ([:], [])
        guard let t = tresor else { return e }
        for q in server {
            guard var z = e.zugang(q), z.schluessel.isEmpty else { continue }
            do { if let s = try t.lies(q.rawValue) { z.schluessel = s; imTresor[q] = s; e.setze(q, z) } } catch { unlesbar.insert(q) }
        }
        return e
    }
    /// Steht noch ein Schlüssel aus einer früheren Version in der Datei?
    var hatKlartext: Bool { Self.tresor != nil && Self.server.contains { q in zugang(q).map { !$0.schluessel.isEmpty && Self.imTresor[q] != $0.schluessel } ?? false } }
    /// Verschiebt die Schlüssel in den Schlüsselbund. Geht das nicht, bleiben sie in der Datei, damit kein Zugang verloren geht.
    private func ohneSchluessel() -> EinstellungenDatei {
        guard let t = Self.tresor else { return self }
        var d = self
        for q in Self.server {
            guard var z = zugang(q) else {
                if Self.imTresor[q] != nil || Self.unlesbar.contains(q), (try? t.loesche(q.rawValue)) != nil { Self.imTresor[q] = nil; Self.unlesbar.remove(q) }
                continue
            }
            if z.schluessel.isEmpty { continue }
            if Self.imTresor[q] != z.schluessel {
                guard (try? t.schreibe(q.rawValue, z.schluessel)) != nil, (try? t.lies(q.rawValue)) == z.schluessel else { continue }
                Self.imTresor[q] = z.schluessel; Self.unlesbar.remove(q)
            }
            z.schluessel = ""; d.setze(q, z)
        }
        return d
    }
    func speichere() throws {
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
        try JSONDatei.schreibe(ohneSchluessel(), Ablage.einstellungen, nurFuerMich: true, lesbar: true)
    }

    /// Was eingegeben ist, gilt: https bleibt https, auch bei kleinen Tippfehlern wie „https:/“ oder „HTTPS//“.
    /// Fehlt der Vorsatz, bekommt nur eine Adresse im eigenen Netz http, alles andere https.
    static func adresse(_ s: String) -> String {
        var u = s.trimmingCharacters(in: .whitespacesAndNewlines), art: String?
        while let r = u.range(of: "^https?(:/*|//+)", options: [.regularExpression, .caseInsensitive]), !istPort(u, r) {
            art = u.lowercased().hasPrefix("https") ? "https" : "http"
            u = String(u[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        if !u.isEmpty, !u.contains("://") { u = (art ?? (imEigenenNetz(u) ? "http" : "https")) + "://" + u }
        while u.hasSuffix("/") { u.removeLast() }
        return u.hasSuffix("/api") ? String(u.dropLast(4)) : u
    }
    /// „http:8080“ meint einen Rechner namens http
    private static func istPort(_ u: String, _ r: Range<String.Index>) -> Bool { u[r].hasSuffix(":") && u[r.upperBound...].prefix { $0 != "/" }.allSatisfy(\.isNumber) }
    private static func imEigenenNetz(_ u: String) -> Bool {
        if u.hasPrefix("[") { return true }
        let host = u.prefix { $0 != "/" && $0 != ":" }.lowercased(), z = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if z.count == 4, let a = z[0], let b = z[1], z[2] != nil, z[3] != nil {
            return a == 10 || a == 127 || (a, b) == (192, 168) || (a, b) == (169, 254) || a == 172 && 16...31 ~= b || a == 100 && 64...127 ~= b
        }
        return !host.contains(".") || [".local", ".localhost", ".lan", ".home", ".box", ".intern", ".internal", ".home.arpa"].contains { host.hasSuffix($0) }
    }
}
