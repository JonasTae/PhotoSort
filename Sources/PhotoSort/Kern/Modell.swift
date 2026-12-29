import AppKit
import Observation
import SwiftUI

enum Ort: Hashable { case start, vergleich, uebersicht, quelle(QuellenID) }

struct Job: Equatable {
    var album: String
    var schritt = L("Startet")
    var n = 0
    var gesamt = 0
    var sofort = false           // schon geladen: ohne Ladeanzeige, das Album ist gleich da
}

struct Rueckfrage: Identifiable {
    let id = UUID()
    var titel: String
    var text: String
    var knopf: String
    var gefahr = false
    var nurInfo = false
    var ja: () -> Void = {}
}

/// Die Seiten im Einstellungsfenster
enum Reiter: Hashable { case serien, bewertung, aussortieren, quellen, allgemein }
enum Blatt: String, Identifiable { case aufrichten, augen; var id: String { rawValue } }

enum Filter: String, CaseIterable, Identifiable {
    case alle, offen, fertig, einzeln
    var id: String { rawValue }
    var name: String { switch self { case .alle: L("Alle"); case .offen: L("Offen"); case .fertig: L("Fertig"); case .einzeln: L("Einzelfotos") } }
}

/// Der ganze Zustand der App. Rechnen und Laden passieren im Hintergrund, geändert wird nur hier.
@MainActor @Observable final class Modell {
    // Einstellungen, gespeichert kurz nach jeder Änderung
    var einst = EinstellungenDatei() { didSet { if einst != oldValue { einstGeaendert(oldValue) } } }
    @ObservationIgnored private var einstSperre = false          // Datei war nicht lesbar: nie überschreiben
    @ObservationIgnored private var einstTimer: Task<Void, Never>?

    var ort = Ort.start { didSet { if ort != oldValue { grossZu(); ausschnitt = nil; blick = nil } } }
    var job: Job? { didSet { if job != oldValue { Mitteilung.fortschritt(job.flatMap { $0.gesamt > 0 ? Double($0.n) / Double($0.gesamt) : nil }) } } }
    var arbeitet: String?                                        // kurzer Text, solange eine Änderung läuft
    var abbruch: Kasten<Bool>?                                   // gesetzt, wenn sich diese Arbeit abbrechen lässt
    var stoerung: [QuellenID: String] = [:]                      // warum eine Quelle gerade nicht antwortet
    var hinweis: (text: String, id: UUID)?
    var frage: Rueckfrage?
    var reiter = Reiter.serien                    // welche Seite das Einstellungsfenster zeigt
    var blatt: Blatt?
    var ordnerBlatt: QuellenID?                                  // Ordner für diese Quelle hinzufügen
    @ObservationIgnored var ordnerVorgabe: URL?                  // hineingezogener Ordner für dieses Fenster
    var zugangBlatt: QuellenID?
    var quellenBlatt = false                                     // Fenster „Quelle hinzufügen“

    // Geöffnetes Album
    private(set) var bereich: Bereich?
    private(set) var album: AlbumDatei?
    private(set) var alleBilder: [Bild] = [] { didSet { bilder = alleBilder.filter { !$0.entfernt } } }
    private(set) var bilder: [Bild] = []                         // davon im Album, ohne schon aussortierte
    var augen: Augenpruefung?                                    // gehört zum Blatt „augen“
    private(set) var alleSerien: [Serie] = []
    private(set) var ent = Entscheidungen()
    @ObservationIgnored private var serieVon: [String: Int] = [:]
    @ObservationIgnored private var bildVon: [String: Bild] = [:]
    private(set) var sicherungen: [URL] = []
    // Durchgänge: War das Album schon einmal fertig, beginnt mit dem nächsten Öffnen ein neuer
    private(set) var gesehen: Set<String> = []                   // Fotos, die beim letzten Mal schon da waren
    private var frueher: Set<String> = []                        // davon in diesem Durchgang noch nicht angefasst
    @ObservationIgnored private var neuerDurchgang = false

    var aktuell = 0 { didSet { if aktuell != oldValue { blick = nil } } }      // Stelle in alleSerien
    var blick: Blick?                                            // vergrößerte Stelle in dieser Serie
    var fokus = 0
    var durch = false                                            // alles durchgesehen
    var gross = false                                            // Großansicht offen
    var tasten = false                                           // Auswahlrahmen nur bei Bedienung mit der Tastatur
    var ausschnitt: (bild: Bild, gesicht: Gesicht, rahmen: CGRect)?
    @ObservationIgnored private var vorGross: Int?

    // Quellen
    var alben: [QuellenID: [AlbumInfo]] = [:]
    var zustand: [QuellenID: Zustand] = [:]
    var laedt: Set<QuellenID> = []
    @ObservationIgnored private var halt = Kasten(false)
    @ObservationIgnored private var entTimer: Task<Void, Never>?
    @ObservationIgnored private var regelTimer: Task<Void, Never>?

    // MARK: Start

    func starten() {
        einstZiel = Ablage.einstellungen
        do { einstSperre = true; einst = try EinstellungenDatei.lies(); einstSperre = false; if einst.hatKlartext { einstSichern() } }
        catch { frage = Rueckfrage(titel: L("Die Einstellungen sind nicht lesbar"), text: L("\(meldung(error)) PhotoSort startet mit Standardwerten und lässt die Datei unverändert."), knopf: "OK", nurInfo: true) }
        themaSetzen()
        for q in eingerichtete { zustand[q] = lagevon(q) }
        // Fehlt die Einstellungsdatei oder ist sie unlesbar, bleibt alles liegen
        if !einstSperre, FileManager.default.fileExists(atPath: Ablage.einstellungen.path) { aufraeumen() }
        if let z = try? JSONDatei.lies(Ablage.Zuletzt.self, Ablage.zuletzt), let id = z.album_id, einst.kennt(z.quelle ?? .immich, id) { anfang = Task { await lokalOeffnen(id) } }
        for q in eingerichtete where q != .kamera { albenHolen(q) }
        versionPruefen()
    }

    @ObservationIgnored private var anfang: Task<Void, Never>?
    /// Das zuletzt geöffnete Album ist sofort da. Was an der Quelle neu ist, kommt gleich danach.
    private func lokalOeffnen(_ id: String) async {
        do { try await zeigen(Bereich(id)); if album != nil { standMerken(geoeffnet: false); nachNeuemSehen() } }
        catch is Abgebrochen {} catch { hinweisen(L("Das letzte Album ließ sich nicht laden. \(meldung(error))"), 8) }
    }

    private func nachNeuemSehen() {
        guard let a = album, a.quelle != .kamera, job == nil, arbeitet == nil, !gleichtAb, zustand[a.quelle] == .verbunden, let q = quelle(a.quelle) else { return }
        imHintergrundAbgleichen(q, alben[a.quelle]?.first { $0.id == a.id } ?? AlbumInfo(id: a.id, quelle: a.quelle, name: a.name, anzahl: a.fotos.count, aenderbar: a.aenderbar))
    }
    private func einstGeaendert(_ alt: EinstellungenDatei) {
        guard !einstSperre else { return }
        if alt.seite.ansicht.thema != einst.seite.ansicht.thema { themaSetzen() }
        if alt.seite.ansicht.gemeinsam != einst.seite.ansicht.gemeinsam { blick = nil }
        if alt.seite.ansicht.blind != einst.seite.ansicht.blind { blick = nil; rechnen() }
        if einst.versionen, !alt.versionen { versionPruefen(sofort: true) }
        if alt.seite.cfg != einst.seite.cfg { regelTimer?.cancel(); regelTimer = Task { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { rechnen() } } }
        if alt.schutz != einst.schutz {
            let s = einst.schutz
            var neu = alleBilder
            for i in neu.indices where !neu[i].entfernt { neu[i].geschuetzt = s.gilt(neu[i].foto) }
            alleBilder = neu
            rechnen()
        }
        einstTimer?.cancel()
        einstTimer = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { einstSichern() } }
    }
    @ObservationIgnored private var einstZiel: URL?      // Verspätetes Speichern darf nie in einem anderen Datenordner landen
    private func einstSichern() {
        einstTimer?.cancel(); einstTimer = nil
        guard !einstSperre, einstZiel == nil || Ablage.einstellungen == einstZiel else { return }
        do { try einst.speichere() } catch { hinweisen(L("Die Einstellungen ließen sich nicht speichern. \(meldung(error))"), 8) }
    }
    func themaSetzen() {
        NSApplication.shared.appearance = switch einst.seite.ansicht.thema { case "hell": NSAppearance(named: .aqua); case "dunkel": NSAppearance(named: .darkAqua); default: nil }
    }
    /// Vor dem Beenden und vor jeder Änderung am Album
    @discardableResult func allesSichern() -> Bool {
        if einstTimer != nil { einstSichern() }
        return entSichern()
    }

    func hinweisen(_ t: String, _ sekunden: Double = 3.5) {
        let id = UUID()
        withAnimation(.snappy) { hinweis = (t, id) }
        Task { try? await Task.sleep(for: .seconds(sekunden)); if hinweis?.id == id { withAnimation(.snappy) { hinweis = nil } } }
    }

    // MARK: Neue Versionen

    @ObservationIgnored var version = Version.hier               // die laufende
    @ObservationIgnored var versionHolen: @Sendable () async throws -> String = { try await Version.hole() }
    @ObservationIgnored private var versionFragt = false
    /// Steht auf der Startseite, solange der Hinweis eingeschaltet ist
    var neueVersion: String? { einst.versionen ? einst.versionNeueste.flatMap { Version.neuer($0, als: version) ? $0 : nil } : nil }
    /// Von selbst nur, wenn es eingeschaltet ist, und höchstens einmal am Tag. Klappt es nicht, bleibt das still.
    func versionPruefen(sofort: Bool = false, vonHand: Bool = false) {
        let jetzt = Date().timeIntervalSince1970
        guard !versionFragt, !version.isEmpty, vonHand || einst.versionen, vonHand || sofort || abs(jetzt - (einst.versionGefragt ?? 0)) > 86_400 else { return }
        versionFragt = true
        Task {
            defer { versionFragt = false }
            do {
                let v = try await versionHolen()
                einst.versionGefragt = jetzt; einst.versionNeueste = v
                guard vonHand else { return }
                if !Version.neuer(v, als: version) { hinweisen(L("PhotoSort \(version) ist die neueste Version."), 5) }
                else if frage == nil { frage = Rueckfrage(titel: L("PhotoSort \(v) ist da"), text: L("Du hast Version \(version)."), knopf: L("Zur Download-Seite")) { NSWorkspace.shared.open(Version.seite) } }
            } catch { if vonHand { hinweisen(L("Die neueste Version ließ sich nicht abfragen. \(meldung(error))"), 7) } }
        }
    }

    // MARK: Quellen

    func quelle(_ q: QuellenID) -> Quelle? {
        switch q {
        case .apple: return testQuelle ?? FotosApp()
        case .ordner, .synology, .qnap: return Ordner(einst.ordner(q), q)
        case .xmp: return Markierungen(einst.ordner(.xmp))
        case .kamera: return kamera
        default:
            guard let z = einst.zugang(q), let s = q.server else { return nil }
            if let da = verbunden[q], da.zugang == z { return da.quelle }
            // Ein Objekt je Zugang, damit Anmeldungen erhalten bleiben
            let neu = s.init(z) { [weak self] n in DispatchQueue.main.async { self?.zugangErneuert(q, n) } }
            verbunden[q] = (z, neu)
            return neu
        }
    }
    @ObservationIgnored private var verbunden: [QuellenID: (zugang: Zugang, quelle: Quelle)] = [:]
    @ObservationIgnored private lazy var kamera: Quelle = Kamera()
    private func zugangErneuert(_ q: QuellenID, _ z: Zugang) {
        guard einst.zugang(q) != nil else { return }      // inzwischen getrennt
        if let da = verbunden[q] { verbunden[q] = (z, da.quelle) }
        einst.setze(q, z); einstSichern()
    }

    func zugang(_ q: QuellenID) -> Bool { einst.zugang(q) != nil }
    /// Quellen, die in der Seitenleiste stehen: nur, was wirklich eingerichtet ist
    var eingerichtete: [QuellenID] { QuellenID.gebaute.filter(eingerichtet) }
    func eingerichtet(_ q: QuellenID) -> Bool {
        switch q { case .apple: !einst.fotosAus && (zustand[.apple] ?? lagevon(.apple)) != .offen; case .kamera: einst.kamera; case .ordner, .synology, .qnap, .xmp: !einst.ordner(q).isEmpty; default: einst.zugang(q) != nil }
    }
    /// Aus dem Fenster „Quelle hinzufügen“: öffnet, was für diese Quelle als Nächstes nötig ist
    func hinzufuegen(_ q: QuellenID) {
        switch q {
        case .apple: einst.fotosAus = false; ort = .quelle(q); if lagevon(.apple) == .offen { Task { _ = await fotosErlauben() } }
        case .kamera: einst.kamera = true; ort = .quelle(q)
        default: if q.info.ordner { ordnerBlatt = q } else if einst.zugang(q) != nil { ort = .quelle(q) } else { zugangBlatt = q }
        }
    }
    /// Aus der Seitenleiste nehmen. Nachgefragt wird, wo man zum Wiederholen etwas neu eingeben müsste.
    func entfernen(_ q: QuellenID) {
        switch q {
        case .apple, .kamera:
            guard entSichern() else { return }
            if q == .apple { einst.fotosAus = true } else { einst.kamera = false }
            vergessen(q)
            hinweisen(L("„\(q.info.name)“ ist entfernt. Zurück kommt die Quelle mit „Quelle hinzufügen“."), 5)
        default:
            guard q.info.ordner else { return trennen(q) }
            let namen = einst.ordner(q).values.map { ($0.pfad as NSString).lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let liste = namen.prefix(5).map { "„\($0)“" }.joined(separator: ", ") + (namen.count > 5 ? L(" und \(namen.count - 5) weitere") : "")
            frage = Rueckfrage(titel: L("\(q.info.name) aus der Seitenleiste entfernen?"), text: L("Aus der Liste \(namen.count == 1 ? L("verschwindet") : L("verschwinden")) \(liste). Die Vorschaubilder werden gelöscht, deine eigenen Dateien bleiben, wie sie sind. Deine Auswahl ist wieder da, wenn du \(namen.count == 1 ? L("den Ordner") : L("die Ordner")) erneut hinzufügst."), knopf: L("Entfernen")) { [self] in
                guard entSichern() else { return }
                for id in einst.ordner(q).keys { einst.ordner[id] = nil }
                vergessen(q)
            }
        }
    }
    /// Was gerade noch lädt, darf die entfernte Quelle nicht wieder füllen
    private func vergessen(_ q: QuellenID) { ladung[q, default: 0] += 1; laedt.remove(q); alben[q] = nil; stoerung[q] = nil; zustand[q] = nil; verlasse(q); wegraeumen() }
    /// Schließt, was zu einer entfernten Quelle gehört, und löscht im Hintergrund, was davon geladen war
    private func wegraeumen() {
        if let l = ladend, job != nil, !einst.kennt(l.quelle, l.id) { abbrechen() }
        if let a = album, !einst.kennt(a.quelle, a.id) { schliessen() }
        einstSichern(); aufraeumen()
    }
    private func schliessen() {
        nachladen?.halt.aendere { $0 = true }; nachladen = nil
        entTimer?.cancel(); entTimer = nil; regelTimer?.cancel()
        bereich = nil; album = nil; alleBilder = []; augen = nil; alleSerien = []; ent = Entscheidungen(); serieVon = [:]; bildVon = [:]; sicherungen = []; gesehen = []; frueher = []
        verlauf = []; zukunft = []; stellen = []; aktuell = 0; fokus = 0; durch = false; gross = false; ausschnitt = nil; blick = nil; blatt = nil
        if ort == .vergleich || ort == .uebersicht { ort = .start }
    }
    private func aufraeumen() {
        let e = einst, davor = raeumt, laufend = laeuftNoch.filter { id, l in !e.kennt(l.quelle, id) }.map(\.value.task)
        raeumNr += 1; let nr = raeumNr
        raeumt = Task {
            await davor?.value
            for t in laufend { await t.value }                       // Abgebrochenes erst auslaufen lassen, sonst schreibt es wieder hinein
            do { try await hintergrund { try Speicher.aufraeumen { e.kennt($0, $1) } } } catch { hinweisen(L("Nicht alles ließ sich löschen. \(meldung(error))"), 7) }
            if nr == raeumNr { raeumt = nil }
        }
    }
    private(set) var raeumt: Task<Void, Never>?
    @ObservationIgnored private var raeumNr = 0
    @ObservationIgnored private var ladend: (quelle: QuellenID, id: String)?
    @ObservationIgnored private var ladung: [QuellenID: Int] = [:]
    /// Von Hand neu laden: sagt am Ende, was herauskam. Fehlt der Zugriff, zeigt die Quelle selbst, was zu tun ist.
    func aktualisieren(_ q: QuellenID) {
        albenHolen(q, melden: true)
        if zustand[q] != .verbunden { ort = .quelle(q) }
    }
    private func verlasse(_ q: QuellenID) { if ort == .quelle(q), !eingerichtet(q) { ort = .start } }
    @ObservationIgnored var testQuelle: Quelle?                  // nur für Tests, damit sie nie an die echte Mediathek gehen

    private func lagevon(_ q: QuellenID) -> Zustand {
        switch q {
        case .apple: testQuelle != nil ? .verbunden : FotosApp.erlaubnis()
        default: q.server != nil && einst.zugang(q) == nil ? .fehlt : .verbunden
        }
    }

    func albenHolen(_ q: QuellenID, melden: Bool = false) {
        guard q.gebaut, !laedt.contains(q) else { return }
        zustand[q] = lagevon(q)
        guard zustand[q] == .verbunden, let quelle = quelle(q) else { if q.server != nil { alben[q] = [] }; return }
        laedt.insert(q)
        let nr = ladung[q, default: 0]
        Task {
            do {
                let neu = try await hintergrund { try quelle.alben() }
                guard nr == ladung[q, default: 0] else { return }
                // Bei Geräten steht der neueste Monat vorn
                alben[q] = q == .kamera ? neu.sorted { ($0.geaendert ?? "") > ($1.geaendert ?? "") } : neu.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                stoerung[q] = nil; zeitraeumeZaehlen(q, quelle)
                if melden { hinweisen(L("\(q.info.name): aktualisiert, \(q.info.ordner ? ordnerzahl(neu.count) : anzahl(neu.count, "Album", "Alben")).")) }
            } catch {
                let da = await (try? hintergrund { Ablage.alben(q) }) ?? []
                guard nr == ladung[q, default: 0] else { return }
                stoerung[q] = meldung(error); alben[q] = da.filter { Zeitraum($0.id) == nil }
                if melden { hinweisen(L("\(q.info.name) ließ sich nicht aktualisieren. \(meldung(error))"), 7) }
                zustand[q] = da.isEmpty ? .gestoert(meldung(error)) : .offline
            }
            laedt.remove(q)
        }
    }

    func fotosErlauben() async -> Bool {
        zustand[.apple] = .fragt
        zustand[.apple] = testQuelle != nil ? .verbunden : await FotosApp.erlauben()
        if zustand[.apple] == .verbunden { albenHolen(.apple); return true }
        return false
    }

    /// Prüft den Zugang und speichert ihn nur, wenn er funktioniert. Leeres Schlüsselfeld heißt: den gespeicherten behalten.
    func verbinden(_ q: QuellenID, _ eingabe: Zugang, zeige: @escaping @Sendable (URL, String?) -> Void = { _, _ in }, weiter: @escaping @Sendable () -> Bool = { true }) async throws {
        guard let s = q.server, let f = q.info.formular else { return }
        var z = eingabe; let alt = einst.zugang(q)
        z.schluessel = z.schluessel.trimmingCharacters(in: .whitespacesAndNewlines); z.nutzer = z.nutzer.trimmingCharacters(in: .whitespacesAndNewlines)
        let arten = f.felder.map(\.art)
        if arten.contains(.adresse) {
            z.url = EinstellungenDatei.adresse(z.url)
            guard z.url.hasPrefix("http://") || z.url.hasPrefix("https://"), URL(string: z.url)?.host != nil else { throw Fehler("Bitte prüfe die Adresse.") }
        }
        // Ein gespeicherter Schlüssel gilt nur für denselben Server und Nutzer. Von http auf https zu wechseln, ist derselbe Server.
        if arten.contains(.schluessel), z.schluessel.isEmpty, let a = alt, a.url == z.url || a.url.hasPrefix("http://") && "https" + a.url.dropFirst(4) == z.url, !arten.contains(.nutzer) || a.nutzer == z.nutzer { z.schluessel = a.schluessel }
        for x in f.felder where (x.art == .adresse ? z.url : x.art == .nutzer ? z.nutzer : z.schluessel).isEmpty { throw Fehler("Bitte fülle „\(x.name)“ aus.") }
        let e = z
        let fertig = try await hintergrund { try s.anmelden(e, zeige: zeige, weiter: weiter) }
        guard weiter() else { throw Abgebrochen() }
        verbunden[q] = nil; ladung[q, default: 0] += 1
        einst.setze(q, fertig); einstSichern()
        laedt.remove(q); albenHolen(q)
    }
    func trennen(_ q: QuellenID) {
        frage = Rueckfrage(titel: L("Zugang zu \(q.info.name) entfernen?"), text: L("Die Zugangsdaten und die geladenen Vorschaubilder werden hier gelöscht. \(q.info.wo) ändert sich nichts. Deine Auswahl ist wieder da, wenn du dich erneut verbindest."), knopf: L("Entfernen")) { [self] in
            guard entSichern() else { return }
            einst.setze(q, nil); verbunden[q] = nil; vergessen(q)
        }
    }
    func ordnerDazu(_ url: URL, unterordner: Bool, art: QuellenID = .ordner) async throws {
        let (id, e) = try await hintergrund { try art == .xmp ? Markierungen.pruefe(url, unterordner: unterordner) : Ordner.pruefe(url, unterordner: unterordner, art: art) }
        einst.ordner[id] = e
        ort = .quelle(art)
        oeffnen(AlbumInfo(id: id, quelle: art, name: (e.pfad as NSString).lastPathComponent, anzahl: 0, ort: e.pfad), neuLaden: true)
        laedt.remove(art); albenHolen(art)
    }
    func ordnerVergessen(_ a: AlbumInfo) {
        frage = Rueckfrage(titel: L("„\(a.name)“ aus der Liste nehmen?"), text: L("Die Vorschaubilder werden gelöscht, der Ordner und seine Fotos bleiben, wie sie sind. Deine Auswahl ist wieder da, wenn du ihn erneut hinzufügst."), knopf: L("Aus der Liste nehmen")) { [self] in
            guard entSichern() else { return }
            einst.ordner[a.id] = nil; alben[a.quelle]?.removeAll { $0.id == a.id }; verlasse(a.quelle); wegraeumen()
        }
    }

    // MARK: Hineingezogene Ordner

    /// Ordner aus dem Finder, ins Fenster oder auf das Dock-Symbol gezogen
    func ordnerFallen(_ urls: [URL]) {
        let ordner = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        guard !ordner.isEmpty else { return hinweisen(L("Zieh einen Ordner mit Fotos hierher, keine einzelnen Dateien."), 5) }
        guard job == nil, arbeitet == nil, blatt == nil, ordnerBlatt == nil, zugangBlatt == nil, !quellenBlatt, frage == nil else { return hinweisen(L("Gerade ist noch etwas offen. Zieh den Ordner danach noch einmal hierher."), 5) }
        arbeitet = L("Ordner wird geprüft …")
        Task {
            await anfang?.value                                      // beim Start erst das letzte Album
            var erster: AlbumInfo?, fragen: URL?, fehler: [String] = []
            for u in ordner {
                do {
                    let (id, neu, beides) = try await hintergrund { try Ordner.blick(u) }
                    if einst.ordner[id] == nil {
                        if beides, ordner.count == 1 { fragen = u; break }
                        einst.ordner[id] = neu
                    }
                    if erster == nil { erster = AlbumInfo(id: id, quelle: .ordner, name: u.lastPathComponent, anzahl: 0, ort: neu.pfad) }
                } catch { fehler.append(ordner.count > 1 ? "\(u.lastPathComponent): \(meldung(error))" : meldung(error)) }
            }
            arbeitet = nil
            if let u = fragen { ordnerVorgabe = u; ordnerBlatt = .ordner; return }
            if !fehler.isEmpty { frage = Rueckfrage(titel: fehler.count == 1 ? L("Der Ordner ließ sich nicht hinzufügen") : L("\(fehler.count) Ordner ließen sich nicht hinzufügen"), text: fehler.joined(separator: "\n"), knopf: "OK", nurInfo: true) }
            if let a = erster { ort = .quelle(.ordner); oeffnen(a); laedt.remove(.ordner); ladung[.ordner, default: 0] += 1; albenHolen(.ordner) }
        }
    }

    // MARK: Beispielalbum

    func beispielOeffnen() {
        guard job == nil, arbeitet == nil else { return }
        arbeitet = L("Beispielalbum wird angelegt …")
        Task {
            do { try await hintergrund { try Beispiel.anlegen() } } catch { arbeitet = nil; frage = Rueckfrage(titel: L("Das hat nicht geklappt"), text: meldung(error), knopf: "OK", nurInfo: true); return }
            arbeitet = nil
            einst.ordner[Beispiel.kennung] = .init(pfad: Beispiel.pfad, unterordner: false)
            oeffnen(AlbumInfo(id: Beispiel.kennung, quelle: .ordner, name: Beispiel.name, anzahl: 0, ort: Beispiel.pfad))
            laedt.remove(.ordner); ladung[.ordner, default: 0] += 1; albenHolen(.ordner)
        }
    }

    // MARK: Speicher

    func speicherMessen() async -> Speicher.Stand { let o = album?.id; return await (try? hintergrund { Speicher.messen(ohne: o) }) ?? .init() }
    func vorschauenLoeschen() async -> String {
        guard job == nil, arbeitet == nil else { return L("Warte, bis das Album fertig geladen ist.") }
        arbeitet = L("Vorschaubilder werden gelöscht …"); defer { arbeitet = nil }
        let o = album?.id
        do { return L("\(try await hintergrund { try Speicher.vorschauenLoeschen(ohne: o) }.formatted(.byteCount(style: .file))) freigegeben.") } catch { return meldung(error) }
    }

    // MARK: Zeiträume aus der ganzen Mediathek

    /// Die festen Vorgaben, dahinter selbst gewählte, die schon einmal offen waren
    func zeitraeume(_ q: QuellenID) -> [AlbumInfo] {
        guard q.zeitinfo != nil, zustand[q]?.mitAlben == true else { return [] }
        let eigene = einst.seite.alben.keys.compactMap { Zeitraum($0) }.filter { $0.quelle == q && $0.fest }.sorted { $0.grenzen().von > $1.grenzen().von }
        return (Zeitraum.vorgaben.map { Zeitraum(q, monate: $0) } + eigene).map { $0.album(zeitzahl[$0.id] ?? 0) }
    }
    private(set) var zeitzahl: [String: Int] = [:]
    private func zeitraeumeZaehlen(_ q: QuellenID, _ quelle: Quelle) {
        let z = zeitraeume(q).compactMap { Zeitraum($0.id) }; if z.isEmpty { return }
        Task { if let n = try? await hintergrund({ z.compactMap { x in quelle.zaehle(x).map { (x.id, $0) } } }) { for (id, k) in n { zeitzahl[id] = k } } }
    }
    /// Nur aus der Liste. Vorschaubilder und Auswahl bleiben liegen, falls er wieder gewählt wird.
    func zeitraumVergessen(_ a: AlbumInfo) { einst.seite.alben[a.id] = nil }

    // MARK: Album öffnen

    /// Zuletzt geöffnete Alben, das neueste zuerst
    var zuletzt: [AlbumInfo] {
        QuellenID.gebaute.flatMap { (alben[$0] ?? []) + zeitraeume($0) }.compactMap { a in stand(a)?.zuletzt.map { (a, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func oeffnen(_ a: AlbumInfo, neuLaden: Bool = false) {
        guard job == nil, arbeitet == nil else { return }
        if a.id == album?.id, !neuLaden { ort = .vergleich; nachNeuemSehen(); return }
        guard entSichern() else { return }
        nachladen?.halt.aendere { $0 = true }; nachladen = nil
        let q = a.quelle, offline = zustand[q] == .offline
        guard let quelle = quelle(q) else { return hinweisen(L("\(q.info.name) ist noch nicht eingerichtet.")) }
        let halt = Kasten(false); self.halt = halt
        let da = !neuLaden && !offline && raeumt == nil && Ablauf.vollstaendig(a.id)
        job = Job(album: a.name, sofort: da)
        // Liegt alles schon hier, soll nichts aufblitzen. Dauert es trotzdem, etwa weil neu ausgewertet wird, kommt der Fortschritt ins Fenster.
        if da { Task { try? await Task.sleep(for: .milliseconds(300)); if self.halt === halt, job != nil { job?.sofort = false } } }
        let letzte = Kasten(Date.distantPast), beginn = Date()
        let melde: Melde = { [weak self] s, n, g in
            if halt.wert { throw Abgebrochen() }
            // Höchstens zwanzigmal in der Sekunde zeichnen
            let jetzt = Date()
            guard letzte.aendere({ if n == 0 || n == g || jetzt.timeIntervalSince($0) > 0.05 { $0 = jetzt; return true }; return false }) else { return }
            DispatchQueue.main.async { if self?.halt === halt, self?.job != nil { self?.job?.schritt = s; self?.job?.n = n; self?.job?.gesamt = g } }
        }
        ladend = (q, a.id)
        neuerDurchgang = neuLaden
        let davor = laeuftNoch[a.id]?.task, raeumt = raeumt          // dasselbe Album, gerade abgebrochen: nie zweimal zugleich schreiben
        laeuftNoch[a.id] = (q, Task {
            await davor?.value; await raeumt?.value
            do {
                let b = try await hintergrund {
                    if halt.wert { throw Abgebrochen() }
                    let b = offline || da ? try Bereich(a.id) : try Ablauf.abgleichen(quelle, a, melde)
                    if a.id == Beispiel.kennung { try Beispiel.analysieren(b) }
                    try Ablauf.entscheidungenUebernehmen(b)
                    try Ablauf.analysieren(b, melde)
                    return b
                }
                if halt.wert { return }                              // die Oberfläche ist längst weiter
                try await zeigen(b)
                if da { imHintergrundAbgleichen(quelle, a) }
                try? JSONDatei.schreibe(Ablage.Zuletzt(album_id: a.id, quelle: q), Ablage.zuletzt)
                standMerken(geoeffnet: true)
                job = nil; ort = serien.isEmpty ? .uebersicht : .vergleich
                let offen = serien.filter { !istFertig($0) }.count
                Mitteilung.fertig(L("„\(a.name)“ ist bereit"), serien.isEmpty ? L("Keine ähnlichen Fotos gefunden.") : offen == 0 ? L("Du hast schon alles durchgesehen.") : L("\(anzahl(offen, "Serie wartet", "Serien warten")) auf dich."), seit: beginn, an: einst.mitteilen)
                if !da || !darfAendern || b.hinweis != nil { hinweisen(b.hinweis ?? (darfAendern ? L("„\(a.name)“ ist geöffnet.") : L("Aus „\(a.name)“ lässt sich nichts entfernen, du kannst hier nur vergleichen.")), b.hinweis != nil ? 12 : darfAendern ? 3 : 7) }
            } catch {
                if halt.wert { return }
                job = nil
                if !(error is Abgebrochen) {
                    frage = Rueckfrage(titel: L("„\(a.name)“ ließ sich nicht öffnen"), text: meldung(error), knopf: "OK", nurInfo: true)
                    Mitteilung.fertig(L("„\(a.name)“ ließ sich nicht öffnen"), meldung(error), seit: beginn, an: einst.mitteilen)
                }
            }
        })
    }
    @ObservationIgnored private var nachladen: (halt: Kasten<Bool>, task: Task<Void, Never>)?
    var gleichtAb: Bool { nachladen != nil }

    /// Das Album ist schon zu sehen. Hat sich an der Quelle etwas geändert, kommt es dazu, ohne dass jemand warten muss.
    private func imHintergrundAbgleichen(_ quelle: Quelle, _ a: AlbumInfo) {
        let halt = Kasten(false)
        let t = Task {
            do {
                let b = try await hintergrund {
                    let melde: Melde = { _, _, _ in if halt.wert { throw Abgebrochen() } }
                    let b = try Ablauf.abgleichen(quelle, a, melde)
                    if a.id == Beispiel.kennung { try Beispiel.analysieren(b) }
                    try Ablauf.analysieren(b, melde)
                    return b
                }
                // Mitten in einer Bestätigung oder der Großansicht soll sich nichts verschieben
                while !halt.wert, blatt != nil || frage != nil || gross { try await Task.sleep(for: .milliseconds(200)) }
                guard !halt.wert, let alt = album, alt.id == a.id, arbeitet == nil, let neu = try b.album() else { return }
                if neu.fotos != alt.fotos || !b.erneuert.isEmpty || neu.aenderbar != alt.aenderbar || Set(alleBilder.map(\.id)) != Set((neu.fotos + b.entfernte(ohne: Set(neu.fotos.map(\.id)))).map(\.id).filter { b.bild($0) != nil }) {
                    guard entSichern() else { return }
                    let vorher = Set(alt.fotos.map(\.id)), jetzt = Set(neu.fotos.map(\.id)), dazu = jetzt.subtracting(vorher).count, weg = Zeitraum(a.id) == nil ? vorher.subtracting(jetzt).count : 0      // aus einem Zeitraum fällt von selbst etwas heraus
                    try await zeigen(b)
                    if durch, let s = weiterMit { let o = ort; zeige(s, merken: false); ort = o }      // gleich zu den neuen
                    let teile = [dazu > 0 ? anzahl(dazu, "neues Foto", "neue Fotos") : nil, weg > 0 ? L("\(anzahl(weg, "Foto ist", "Fotos sind")) nicht mehr da") : nil].compactMap { $0 }
                    if !teile.isEmpty { hinweisen(L("Aktualisiert: \(teile.joined(separator: ", "))."), 5) }
                }
            } catch { if !halt.wert, !(error is Abgebrochen) { hinweisen(L("Du siehst den letzten Stand. \(meldung(error))"), 7) } }
            if nachladen?.halt === halt { nachladen = nil }
        }
        nachladen = (halt, t)
        laeuftNoch[a.id] = (a.quelle, t)
    }
    /// Vor jeder Änderung: Der Abgleich im Hintergrund darf nicht gleichzeitig schreiben
    private func ruhe() async {
        guard let n = nachladen else { return }
        n.halt.aendere { $0 = true }; await n.task.value
    }
    @ObservationIgnored private var laeuftNoch: [String: (quelle: QuellenID, task: Task<Void, Never>)] = [:]
    /// Wirkt sofort. Was im Hintergrund noch läuft, hört beim nächsten Schritt auf, und was schon geladen ist, bleibt.
    func abbrechen() { halt.aendere { $0 = true }; job = nil }
    /// Ebenso beim Kopieren
    func arbeitAbbrechen() {
        guard let h = abbruch else { return }
        h.aendere { $0 = true }; arbeitet = nil; abbruch = nil; arbeitNr += 1; Mitteilung.fortschritt(nil)
        hinweisen(L("Abgebrochen. Was schon fertig war, bleibt."), 5)
    }
    @ObservationIgnored private var arbeitNr = 0
    @ObservationIgnored private var arbeitTask: Task<Void, Never>?
    func neuLaden() {
        guard let a = album else { return }
        oeffnen(alben[a.quelle]?.first { $0.id == a.id } ?? AlbumInfo(id: a.id, quelle: a.quelle, name: a.name, anzahl: a.fotos.count, aenderbar: a.aenderbar), neuLaden: true)
    }

    /// Liest alles Gespeicherte und rechnet neu. begleiter: Fotos, bei deren Serie es weitergeht, das wichtigste zuerst.
    private func zeigen(_ b: Bereich, begleiter: [String]? = nil) async throws {
        let schutz = einst.schutz, regler = einst.seite.cfg, davor = album?.id == b.id ? ent.fotos : nil
        let (a, bilder, gelesen, s, damals) = try await hintergrund {
            guard let a = try b.album() else { throw Fehler("Dieses Album ist noch nicht geladen.") }
            if b.bilderFehlen { throw Fehler("Die Vorschaubilder von „\(a.name)“ sind gelöscht. Öffne das Album noch einmal, sobald \(a.quelle.info.name) erreichbar ist.") }
            let e = try b.entscheidungen(), bilder = bilderLaden(b, a, try b.analyse(), schutz: schutz)
            return (a, bilder, e, Serien.bilde(bilder, regler, gruppen: e.gruppen), b.gesehen() == nil ? b.beimAussortieren() : nil)
        }
        guard einst.kennt(a.quelle, a.id) else { throw Abgebrochen() }      // inzwischen entfernt
        let gleich = album?.id == a.id; var e = gelesen
        if !gleich || neuerDurchgang {
            neuerDurchgang = false
            (gesehen, frueher) = ([], [])
            // Noch nie ganz durchgesehen, dann gibt es keinen Vermerk. Wurde schon aussortiert, zählt, was damals im Album war. Neu heißt nur, was nachweislich später kam.
            let entschieden = Set(e.fotos.filter(\.value.done).keys), offen = s.contains { x in (x.mehrere || mitEinzelnen) && !x.nurGeschuetzt && !x.fotos.allSatisfy { $0.entfernt || $0.geschuetzt || entschieden.contains($0.id) } }
            let alle = Set(a.fotos.map(\.id)), fertig = !offen && !entschieden.isEmpty
            if let g = b.gesehen() { gesehen = g } else if fertig { gesehen = alle }
            else if !b.offeneSicherungen().isEmpty { gesehen = damals.map { $0.union(entschieden).union(s.filter { !$0.mehrere }.map { $0.fotos[0].id }) } ?? alle }
            if fertig { durchgangMerken(b, alle) }
            frueher = gesehen
        } else if !b.umbenannt.isEmpty {
            gesehen = Set(gesehen.map { b.umbenannt[$0] ?? $0 }); frueher = Set(frueher.map { b.umbenannt[$0] ?? $0 })
        }
        // Beim Abgleich im Hintergrund geht das Entscheiden weiter. Was seit dem Lesen dazukam, gilt.
        if gleich, let davor {
            let neu = Set(davor.keys).union(ent.fotos.keys).filter { davor[$0] != ent.fotos[$0] }
            for k in neu { e.fotos[b.umbenannt[k] ?? k] = ent.fotos[k] }
            if !neu.isEmpty { spaeterSichern() }
        }
        bereich = b; album = a; alleBilder = bilder; ent = e
        if !b.umbenannt.isEmpty { stellen = stellen.map { b.umbenannt[$0] ?? $0 } }
        // Nur was sich wirklich zurückholen lässt: Stehen alle Fotos einer Sicherung noch im Album, wurde nichts entfernt
        let da = Set(a.fotos.map(\.id))
        sicherungen = b.offeneSicherungen().filter { u in (try? JSONDatei.lies(Sicherung.self, u)).map { !Set($0.entfernt).isSubset(of: da) } ?? false }
        if !gleich { verlauf = []; zukunft = []; stellen = []; aktuell = 0; fokus = 0; durch = false; blick = nil; alleSerien = [] }
        uebernimm(s, behalten: gleich)
        for id in begleiter ?? [] { if let i = serieVon[id] { if serien.contains(where: { $0.id == alleSerien[i].id }) { aktuell = i; fokus = 0; break } } }
    }
    private func durchgangMerken(_ b: Bereich, _ ids: Set<String>) {
        let alt = b.gesehen() ?? [], neu = alt.union(ids)
        if neu != alt { try? b.speichere(gesehen: neu) }
    }
    private func rechnen() {
        guard album != nil else { return }
        uebernimm(Serien.bilde(alleBilder, einst.seite.cfg, gruppen: ent.gruppen), behalten: true)
    }
    private func uebernimm(_ neu: [Serie], behalten: Bool) {
        let s = blind ? neu.map(\.blind) : neu
        let vorher = alleSerien.indices.contains(aktuell) ? alleSerien[aktuell].id : nil
        alleSerien = s
        serieVon = [:]; bildVon = [:]
        for (i, g) in s.enumerated() { for p in g.fotos { serieVon[p.id] = i; bildVon[p.id] = p } }
        if behalten, let v = vorher, let i = serieVon[v] { aktuell = i } else {
            let i = s.firstIndex { !istFertig($0) && zeigt($0) }
            aktuell = i ?? s.firstIndex(where: zeigt) ?? 0; durch = i == nil; fokus = 0
        }
        if !zeigt(aktuell), let i = s.firstIndex(where: zeigt) { aktuell = i; fokus = 0 }
        if serien.isEmpty { durch = true }
        fokus = min(fokus, max(0, (serie?.fotos.count ?? 1) - 1))
        standMerken(geoeffnet: false)
    }

    // MARK: Was gerade gilt

    var mitEinzelnen: Bool { einst.seite.ansicht.einzeln }
    var blind: Bool { einst.seite.ansicht.blind }
    private func zeigt(_ s: Serie) -> Bool { !s.nurGeschuetzt && (s.mehrere || mitEinzelnen) }
    private func zeigt(_ i: Int) -> Bool { alleSerien.indices.contains(i) && zeigt(alleSerien[i]) }
    /// Was durchgesehen wird: alle Serien, auf Wunsch auch Einzelfotos
    var serien: [Serie] { alleSerien.filter(zeigt) }
    var serie: Serie? { alleSerien.indices.contains(aktuell) ? alleSerien[aktuell] : nil }
    var fokusBild: Bild? { serie.flatMap { $0.fotos.indices.contains(fokus) ? $0.fotos[fokus] : nil } }

    func behalten(_ p: Bild) -> Bool {
        if p.geschuetzt { return true }
        if p.entfernt { return ent.fotos[p.id]?.keep == true }        // zum Zurückholen vorgemerkt
        if let e = ent.fotos[p.id] { return e.keep }
        guard let i = serieVon[p.id], alleSerien[i].mehrere else { return true }
        guard let b = alleSerien[i].bestes else { return true }       // Ohne Vorschlag bleibt alles, bis jemand etwas anderes sagt
        return b == p.id
    }
    func bestaetigt(_ p: Bild) -> Bool { ent.fotos[p.id]?.done == true }
    func istFertig(_ s: Serie) -> Bool { s.mehrere ? s.fotos.allSatisfy { $0.entfernt || $0.geschuetzt || bestaetigt($0) } : s.fotos[0].entfernt || bestaetigt(s.fotos[0]) }
    /// In einem früheren Durchgang entschieden und seitdem nicht angefasst
    func istFrueher(_ s: Serie) -> Bool { !frueher.isEmpty && istFertig(s) && s.da.allSatisfy { frueher.contains($0.id) } }
    /// Neu dazugekommen, seit das Album zuletzt fertig war
    func istNeu(_ p: Bild) -> Bool { !p.entfernt && !gesehen.isEmpty && !gesehen.contains(p.id) }
    /// Die Serien dieses Durchgangs. Beim ersten Mal sind das alle.
    var durchgang: [Serie] { frueher.isEmpty ? serien : serien.filter { !istFrueher($0) } }
    var hatFruehere: Bool { !frueher.isEmpty }
    var raus: [Bild] { bilder.filter { bestaetigt($0) && !behalten($0) } }
    /// Aussortierte Fotos, die wieder ins Album sollen
    var zurueck: [Bild] { alleBilder.filter { $0.entfernt && behalten($0) } }
    func bild(_ id: String) -> Bild? { bildVon[id] }

    var info: Steckbrief { album.map { $0.quelle.info(fuer: $0.id) } ?? QuellenID.immich.info }
    var imZeitraum: Bool { album.map { Zeitraum($0.id) != nil } ?? false }
    var alsOrdner: Bool { info.ordner }
    var aktion: Aktion { einst.aktion(album?.quelle ?? .immich, zeitraum: imZeitraum) }        // aus den Einstellungen
    /// „im Album“, damit jede Sprache ihre eigene Wendung hat
    var imBehaelter: String { alsOrdner ? L("im Ordner") : aktion == .kopieren ? L("im Gerät") : imZeitraum ? L("im Zeitraum") : L("im Album") }
    var darfAendern: Bool { album?.aenderbar == true }
    var anwendenName: String { aktion.knopf }
    /// Mit Punkten, wenn vorher noch etwas zu beantworten ist
    var anwendenTitel: String { aktion.loescht || aktion == .kopieren ? "\(aktion.knopf) …" : aktion.knopf }
    /// Wie viel Platz frei wird. nil, wenn das nicht gewünscht ist, die Fotos erhalten bleiben oder keine Größe bekannt ist.
    /// Mindestens, weil Begleitdateien und Videos von Live Photos dazukommen und manche Quelle nicht jede Größe nennt.
    var platzText: String? {
        guard einst.speicherplatz, aktion.loescht else { return nil }
        let n = raus.reduce(Int64(0)) { $0 + Int64($1.foto.bytes ?? 0) }
        guard n > 0 else { return nil }
        let g = n.formatted(.byteCount(style: .file))
        return aktion == .loeschen ? L("Dadurch werden mindestens \(g) frei.") : L("Zusammen belegen sie mindestens \(g). Frei wird der Platz erst, wenn der Papierkorb geleert ist.")
    }
    /// Was mit den Fotos dieser Quelle dann genau geschieht
    var aktionText: String { info.weitere[aktion] ?? aktion.text }
    static let einstellbar = L("Was mit aussortierten Fotos geschieht, legst du in den Einstellungen unter „Aussortieren“ fest.")
    var imAlbum: Bool { album != nil && job == nil && arbeitet == nil }
    var imVergleich: Bool { imAlbum && ort == .vergleich && !durch && serie != nil }

    /// Fortschritt je Album, damit die Startseite ihn auch für andere Alben zeigen kann.
    /// Bei Immich zählt wie bisher der Name, sonst die Kennung.
    static func standName(_ q: QuellenID, _ id: String, _ name: String) -> String { q == .immich && Zeitraum(id) == nil ? name : id }
    func stand(_ a: AlbumInfo) -> EinstellungenDatei.AlbumStand? { einst.seite.alben[Self.standName(a.quelle, a.id, a.name)] }
    private func standMerken(geoeffnet: Bool) {
        guard let a = album else { return }
        let s = alleSerien.filter { $0.mehrere && !$0.nurGeschuetzt }, k = Self.standName(a.quelle, a.id, a.name), jetzt = (Date().timeIntervalSince1970 * 1000).rounded()
        let neu = EinstellungenDatei.AlbumStand(serien: s.count, fertig: s.filter(istFertig).count, raus: raus.count, zuletzt: geoeffnet ? jetzt : einst.seite.alben[k]?.zuletzt ?? jetzt)
        if einst.seite.alben[k] != neu { einst.seite.alben[k] = neu }
    }

    // MARK: Entscheiden

    struct Schritt { var serie: String?, fokus: Int; var vorher: [String: Entscheidung?], nachher: [String: Entscheidung?] }
    private(set) var verlauf: [Schritt] = []
    private(set) var zukunft: [Schritt] = []

    private func aendere(_ neu: [String: Entscheidung?]) {
        var alt: [String: Entscheidung?] = [:]
        for k in neu.keys { alt.updateValue(ent.fotos[k], forKey: k) }
        frueher.subtract(neu.keys)
        verlauf.append(Schritt(serie: serie?.id, fokus: fokus, vorher: alt, nachher: neu)); if verlauf.count > 200 { verlauf.removeFirst() }
        zukunft = []
        setze(neu)
    }
    private func setze(_ neu: [String: Entscheidung?]) {
        for (k, v) in neu { ent.fotos[k] = v }
        standMerken(geoeffnet: false)
        spaeterSichern()
    }
    private func spaeterSichern() {
        entTimer?.cancel()
        entTimer = Task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { entSichern() } }
    }
    @discardableResult private func entSichern() -> Bool {
        guard entTimer != nil, let b = bereich else { return true }
        entTimer?.cancel()
        do { try b.gesperrt { try b.speichere(entscheidungen: ent) }; entTimer = nil; return true }
        catch { hinweisen(L("Deine Auswahl ließ sich nicht speichern. \(meldung(error))"), 10); return false }
    }
    private func schritt(_ von: ReferenceWritableKeyPath<Modell, [Schritt]>, _ nach: ReferenceWritableKeyPath<Modell, [Schritt]>, zurueck: Bool) {
        guard imAlbum, let s = self[keyPath: von].popLast() else { return }
        self[keyPath: nach].append(s)
        setze(zurueck ? s.vorher : s.nachher)
        if let id = s.serie, let i = alleSerien.firstIndex(where: { $0.id == id }) { aktuell = i; fokus = min(s.fokus, alleSerien[i].fotos.count - 1); durch = false }
        if ort != .vergleich { ort = .vergleich }
    }
    func widerrufen() { schritt(\.verlauf, \.zukunft, zurueck: true) }
    func wiederholen() { schritt(\.zukunft, \.verlauf, zurueck: false) }

    func umschalten(_ p: Bild) {
        if p.geschuetzt {
            return hinweisen(einst.favoriten && p.foto.favorit == true ? L("Favoriten bleiben immer. Ändern kannst du das in den Einstellungen unter „Aussortieren“.") : L("Geschützte Fotos bleiben immer und lassen sich nicht abwählen."), 5)
        }
        if p.entfernt, !darfAendern { return hinweisen(L("Dieses Album lässt sich gerade nicht ändern.")) }
        aendere([p.id: Entscheidung(keep: !behalten(p), done: p.entfernt || bestaetigt(p))])
    }
    func nurDieses(_ s: Serie, _ p: Bild) { if p.entfernt { return umschalten(p) }; aendere(Dictionary(uniqueKeysWithValues: s.da.map { ($0.id, Entscheidung(keep: $0.id == p.id || $0.geschuetzt, done: bestaetigt($0))) })) }
    func alleBehalten(_ s: Serie) { aendere(Dictionary(uniqueKeysWithValues: s.da.map { ($0.id, Entscheidung(keep: true, done: bestaetigt($0))) })) }
    func vorschlagen(_ s: Serie) { aendere(Dictionary(uniqueKeysWithValues: s.fotos.map { ($0.id, nil) })) }
    func wiederOeffnen(_ s: Serie) { aendere(Dictionary(uniqueKeysWithValues: s.da.compactMap { p in ent.fotos[p.id].map { (p.id, Entscheidung(keep: $0.keep, done: false)) } })) }

    func fertigWeiter() {
        if let s = serie, zeigt(s), !s.da.isEmpty { aendere(Dictionary(uniqueKeysWithValues: s.da.map { ($0.id, Entscheidung(keep: behalten($0), done: true, blind: blind && !bestaetigt($0) ? true : ent.fotos[$0.id]?.blind)) })) }
        naechsteOffene()
    }

    // MARK: Blättern

    /// Wo es vor den letzten Sprüngen war, das Neueste hinten. Blättern mit den Pfeilen zählt nicht als Sprung.
    private(set) var stellen: [String] = []
    private func stelleMerken() {
        guard !durch, let s = serie, zeigt(s), stellen.last != s.id else { return }
        stellen.append(s.id); if stellen.count > 200 { stellen.removeFirst() }
    }
    /// Zurück zur Serie vor dem letzten Sprung. Die Auswahl bleibt, wie sie ist.
    func letzteStelle() {
        guard imAlbum else { return }
        while let id = stellen.popLast() {
            // Inzwischen können Serien anders zusammengesetzt, ausgeblendet oder gerade zu sehen sein
            guard let i = serieVon[id], zeigt(i), i != aktuell || durch || ort != .vergleich else { continue }
            return zeige(alleSerien[i], merken: false)
        }
        hinweisen(L("Weiter zurück geht es nicht."))
    }

    func zeige(_ s: Serie, merken: Bool = true) {
        guard let i = alleSerien.firstIndex(where: { $0.id == s.id }) else { return }
        if merken, i != aktuell { stelleMerken() }
        aktuell = i; fokus = 0; durch = false; ort = .vergleich
    }
    func blaettern(_ d: Int) {
        let s = serien; guard !s.isEmpty else { return }
        if durch { durch = false; ort = .vergleich; return }
        if let hier = s.firstIndex(where: { $0.id == serie?.id }) { return zeige(s[max(0, min(s.count - 1, hier + d))], merken: false) }
        // Hier steht etwas Ausgeblendetes, zum Beispiel nach dem Widerrufen: weiter zur nächsten sichtbaren Serie, nicht an den Anfang
        let davor = alleSerien[..<min(aktuell, alleSerien.count)].last(where: zeigt), danach = alleSerien.dropFirst(aktuell + 1).first(where: zeigt)
        if let z = d < 0 ? davor ?? danach : danach ?? davor { zeige(z, merken: false) }
    }
    func naechsteOffene() {
        let hier = aktuell
        let offen = alleSerien.indices.filter { zeigt($0) && !istFertig(alleSerien[$0]) }
        if let i = offen.first(where: { $0 > hier }) ?? offen.first { zeige(alleSerien[i]) } else { if let b = bereich, let a = album, ent.fotos.contains(where: \.value.done) { durchgangMerken(b, Set(a.fotos.map(\.id))) }; stelleMerken(); durch = true; ort = .vergleich }
    }
    /// Weiter geht es bei der zuletzt gezeigten Serie, wenn sie noch offen ist, sonst bei der nächsten offenen
    var weiterMit: Serie? {
        let offen = alleSerien.indices.filter { zeigt($0) && !istFertig(alleSerien[$0]) }
        return (offen.first { $0 >= aktuell } ?? offen.first).map { alleSerien[$0] }
    }
    func fokusVerschieben(_ d: Int) { fokus = max(0, min((serie?.fotos.count ?? 1) - 1, fokus + d)); tasten = true }
    func einzelneZeigen(_ an: Bool) {
        einst.seite.ansicht.einzeln = an
        if !zeigt(aktuell), let i = alleSerien.indices.first(where: { zeigt($0) && $0 > aktuell }) ?? alleSerien.indices.last(where: { zeigt($0) }) { aktuell = i; fokus = 0 }
        if an { if durch, weiterMit != nil { naechsteOffene() } } else if serien.isEmpty { durch = true }
    }

    func grossAuf(_ s: Serie? = nil, _ p: Bild? = nil) {
        ausschnitt = nil
        if let s, let i = alleSerien.firstIndex(where: { $0.id == s.id }), i != aktuell { vorGross = aktuell; aktuell = i; fokus = 0 }
        if let p, let i = serie?.fotos.firstIndex(where: { $0.id == p.id }) { fokus = i }
        if fokusBild != nil { withAnimation(.snappy(duration: 0.2)) { gross = true } }
    }
    func grossZu() {
        guard gross else { return }
        withAnimation(.snappy(duration: 0.2)) { gross = false }
        blick = nil
        if let v = vorGross { aktuell = v; fokus = 0; vorGross = nil }        // Einzelfotos öffnen nur die Großansicht
    }

    // MARK: Vergrößern

    var gezoomt: Bool { (blick?.faktor ?? 1) > 1 }
    /// Die vergrößerte Stelle, wie sie auf diesem Foto liegt. nil: Es ist ganz zu sehen.
    func blick(auf p: Bild) -> Blick? {
        guard let b = blick, let fotos = serie?.fotos else { return nil }
        if b.bild == p.id { return b }
        guard einst.seite.ansicht.gemeinsam, let von = fotos.first(where: { $0.id == b.bild }) else { return nil }
        return Blick(faktor: b.faktor, ort: Blick.entsprechung(b.ort, von, p), bild: p.id)
    }
    /// Vergrößert um eine Stelle
    func zoomen(_ p: Bild, _ ort: CGPoint) {
        ausschnitt = nil
        blick = Blick(faktor: 1, ort: Blick.klemme(ort), bild: p.id)
        withAnimation(.snappy(duration: 0.25)) { blick?.faktor = Blick.nah }
    }
    /// Zurück zum ganzen Foto. Die Stelle bleibt, damit es sich um sie herum verkleinert.
    func ganzZeigen() { withAnimation(.snappy(duration: 0.25)) { blick?.faktor = 1 } }

    // MARK: Am Album ändern

    /// Vor jeder Änderung in der Fotos-App: Fehlt die Erlaubnis, fragt macOS jetzt danach
    private func zugriff() async throws -> Quelle {
        guard let q = album?.quelle, let quelle = quelle(q) else { throw Fehler("\(info.name) ist nicht eingerichtet. Deine Auswahl bleibt gespeichert.") }
        if q == .apple, lagevon(.apple) != .verbunden, await !fotosErlauben() {
            throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen. Erlaube den vollen Zugriff in den Systemeinstellungen unter „Datenschutz & Sicherheit“, „Fotos“. Deine Auswahl bleibt gespeichert.")
        }
        return quelle
    }
    private func arbeite(_ text: String, _ titel: String, _ f: @escaping (Quelle, Bereich) async throws -> Void) {
        guard imAlbum, let b = bereich, entSichern() else { return }
        arbeitet = text; arbeitNr += 1
        let nr = arbeitNr, davor = arbeitTask
        arbeitTask = Task {
            await davor?.value                                       // Abgebrochenes erst auslaufen lassen
            await ruhe()
            guard nr == arbeitNr else { return }
            do { try await f(zugriff(), b) } catch is Abgebrochen {} catch { if nr == arbeitNr { frage = Rueckfrage(titel: titel, text: meldung(error), knopf: "OK", nurInfo: true) } }
            guard nr == arbeitNr else { return }
            arbeitet = nil; abbruch = nil; Mitteilung.fortschritt(nil)
        }
    }

    /// Macht mit den aussortierten Fotos, was in den Einstellungen steht, ohne noch einmal zu fragen. Nur vor dem Löschen fragt PhotoSort nach.
    func anwenden(bestaetigt: Bool = false) {
        let hier = durch ? nil : serie?.fotos.map(\.id)
        let ids = Set(raus.map(\.id)), schutz = einst.schutz, a = aktion
        guard !ids.isEmpty, darfAendern, arbeitet == nil else { return }
        if a.loescht, !bestaetigt {
            let n = anzahl(ids.count, "Foto", "Fotos")
            frage = Rueckfrage(titel: a == .loeschen ? L("\(n) endgültig löschen?") : L("\(n) in den Papierkorb legen?"), text: [info.weitere[a], platzText, L("Betroffen sind nur Serien, die du mit „Fertig“ bestätigt hast."), Self.einstellbar].compactMap { $0 }.joined(separator: "\n\n"),
                               knopf: a.knopf, gefahr: true) { [self] in anwenden(bestaetigt: true) }
            return
        }
        if a == .kopieren { return kopierenFragen() }
        let laeuft = switch a { case .ordner: L("Fotos werden verschoben …"); case .markieren: L("Fotos werden markiert …"); case .archiv: L("Fotos werden archiviert …"); case .papierkorb: L("Fotos kommen in den Papierkorb …"); case .loeschen: L("Fotos werden gelöscht …"); default: L("Fotos werden aus dem Album genommen …") }
        arbeite(laeuft, L("Das hat nicht geklappt")) { [self] q, b in
            let r = try await hintergrund { try Ablauf.anwenden(q, b, ids, schutz: schutz, art: a) }
            // Was in diesen Serien geblieben ist, ist jetzt entschieden wie in einem früheren Durchgang
            frueher.formUnion(alleSerien.filter { istFertig($0) && $0.fotos.contains { ids.contains($0.id) } }.flatMap(\.da).map(\.id).filter { !ids.contains($0) })
            try await zeigen(b, begleiter: hier); albenHolen(q.id)
            let wie = switch a { case .ordner: L("nach „Aussortiert“ verschoben"); case .markieren: L("als abgelehnt markiert"); case .archiv: L("archiviert"); case .papierkorb: L("in den Papierkorb gelegt"); case .loeschen: L("endgültig gelöscht"); default: L("aus dem Album entfernt") }
            let rest = r.rest.isEmpty ? "" : L("Diese Begleitdateien ließen sich nicht mitnehmen: ") + r.rest.prefix(5).joined(separator: ", ") + (r.rest.count > 5 ? " …" : "")
            if r.fehler.isEmpty, rest.isEmpty { hinweisen("\(anzahl(r.entfernt, "Foto", "Fotos")) \(wie). \(Self.einstellbar)", 6) }
            else if r.fehler.isEmpty { frage = Rueckfrage(titel: "\(anzahl(r.entfernt, "Foto", "Fotos")) \(wie)", text: rest, knopf: "OK", nurInfo: true) }
            else { frage = Rueckfrage(titel: L("\(r.entfernt) von \(r.entfernt + r.fehler.count) Fotos \(wie)"), text: L("Bei den übrigen hat es nicht geklappt: ") + r.fehler.prefix(5).map { "\($0.0) \($0.1)" }.joined(separator: ", ") + (r.fehler.count > 5 ? " …" : "") + (rest.isEmpty ? "" : "\n\n" + rest), knopf: "OK", nurInfo: true) }
        }
    }
    /// Alles außer den aussortierten Fotos, in einen Ordner auf dem Mac
    /// Geht vom Album aus, damit auch Fotos ohne Vorschaubild mitkommen
    var bleibende: [Foto] { let w = Set(raus.map(\.id)); return (album?.fotos ?? []).filter { !w.contains($0.id) } }
    private func kopierenFragen() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = L("Hierher kopieren"); p.message = L("Wohin sollen die \(anzahl(bleibende.count, "Foto", "Fotos"))?")
        p.begin { [weak self] r in if r == .OK, let u = p.url { MainActor.assumeIsolated { self?.kopieren(nach: u) } } }
    }
    func kopieren(nach ziel: URL) {
        let fotos = bleibende, halt = Kasten(false), beginn = Date(), namen = Dictionary(fotos.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        abbruch = halt
        arbeite(L("Fotos werden kopiert …"), L("Das Kopieren hat nicht geklappt")) { [self] q, b in
            let melde: Melde = { _, n, g in if halt.wert { throw Abgebrochen() }; DispatchQueue.main.async { if !halt.wert, self.arbeitet != nil { self.arbeitet = L("Fotos werden kopiert, \(n) von \(g)"); Mitteilung.fortschritt(g > 0 ? Double(n) / Double(g) : nil) } } }
            let r = try await hintergrund { try q.kopieren(b.id, fotos, nach: ziel, melde: melde) }
            if halt.wert { return }
            let schlecht = r.filter { $0.fehler != nil }, gut = r.count - schlecht.count
            Mitteilung.fertig(L("Kopieren abgeschlossen"), L("\(gut) von \(r.count) Fotos sind in „\(ziel.lastPathComponent)“."), seit: beginn, an: einst.mitteilen)
            if schlecht.isEmpty { hinweisen(L("\(anzahl(gut, "Foto ist", "Fotos sind")) in „\(ziel.lastPathComponent)“."), 6) }
            else { frage = Rueckfrage(titel: L("\(gut) von \(r.count) Fotos kopiert"), text: L("Nicht geklappt: ") + schlecht.prefix(5).map { e in "\(namen[e.id] ?? "") \(e.fehler ?? "")" }.joined(separator: ", ") + (schlecht.count > 5 ? " …" : ""), knopf: "OK", nurInfo: true) }
        }
    }
    static func wann(_ u: URL) -> String {
        let n = Array(u.deletingPathExtension().lastPathComponent); guard n.count >= 16 else { return L("zuletzt") }
        let iso = String(n[0..<10]) + "T" + String(n[11..<13]) + ":" + String(n[14..<16]) + ":00"
        return Zeit.lies(iso).map { L("am \($0.formatted(date: .long, time: .shortened))") } ?? L("zuletzt")
    }
    func zurueckholenFragen() {
        guard let s = sicherungen.last else { return }
        frage = Rueckfrage(titel: L("Entfernte Fotos zurückholen?"), text: L("Die Fotos, die du \(Self.wann(s)) aussortiert hast, \(aktion == .markieren ? L("sind dann nicht mehr als abgelehnt markiert") : L("kommen wieder \(alsOrdner ? L("an ihren alten Platz im Ordner") : L("ins Album")) „\(album?.name ?? "")“"))."), knopf: L("Zurückholen")) { [self] in
            arbeite(L("Fotos werden zurückgeholt …"), L("Das Zurückholen hat nicht geklappt")) { [self] q, b in
                let n = try await hintergrund { let n = try Ablauf.zurueckholen(q, b, s); try Ablauf.analysieren(b) { _, _, _ in }; return n }
                verlauf = []; zukunft = []
                try await zeigen(b); albenHolen(q.id)
                hinweisen(L("\(anzahl(n, "Foto ist", "Fotos sind")) wieder \(imBehaelter)."), 5)
            }
        }
    }

    /// Holt die in den Serien angeklickten Fotos wieder ins Album
    func hinzufuegen() {
        let ids = Set(zurueck.map(\.id)), hier = serie?.fotos.map(\.id) ?? []
        guard !ids.isEmpty, darfAendern else { return }
        arbeite(L("Fotos werden zurückgeholt …"), L("Das Zurückholen hat nicht geklappt")) { [self] q, b in
            let r = try await hintergrund { let r = try Ablauf.zurueckholen(q, b, nur: ids); try Ablauf.analysieren(b) { _, _, _ in }; return r }
            // Sie gehören zu früheren Entscheidungen und sind nicht neu
            if !gesehen.isEmpty { gesehen.formUnion(r.da) }
            if !frueher.isEmpty { frueher.formUnion(r.da) }
            verlauf = []; zukunft = []
            try await zeigen(b, begleiter: hier); albenHolen(q.id)
            if let f = r.fehler { frage = Rueckfrage(titel: L("\(r.da.count) von \(ids.count) Fotos zurückgeholt"), text: f, knopf: "OK", nurInfo: true) }
            else { hinweisen(L("\(anzahl(r.da.count, "Foto ist", "Fotos sind")) wieder \(imBehaelter)."), 5) }
        }
    }

    // MARK: Gesichter tauschen

    /// Hat hier jemand die Augen zu, und gibt es in der Serie noch andere Aufnahmen?
    func augenZu(_ p: Bild) -> Bool {
        p.kopie == nil && tauschMoeglich(p) && p.hauptgesichter.contains { (Serien.augen($0) ?? 1) < Augenpruefung.zu }
    }
    /// Tauschen geht immer, ob Augen zu sind oder nicht
    func tauschMoeglich(_ p: Bild) -> Bool { gesichterMoeglich && !p.entfernt && !p.gesichter.isEmpty && !augenQuellen(p).isEmpty }
    /// Auch schon aussortierte Aufnahmen können ein Gesicht mit offenen Augen haben
    private func augenQuellen(_ p: Bild) -> [Bild] { (serieVon[p.id].map { alleSerien[$0].fotos } ?? []).filter { $0.id != p.id && $0.kopie == nil && !$0.gesichter.isEmpty } }
    func augenPruefen(_ p: Bild) {
        guard tauschMoeglich(p), let s = serieVon[p.id].map({ alleSerien[$0] }) else { return }
        let a = Augenpruefung(p, augenQuellen(p), serie: s)
        augen = a; blatt = .augen; a.pruefe()
    }
    /// Setzt das Foto in voller Auflösung zusammen und legt es als neues ins Album. Die Originale bleiben, wie sie sind.
    func augenSichern(_ a: Augenpruefung) {
        let wahl = a.wahl, grund = a.bild, einzeln = a.gesicht != nil; blatt = nil; augen = nil
        guard !wahl.isEmpty, darfAendern else { return }
        let fertig = serieVon[grund.id].map { istFertig(alleSerien[$0]) } ?? false
        arbeite(L("Foto wird in voller Auflösung zusammengesetzt …"), L("Das neue Foto ließ sich nicht sichern")) { [self] q, b in
            guard let alt = album else { return }
            let info = AlbumInfo(id: alt.id, quelle: alt.quelle, name: alt.name, anzahl: alt.fotos.count, aenderbar: alt.aenderbar)
            let (neu, genau, frisch) = try await hintergrund {
                let (id, genau) = try Ablauf.zusammensetzen(q, b, grund, wahl, einzeln: einzeln)
                var e = try b.entscheidungen(); e.fotos[id] = Entscheidung(keep: true, done: fertig); e.zusammengesetzt.insert(id); try b.speichere(entscheidungen: e)
                let frisch = try Ablauf.abgleichen(q, info) { _, _, _ in }         // kennt schon das neue Vorschaubild
                try Ablauf.analysieren(frisch) { _, _, _ in }
                return (id, genau, frisch)
            }
            try await zeigen(frisch, begleiter: [neu, grund.id]); albenHolen(q.id)
            if let i = serie?.fotos.firstIndex(where: { $0.id == neu }) { fokus = i }
            hinweisen(bild(neu) == nil ? L("Das neue Foto ist gesichert und erscheint, sobald \(info.quelle.info.name) es verarbeitet hat.") : L("Das neue Foto ist \(imBehaelter). Die Originale sind unverändert.") + (genau ? L(" Sieh es dir groß an, vielleicht ist ein Übergang zu sehen.") : ""), 6)
        }
    }

    // MARK: Gesichter auf den Fotos

    /// Die gezeichneten Gesichter des Beispielalbums erkennt die Bilderkennung nicht
    var gesichterMoeglich: Bool { imAlbum && album?.id != Beispiel.kennung }
    /// Sucht für genau dieses Gesicht Alternativen in der Serie und auf Fotos bis zwei Minuten davor und danach
    func gesichtSuchen(_ p: Bild, _ g: Gesicht) {
        guard gesichterMoeglich, !p.entfernt, let s = serieVon[p.id].map({ alleSerien[$0] }) else { return }
        ausschnitt = nil
        let a = Augenpruefung(p, g, serie: s, umher: alleBilder)
        augen = a; blatt = .augen; a.pruefe()
    }
    /// Fügt an dieser Stelle ein Gesicht hinzu und sucht es auf den anderen Fotos der Serie.
    /// `person`: Es ist ein schon hinzugefügtes, das hier nur fehlte. `rahmen`: Es ist schon erkannt und soll mit verglichen werden.
    func gesichtDazu(_ p: Bild, _ ort: CGPoint, person: String? = nil, rahmen: CGRect? = nil) {
        guard gesichterMoeglich, let b = bereich, let s = serieVon[p.id].map({ alleSerien[$0] }) else { return }
        let andere = person == nil ? s.fotos.filter { $0.id != p.id } : [], wer = person ?? String(format: "%.0f", Date().timeIntervalSince1970 * 1000)
        ausschnitt = nil; arbeitet = andere.isEmpty ? L("Gesicht wird hinzugefügt …") : L("Gesicht wird in der Serie gesucht …")
        Task {
            do {
                let f = try await hintergrund { try Gesichtersuche.dazu(p, ort, rahmen: rahmen, andere: andere) }
                try eigeneAendern(b) { e in
                    for (id, r) in f.orte { e[id, default: []].removeAll { $0.person == wer }; e[id]!.append(EigenesGesicht(r, wer, grad: b.drehung[id] ?? 0)) }
                }
                let n = f.orte.count - 1, wo = andere.isEmpty ? "" : n == 0 ? L(" Auf den anderen Fotos der Serie war es nicht zu finden. Du kannst es dort mit Rechtsklick zeigen.") : n == andere.count ? L(" Es ist auf allen Fotos der Serie gefunden.") : L(" Gefunden auf \(n) von \(andere.count) anderen Fotos der Serie. Auf den übrigen kannst du es mit Rechtsklick zeigen.")
                hinweisen((f.erkannt ? L("Gesicht hinzugefügt.") : L("Rahmen hinzugefügt, ein Gesicht ist hier nicht sicher zu erkennen.")) + wo, 6)
            } catch { frage = Rueckfrage(titel: L("Das Gesicht ließ sich nicht hinzufügen"), text: meldung(error), knopf: "OK", nurInfo: true) }
            arbeitet = nil
        }
    }
    /// Hinzugefügte Gesichter der Serie, die auf diesem Foto noch fehlen
    func fehlendeGesichter(_ p: Bild) -> [String] {
        let hier = Set(p.eigene.compactMap(\.person))
        return Set((serieVon[p.id].map { alleSerien[$0].fotos } ?? []).flatMap(\.eigene).compactMap(\.person)).subtracting(hier).sorted()
    }
    func gesichtWeg(_ p: Bild, _ person: String, ueberall: Bool) {
        gesichtAendern { e in for id in ueberall ? Array(e.keys) : [p.id] { e[id]?.removeAll { $0.person == person } } }
    }
    func gesichtGroesse(_ p: Bild, _ person: String, _ mal: Double) {
        gesichtAendern { e in
            guard let i = e[p.id]?.firstIndex(where: { $0.person == person }), var g = e[p.id]?[i], (0.01...0.9).contains(max(g.w, g.h) * mal) else { return }
            (g.x, g.y, g.w, g.h) = (g.x + g.w * (1 - mal) / 2, g.y + g.h * (1 - mal) / 2, g.w * mal, g.h * mal); e[p.id]![i] = g
        }
    }
    private func gesichtAendern(_ f: (inout [String: [EigenesGesicht]]) -> Void) {
        guard imAlbum, let b = bereich else { return }
        ausschnitt = nil
        do { try eigeneAendern(b, f) } catch { hinweisen(L("Das ließ sich nicht speichern. \(meldung(error))"), 6) }
    }
    private func eigeneAendern(_ b: Bereich, _ f: (inout [String: [EigenesGesicht]]) -> Void) throws {
        var e = try b.eigene(); f(&e); try b.speichere(eigene: e)
        guard bereich === b else { return }
        var neu = alleBilder
        for i in neu.indices { let g = (e[neu[i].id] ?? []).map { $0.gesicht(bei: neu[i].dreh) }.sorted { $0.person! < $1.person! }; if neu[i].eigene != g { neu[i].eigene = g } }
        alleBilder = neu; rechnen()
    }

    // MARK: Drehen. Erst nur hier, mit neuer Bewertung und neuen Serien. Das Original folgt auf Wunsch.

    var gedrehte: [Bild] { bilder.filter { $0.dreh != 0 } }
    var liegende: [Bild] { bilder.filter { $0.liegtUm != 0 } }

    func drehen(_ drehungen: [String: Int], begleiter: [String], _ danach: @escaping () -> Void = {}) {
        guard imAlbum, let b = bereich, !drehungen.isEmpty, entSichern() else { return }
        arbeitet = L("Wird gedreht …")
        Task {
            do {
                await ruhe()
                try await hintergrund { try b.drehe(drehungen); try Ablauf.analysieren(b) { _, _, _ in } }
                try await zeigen(b, begleiter: begleiter); danach()
            } catch { frage = Rueckfrage(titel: L("Das Drehen hat nicht geklappt"), text: meldung(error), knopf: "OK", nurInfo: true) }
            arbeitet = nil
        }
    }
    func drehen(_ p: Bild, _ grad: Int) {
        guard let s = serie else { return }
        blick = nil
        let andere = s.fotos.map(\.id).filter { $0 != p.id }
        drehen([p.id: grad], begleiter: andere.isEmpty || gross ? [p.id] + andere : andere + [p.id]) { [self] in
            if let i = serie?.fotos.firstIndex(where: { $0.id == p.id }) { fokus = i; hinweisen(info.drehen == nil ? L("Gedreht, nur hier in PhotoSort.") : L("Gedreht. Ins Original kommt es über das Menü „Album“.")) }
            else { hinweisen(L("Gedreht. Das Foto gehört jetzt zu einer anderen Serie."), 5) }
        }
    }
    func aufrichten(_ ids: [String]) {
        let n = ids.count, hier = serie?.fotos.map(\.id) ?? []
        blatt = nil
        drehen(Dictionary(uniqueKeysWithValues: ids.compactMap { i in bild(i).map { (i, $0.liegtUm) } }), begleiter: hier) { [self] in
            hinweisen(L("\(anzahl(n, "Foto ist", "Fotos sind")) aufgerichtet, die Serien sind neu gebildet."), 5)
        }
    }
    func originaleDrehenFragen() {
        let n = gedrehte.count; guard n > 0, let wie = info.drehen else { return }
        frage = Rueckfrage(titel: L("\(anzahl(n, "Foto", "Fotos")) im Original drehen?"), text: wie, knopf: L("Originale drehen")) { [self] in
            arbeite(L("Originale werden gedreht …"), L("Das Drehen hat nicht geklappt")) { [self] q, b in
                let hier = serie?.fotos.map(\.id) ?? []
                let r = try await hintergrund { try Ablauf.originaleDrehen(q, b) { _, _, _ in } }
                verlauf = []; zukunft = []      // Kennungen können sich geändert haben
                try await zeigen(b, begleiter: hier)
                if r.offen.isEmpty { hinweisen(L("\(anzahl(r.gedreht, "Original ist", "Originale sind")) gedreht."), 5) }
                else { frage = Rueckfrage(titel: L("\(r.gedreht) von \(r.gedreht + r.offen.count) Originalen gedreht"), text: L("Die übrigen bleiben nur hier gedreht:\n") + r.offen.prefix(6).joined(separator: "\n") + (r.offen.count > 6 ? L("\nund \(r.offen.count - 6) weitere") : ""), knopf: "OK", nurInfo: true) }
            }
        }
    }
}
