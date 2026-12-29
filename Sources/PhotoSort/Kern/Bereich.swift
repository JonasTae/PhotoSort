import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Wo alles liegt, was sich PhotoSort merkt.
enum Ablage {
    static var wurzel: URL = vorgabe()
    static func vorgabe() -> URL {
        if let p = ProcessInfo.processInfo.environment["PHOTOSORT_ORDNER"], !p.isEmpty { return URL(fileURLWithPath: p) }   // für Tests
        // Den Namen des Ordners kennt nur die gebaute App, aus ihrer Info.plist. Alles andere, auch jeder Testlauf, bekommt einen eigenen Ordner.
        guard let name = Bundle.main.object(forInfoDictionaryKey: "PhotoSortDatenordner") as? String, !name.isEmpty else { return FileManager.default.temporaryDirectory.appendingPathComponent("PhotoSort-ohne-App-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true) }
        return URL.applicationSupportDirectory.appendingPathComponent(name, isDirectory: true)
    }
    /// Der richtige Datenordner, kein Test. Nur dann geht es an den Schlüsselbund.
    static var echt: Bool { wurzel.deletingLastPathComponent().path == URL.applicationSupportDirectory.path }
    static var daten: URL { wurzel.appendingPathComponent("daten", isDirectory: true) }
    static var einstellungen: URL { wurzel.appendingPathComponent("einstellungen.json") }
    static var zuletzt: URL { daten.appendingPathComponent("zuletzt.json") }

    struct Zuletzt: Codable { var album_id: String?; var quelle: QuellenID? }

    /// Alle schon geladenen Alben einer Quelle, auch ohne Verbindung
    static func alben(_ quelle: QuellenID) -> [AlbumInfo] {
        let ordner = (try? FileManager.default.contentsOfDirectory(at: daten, includingPropertiesForKeys: nil)) ?? []
        return ordner.compactMap { o in
            guard let a = try? JSONDatei.lies(AlbumDatei.self, o.appendingPathComponent("album.json")), a.quelle == quelle else { return nil }
            return AlbumInfo(id: a.id, quelle: quelle, name: a.name, anzahl: a.fotos.count, aenderbar: a.aenderbar)
        }
    }
}

/// Alles zu einem Album: daten/<Kennung>/ mit album.json, analyse.json, entscheidungen.json, drehung.json, bilder/ und sicherungen/
final class Bereich: @unchecked Sendable {
    let id: String
    let ordner: URL, bilder: URL, sicherungen: URL
    private var albumDatei: URL { ordner.appendingPathComponent("album.json") }
    private var analyseDatei: URL { ordner.appendingPathComponent("analyse.json") }
    private var entscheidungDatei: URL { ordner.appendingPathComponent("entscheidungen.json") }
    private var gesichterDatei: URL { ordner.appendingPathComponent("gesichter.json") }
    private var gesehenDatei: URL { ordner.appendingPathComponent("gesehen.json") }
    private(set) var umbenannt: [String: String] = [:]   // nach dem Drehen im Original: alte Kennung -> neue
    private var standDatei: URL { ordner.appendingPathComponent("staende.json") }
    private var drehDatei: URL { ordner.appendingPathComponent("drehung.json") }
    static let leer = "bilder-geloescht"                 // liegt im Albumordner, bis die Vorschaubilder wieder da sind
    var bilderFehlen: Bool {
        get { FileManager.default.fileExists(atPath: ordner.appendingPathComponent(Self.leer).path) }
        set { if !newValue { try? FileManager.default.removeItem(at: ordner.appendingPathComponent(Self.leer)) } }
    }
    private let lock = NSRecursiveLock()
    private var dateien: [String: String] = [:]          // Foto -> Vorschaudatei
    private(set) var drehung: [String: Int] = [:]        // Foto -> Grad im Uhrzeigersinn, noch nicht im Original
    private var staende: [String: String] = [:]          // Foto -> Stand an der Quelle, aus dem das Vorschaubild stammt
    var erneuert: Set<String> = []                       // beim letzten Abgleich neu geladen, weil das Foto bearbeitet wurde
    var hinweis: String?

    init(_ id: String) throws {
        self.id = id
        ordner = Ablage.daten.appendingPathComponent(id, isDirectory: true)
        bilder = ordner.appendingPathComponent("bilder", isDirectory: true)
        sicherungen = ordner.appendingPathComponent("sicherungen", isDirectory: true)
        for d in [bilder, sicherungen] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        drehung = try JSONDatei.lies([String: Int].self, drehDatei) ?? [:]
        staende = (try? JSONDatei.lies([String: String].self, standDatei)) ?? [:]
        for n in (try? FileManager.default.contentsOfDirectory(atPath: bilder.path)) ?? [] {
            let teile = n.split(separator: ".", omittingEmptySubsequences: false)
            if teile.count == 2, teile[1] != "tmp" { dateien[String(teile[0])] = n }
        }
    }

    func gesperrt<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    func album() throws -> AlbumDatei? { try JSONDatei.lies(AlbumDatei.self, albumDatei) }
    func speichere(album: AlbumDatei) throws { try JSONDatei.schreibe(album, albumDatei) }
    func analyse() throws -> [String: Bildanalyse] { try JSONDatei.lies([String: Bildanalyse].self, analyseDatei) ?? [:] }
    func speichere(analyse: [String: Bildanalyse]) throws { try JSONDatei.schreibe(analyse, analyseDatei) }
    /// Alle Fotos, die da waren, als das Album zuletzt ganz durchgesehen war. nil: noch nie
    func gesehen() -> Set<String>? { (try? JSONDatei.lies([String].self, gesehenDatei)).flatMap { $0.map(Set.init) } }
    func speichere(gesehen: Set<String>) throws { try JSONDatei.schreibe(gesehen.sorted(), gesehenDatei) }
    func entscheidungen() throws -> Entscheidungen { try JSONDatei.lies(Entscheidungen.self, entscheidungDatei) ?? Entscheidungen() }
    func speichere(entscheidungen: Entscheidungen) throws { try JSONDatei.schreibe(entscheidungen, entscheidungDatei) }

    /// Von Hand gezeigte Gesichter
    func eigene() throws -> [String: [EigenesGesicht]] { try JSONDatei.lies([String: [EigenesGesicht]].self, gesichterDatei) ?? [:] }
    func speichere(eigene: [String: [EigenesGesicht]]) throws { try JSONDatei.schreibe(eigene.filter { !$0.value.isEmpty }, gesichterDatei) }

    /// Vorschaubild. Ein hier gedrehtes liegt als <id>.d90.jpg neben dem ursprünglichen.
    func bild(_ id: String, original: Bool = false) -> URL? {
        gesperrt {
            if !original, let g = drehung[id] {
                let u = bilder.appendingPathComponent("\(id).d\(g).jpg")
                if FileManager.default.fileExists(atPath: u.path) { return u }
            }
            return dateien[id].map { bilder.appendingPathComponent($0) }
        }
    }
    func speichereBild(_ d: Data, _ id: String, endung: String) throws {
        let n = "\(id).\(endung)"
        try d.write(to: bilder.appendingPathComponent(n), options: .atomic)
        gesperrt {
            if let alt = dateien[id], alt != n { try? FileManager.default.removeItem(at: bilder.appendingPathComponent(alt)) }
            dateien[id] = n
            // Eine Drehung von früher gilt auch für das neu geladene Bild
            if let g = drehung[id] { try? Bilddatei.drehe(bilder.appendingPathComponent(n), grad: g, nach: bilder.appendingPathComponent("\(id).d\(g).jpg")) }
        }
    }

    /// Wurde das Foto an der Quelle bearbeitet, seit das Vorschaubild geladen ist?
    func veraltet(_ f: Foto) -> Bool {
        guard let neu = f.stand, let u = bild(f.id, original: true) else { return false }
        if let alt = gesperrt({ staende[f.id] }) { return alt != neu }
        // Vor Version 1.2 geladen: Nur wenn der Stand eine Zeit ist, sagt das Alter der Datei etwas
        guard let z = Zeit.lies(neu), let da = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { return false }
        return z > da
    }
    func merke(staende fotos: [Foto]) throws {
        try gesperrt {
            let vorher = staende
            for f in fotos where f.stand != nil && dateien[f.id] != nil { staende[f.id] = f.stand }
            if staende != vorher { try JSONDatei.schreibe(staende, standDatei) }
        }
    }

    // MARK: Sicherungen

    func offeneSicherungen() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: sicherungen, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Alles, was bei irgendeinem Aussortieren im Album war, auch wenn es längst zurückgeholt ist. nil: Keine Sicherung sagt es.
    func beimAussortieren() -> Set<String>? {
        let listen = ((try? FileManager.default.contentsOfDirectory(at: sicherungen, includingPropertiesForKeys: nil)) ?? []).compactMap { (try? JSONDatei.lies(Sicherung.self, $0))?.album_vorher }
        return listen.isEmpty ? nil : listen.reduce(into: Set()) { $0.formUnion($1) }
    }

    /// Fotos, die PhotoSort aus dem Album genommen hat und zurückholen kann. `da` ist, was gerade im Album ist.
    func entfernte(ohne da: Set<String>) -> [Foto] {
        var schon = da, r: [Foto] = []; let z = Zeitraum(id)           // ein Zeitraum wandert mit, Älteres fällt heraus
        for u in offeneSicherungen().reversed() {
            guard let s = try? JSONDatei.lies(Sicherung.self, u), let fotos = s.fotos else { continue }
            let weg = Set(s.entfernt)
            for f in fotos where weg.contains(f.id) && z?.enthaelt(f) != false && schon.insert(f.id).inserted { r.append(f) }
        }
        return r
    }

    // MARK: Drehen

    /// Dreht Fotos nur in der PhotoSort weiter. Die Originale ändern sich erst später auf Wunsch.
    func drehe(_ drehungen: [String: Int]) throws {
        try gesperrt {
            for (id, grad) in drehungen where grad % 90 == 0 {
                guard let basis = bild(id, original: true) else { continue }
                let alt = drehung[id] ?? 0, neu = ((alt + grad) % 360 + 360) % 360
                if neu != 0 { try Bilddatei.drehe(basis, grad: neu, nach: bilder.appendingPathComponent("\(id).d\(neu).jpg")) }
                drehung[id] = neu == 0 ? nil : neu
                if alt != 0, alt != neu { try? FileManager.default.removeItem(at: bilder.appendingPathComponent("\(id).d\(alt).jpg")) }
                try JSONDatei.schreibe(drehung, drehDatei)
            }
        }
    }

    /// Nach dem Drehen der Originale: Das gedrehte Vorschaubild ist jetzt das richtige.
    func uebernimmDrehung(_ ergebnis: [Ergebnis]) throws {
        try gesperrt {
            guard var album = try album() else { return }
            var analyse = try analyse(), entscheidungen = try entscheidungen(), eigene = try eigene(); let hatte = !eigene.isEmpty
            for r in ergebnis where r.fehler == nil {
                guard let grad = drehung[r.id], let gedreht = bild(r.id) else { continue }
                let neu = r.neu ?? r.id, ziel = bilder.appendingPathComponent("\(neu).jpg")
                if let basis = bild(r.id, original: true), basis != gedreht { try? FileManager.default.removeItem(at: basis) }
                dateien[r.id] = nil
                if gedreht != ziel {
                    try? FileManager.default.removeItem(at: ziel)
                    try FileManager.default.moveItem(at: gedreht, to: ziel)
                }
                dateien[neu] = ziel.lastPathComponent
                drehung[r.id] = nil
                if let i = album.fotos.firstIndex(where: { $0.id == r.id }) {
                    album.fotos[i].id = neu
                    if let b = r.bytes { album.fotos[i].bytes = b }
                    if grad != 180 { (album.fotos[i].breite, album.fotos[i].hoehe) = (album.fotos[i].hoehe, album.fotos[i].breite) }
                }
                if var a = analyse.removeValue(forKey: r.id) { a.datei = ziel.lastPathComponent; analyse[neu] = a }
                entscheidungen.umbenennen(r.id, neu)
                if let e = eigene.removeValue(forKey: r.id) { eigene[neu] = e.map { var g = $0; g.grad -= grad; return g } }      // gedreht ist jetzt das Original
                if neu != r.id { umbenannt[r.id] = neu }
            }
            if let g = gesehen() { try speichere(gesehen: Set(g.map { umbenannt[$0] ?? $0 })) }
            try speichere(album: album); try speichere(analyse: analyse); try speichere(entscheidungen: entscheidungen)
            if hatte { try speichere(eigene: eigene) }
            try JSONDatei.schreibe(drehung, drehDatei)
        }
    }
}
