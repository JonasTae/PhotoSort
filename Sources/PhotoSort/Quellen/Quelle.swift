import CoreGraphics
import CryptoKit
import Foundation

enum QuellenID: String, Codable, CaseIterable, Identifiable, Sendable {
    case apple, ordner, kamera, xmp
    case immich, photoprism, nextcloud, piwigo, librephotos, lychee, synology, qnap
    var id: String { rawValue }
}

/// Was beim Anwenden mit den Fotos geschieht
enum Aktion: String, Codable, CaseIterable, Identifiable, Sendable {
    case album, ordner, markieren, kopieren, archiv, papierkorb, loeschen
    var id: String { rawValue }
    var name: String {
        switch self {
        case .album: L("Nur aus dem Album entfernen")
        case .ordner: L("In „Aussortiert“ verschieben")
        case .markieren: L("Als abgelehnt markieren")
        case .kopieren: L("Nur die behaltenen kopieren")
        case .archiv: L("Archivieren")
        case .papierkorb: L("In den Papierkorb legen")
        case .loeschen: L("Endgültig löschen")
        }
    }
    var text: String {
        switch self {
        case .album: L("Die Fotos bleiben in deiner Bibliothek und lassen sich zurückholen.")
        case .ordner: L("Die Fotos kommen in einen eigenen Unterordner und lassen sich zurückholen.")
        case .markieren: L("Die Fotos bleiben, wo sie sind. Die Markierung lässt sich zurücknehmen.")
        case .kopieren: L("Auf dem Gerät bleibt alles, wie es ist.")
        case .archiv: L("Die Fotos verschwinden aus dem Album und der normalen Ansicht, bleiben aber erhalten und lassen sich zurückholen.")
        case .papierkorb: L("Die Fotos verschwinden überall, nicht nur aus dem Album. Im Papierkorb liegen sie noch eine Weile.")
        case .loeschen: L("Die Fotos sind sofort weg und lassen sich nicht zurückholen.")
        }
    }
    /// Danach sind die Fotos nicht nur aus dem Album verschwunden
    var loescht: Bool { self == .papierkorb || self == .loeschen }
    /// Beschriftung des Knopfs
    var knopf: String {
        switch self {
        case .album: L("Aus dem Album entfernen")
        case .ordner: L("Aussortierte verschieben")
        case .markieren: L("Als abgelehnt markieren")
        case .kopieren: L("Behaltene kopieren")
        case .archiv, .papierkorb, .loeschen: name
        }
    }
    /// Kann PhotoSort die Fotos selbst zurückholen?
    func umkehrbar(_ q: QuellenID) -> Bool { switch self { case .loeschen: false; case .papierkorb: q == .immich; default: true } }
}

/// Beschreibung einer Quelle für die Oberfläche. Jede Quelle bringt ihre eigene mit.
struct Steckbrief {
    var name: String, symbol: String, unter: String, text: String
    var aktion: Aktion?                 // nil: noch nicht gebaut
    var wo = ""                         // "In Immich" … ändert sich erst etwas, wenn du es anwendest
    var bleibt = ""                     // "In deiner Immich-Bibliothek" … bleiben die Fotos erhalten
    var grenze = ""                     // was man vorher wissen sollte
    var vorher = ""                     // steht zusätzlich im Bestätigungsfenster vor dem Anwenden
    var drehen: String?                 // was beim Drehen der Originale geschieht; nil: geht hier nicht
    var neu: String?                    // was beim Sichern eines neuen Fotos geschieht; nil: geht hier nicht
    var ordner = false                  // Ordner im Dateisystem, wird über die Ordnerauswahl hinzugefügt
    var formular: Formular?             // Zugangsformular bei Servern und Clouds
    var weitere: [Aktion: String] = [:] // was hier außer `aktion` noch geht, und was dann mit den Fotos geschieht

    /// Alles, was hier zur Wahl steht. Vorn steht der Standard, bei dem die Fotos erhalten bleiben.
    var arten: [Aktion] { (aktion.map { [$0] } ?? []) + Aktion.allCases.filter { weitere[$0] != nil && $0 != aktion } }
}

/// Zugangsformular. Gezeigt werden nur die angegebenen Felder, in dieser Reihenfolge.
struct Formular {
    enum Art { case adresse, nutzer, schluessel }
    struct Feld { var art: Art; var name: String; var beispiel = "" }
    var anleitung: String               // wo man die Angaben findet
    var felder: [Feld]
    var hinweis = ""                    // nötige Rechte und Ähnliches
    var knopf = L("Verbinden")             // "Im Browser anmelden", wenn dabei der Browser aufgeht
}

extension QuellenID {
    var info: Steckbrief {
        switch self {
        case .apple: FotosApp.steckbrief
        case .ordner: Ordner.steckbrief
        case .kamera: Kamera.steckbrief
        case .xmp: Markierungen.steckbrief
        case .immich: Immich.steckbrief
        case .photoprism: PhotoPrism.steckbrief
        case .nextcloud: Nextcloud.steckbrief
        case .piwigo: Piwigo.steckbrief
        case .librephotos: LibrePhotos.steckbrief
        case .lychee: Lychee.steckbrief
        case .synology: Ordner.synology
        case .qnap: Ordner.qnap
        }
    }
    /// Für Zeiträume aus der ganzen Mediathek. Ein Album, aus dem etwas entfernt werden könnte, gibt es dort nicht. nil: Zeiträume gehen hier nicht.
    var zeitinfo: Steckbrief? { switch self { case .apple: FotosApp.zeitbrief; case .immich: Immich.zeitbrief; default: nil } }
    func info(fuer album: String) -> Steckbrief { Zeitraum(album) == nil ? info : zeitinfo ?? info }
    var gebaut: Bool { info.aktion != nil }
    static var gebaute: [QuellenID] { allCases.filter(\.gebaut) }
    /// Klasse hinter Quellen mit Zugangsdaten
    var server: ServerQuelle.Type? {
        switch self {
        case .immich: Immich.self
        case .photoprism: PhotoPrism.self
        case .nextcloud: Nextcloud.self
        case .piwigo: Piwigo.self
        case .librephotos: LibrePhotos.self
        case .lychee: Lychee.self
        default: nil
        }
    }
}

struct AlbumInfo: Identifiable, Equatable, Sendable {
    var id: String
    var quelle: QuellenID
    var name: String
    var anzahl: Int
    var titelbild: String?       // Kennung oder Pfad, je nach Quelle
    var geaendert: String?
    var geteilt = false
    var aenderbar = true
    var ort: String?
    var erreichbar = true
}

enum Zustand: Equatable {
    case verbunden, offline, fehlt, offen, fragt, abgelehnt, eingeschraenkt
    case gestoert(String)
    var mitAlben: Bool { self == .verbunden || self == .offline }
}

struct Ergebnis: Sendable {
    var id: String
    var fehler: String?
    var neu: String?             // neue Kennung, falls sie sich dabei ändert
    var bytes: Int?
    var nach: String?            // merkt sich die Sicherung je Foto: wohin eine Datei kam oder welche Werte vorher galten
    var begleiter: [String: String]?     // nur bei Ordnern: mitgezogene Dateien, alter Ort -> neuer Ort
    var rest: [String]?          // Begleitdateien, die sich nicht mitnehmen ließen, mit Grund
}

typealias Melde = @Sendable (_ schritt: String, _ n: Int, _ gesamt: Int) throws -> Void

/// Was jede Quelle können muss. Alle Aufrufe warten auf das Ergebnis und laufen deshalb nie im Hauptthread.
/// Album-Kennungen sind über alle Quellen eindeutig und heißen wie der Ordner unter daten/.
protocol Quelle: AnyObject, Sendable {
    var id: QuellenID { get }
    var parallel: Int { get }                                                        // so viele Vorschaubilder gleichzeitig
    func alben() throws -> [AlbumInfo]
    func titelbild(_ album: AlbumInfo) throws -> CGImage
    func zaehle(_ z: Zeitraum) -> Int?                                                 // nur, wenn es schnell geht
    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto]
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String)
    func hinweis(_ fehler: [(name: String, text: String)]) -> String
    func favoriten(_ fotos: [Foto]) throws -> Set<String>                              // welche davon jetzt gerade Favoriten sind
    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis]              // nur aus dem Album, nie löschen
    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis]     // eine der Arten aus dem Steckbrief
    func zurueckholen(_ s: Sicherung) throws -> Int
    func angaben(_ s: Sicherung) throws -> [Foto]?                                     // zu entfernten Fotos aus älteren Sicherungen. nil: geht hier nicht
    func original(_ foto: Foto, _ album: String, in ordner: URL) throws -> URL         // volle Auflösung, auch von entfernten Fotos. Kopien kommen in `ordner`
    func hinzufuegen(_ album: String, _ datei: URL, zu foto: Foto) throws -> String     // neues Foto neben `foto`, liefert seine Kennung
    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis]
    func kopieren(_ album: String, _ fotos: [Foto], nach ziel: URL, melde: Melde) throws -> [Ergebnis]      // nur bei Aktion.kopieren
}
extension Quelle {
    func zaehle(_ z: Zeitraum) -> Int? { nil }
    func favoriten(_ fotos: [Foto]) throws -> Set<String> { [] }
    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] {
        guard art == id.info.aktion else { throw Fehler("„\(art.name)“ geht bei \(id.info.name) nicht.") }
        return try entfernen(album, fotos)
    }
    func angaben(_ s: Sicherung) throws -> [Foto]? { nil }
    func original(_ foto: Foto, _ album: String, in ordner: URL) throws -> URL { throw Fehler("Originale von \(id.info.name) kann PhotoSort noch nicht laden.") }
    func hinzufuegen(_ album: String, _ datei: URL, zu foto: Foto) throws -> String { throw Fehler("Bei \(id.info.name) kann PhotoSort noch keine neuen Fotos sichern.") }
    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] { throw Fehler("\(id.info.name) kann Originale nicht drehen.") }
    func kopieren(_ album: String, _ fotos: [Foto], nach ziel: URL, melde: Melde) throws -> [Ergebnis] { throw Fehler("Das geht hier nicht.") }
}

typealias Zugang = EinstellungenDatei.Zugang

/// Quelle mit Zugangsdaten
protocol ServerQuelle: Quelle {
    /// `gemerkt` speichert geänderte Zugangsdaten, etwa ein erneuertes Token. Es darf aus jedem Faden kommen.
    init(_ zugang: Zugang, gemerkt: @escaping @Sendable (Zugang) -> Void)
    /// Prüft die Eingaben und liefert, was gespeichert werden soll. Wirft einen `Fehler`, wenn der Zugang nicht funktioniert.
    /// `zeige` öffnet eine Seite im Browser und zeigt dazu auf Wunsch einen Code. `weiter` wird false, wenn abgebrochen wurde.
    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang
}
extension ServerQuelle {
    static func anmelden(_ z: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void, weiter: @escaping @Sendable () -> Bool) throws -> Zugang {
        _ = try Self(z, gemerkt: { _ in }).alben(); return z
    }
}

/// Kennungen werden zu Ordner- und Dateinamen: nur Buchstaben, Ziffern, - und _.
/// Der Server steckt mit drin, damit sich Alben verschiedener Server nie vermischen.
enum Kennung {
    static func album(_ q: QuellenID, _ server: String, _ id: String) -> String { "\(q.rawValue)_\(kurz(server))_\(id)" }
    static func imServer(_ album: String) -> String { String(album.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false).last ?? "") }
    static func gueltig(_ s: String) -> Bool { !s.isEmpty && s.count < 180 && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 } }
    static func kurz(_ s: String, _ n: Int = 8) -> String { String(Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(n)) }
}

// MARK: Hintergrundarbeit

/// Führt wartende Arbeit außerhalb des Hauptthreads aus
func hintergrund<T: Sendable>(_ f: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { k in
        DispatchQueue.global(qos: .userInitiated).async { k.resume(with: Result { try f() }) }
    }
}

/// Bearbeitet alle Einträge mit höchstens `n` Fäden und wartet, bis alle fertig sind
func parallel<E: Sendable>(_ liste: [E], _ n: Int, _ f: @escaping @Sendable (E) -> Void) {
    let q = OperationQueue(); q.maxConcurrentOperationCount = n; q.qualityOfService = .userInitiated
    for e in liste { q.addOperation { autoreleasepool { f(e) } } }
    q.waitUntilAllOperationsAreFinished()
}

final class Kasten<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var w: T
    init(_ w: T) { self.w = w }
    var wert: T { lock.lock(); defer { lock.unlock() }; return w }
    @discardableResult func aendere<R>(_ f: (inout T) throws -> R) rethrows -> R { lock.lock(); defer { lock.unlock() }; return try f(&w) }
}

struct Abgebrochen: Error {}
