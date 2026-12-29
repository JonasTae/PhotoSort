import CoreGraphics
import Foundation
import Kombinieren
import Observation

/// Sucht auf Knopfdruck andere Aufnahmen der Gesichter auf einem Foto und ordnet sie, die besten zuerst. Wählen lässt sich jede.
/// Gerechnet wird mit den Vorschaubildern und nur auf diesem Mac. Am Album ändert sich dabei nichts.
@MainActor @Observable final class Augenpruefung {
    nonisolated static let zu = Montage.zu
    /// Ein Gesicht, das ersetzt wird: wo es sitzt, im Verhältnis zur Bildgröße, und aus welchem Foto das neue kommt
    struct Wahl: Sendable { var ort: CGRect; var aus: Bild; var dort: CGRect; var teil: Teil }
    /// So weit vor und nach dem Foto wird auch außerhalb der Serie gesucht, wenn es um ein einzelnes Gesicht geht
    nonisolated static let umkreis = 120.0

    let bild: Bild, fotos: [Bild], namen: [String]              // fotos[0] ist das Foto selbst
    private(set) var montage: Montage?
    private(set) var personen: [Person] = []
    private(set) var ergebnis: CGImage?
    private(set) var rechnet = true
    var vorher = false                                          // gezeigt wird das Foto, wie es war
    private(set) var fehler: String?
    private let schonOffen: String?                             // ein anderes Foto, auf dem alle die Augen offen haben
    let gesicht: Gesicht?                                       // gesetzt: Es geht nur um dieses eine Gesicht, egal ob die Augen zu sind
    private let fremd: Set<Int>                                 // Fotos aus anderen Serien
    private(set) var stand: (n: Int, von: Int)?
    private let halt = Kasten(false)

    init(_ p: Bild, _ quellen: [Bild], serie: Serie) {
        // Viele Aufnahmen kosten nur Zeit: Die zeitlich nächsten passen am besten
        let nah = quellen.sorted { abs(($0.datum ?? .distantPast).timeIntervalSince(p.datum ?? .distantPast)) < abs(($1.datum ?? .distantPast).timeIntervalSince(p.datum ?? .distantPast)) }.prefix(8)
        bild = p; fotos = [p] + nah; gesicht = nil; fremd = []
        func name(_ b: Bild) -> String { L("Foto \((serie.fotos.firstIndex { $0.id == b.id } ?? 0) + 1)") }
        namen = fotos.map(name)
        let n = p.hauptgesichter.count
        schonOffen = serie.da.first { $0.id != p.id && $0.kopie == nil && $0.hauptgesichter.count >= n && $0.hauptgesichter.allSatisfy { (Serien.augen($0) ?? 0) >= Montage.offenGenug } }.map(name)
    }

    /// Ein einzelnes Gesicht: erst die Serie, dann die Fotos kurz davor und danach
    init(_ p: Bild, _ g: Gesicht, serie: Serie, umher: [Bild]) {
        func weit(_ b: Bild) -> Double { b.datum.flatMap { d in p.datum.map { abs(d.timeIntervalSince($0)) } } ?? .infinity }
        let da = Set(serie.fotos.map(\.id)), hier = serie.fotos.filter { $0.id != p.id && $0.kopie == nil }.sorted { weit($0) < weit($1) }.prefix(16)
        let sonst = umher.filter { !da.contains($0.id) && $0.kopie == nil && !$0.alleGesichter.isEmpty && weit($0) <= Self.umkreis }.sorted { weit($0) < weit($1) }.prefix(24 - hier.count)
        bild = p; gesicht = g; fotos = [p] + hier + sonst; fremd = Set((1 + hier.count)..<(1 + hier.count + sonst.count)); schonOffen = nil
        namen = fotos.map { b in serie.fotos.firstIndex { $0.id == b.id }.map { L("Foto \($0 + 1)") } ?? b.datum?.formatted(date: .omitted, time: .standard) ?? b.foto.name }
    }
    func abbrechen() { halt.aendere { $0 = true } }

    private func rechne(_ f: @escaping @Sendable () throws -> (Montage, CGImage)) {
        rechnet = true
        Task {
            do { let (m, b) = try await hintergrund(f); montage = m; personen = m.personen; ergebnis = b } catch { fehler = error.localizedDescription }
            rechnet = false
        }
    }
    func pruefe() {
        guard let g = gesicht else { return pruefeAugen() }
        guard fotos.count > 1 else { rechnet = false; fehler = L("In dieser Serie und zwei Minuten davor und danach gibt es kein anderes Foto mit Gesichtern."); return }
        let u = fotos.map(\.datei), r = g.rahmen, fremd = fremd, halt = halt
        let orte = Dictionary(uniqueKeysWithValues: fotos.enumerated().dropFirst().compactMap { i, b in g.person.flatMap { p in b.eigene.first { $0.person == p } }.map { (i, $0.rahmen) } })
        rechne {
            let m = try Montage(u.map(Datei.lies), gesicht: r, orte: orte, fremd: fremd) { n, von in
                if halt.wert { throw Abgebrochen() }
                DispatchQueue.main.async { self.stand = (n, von) }
            }
            return (m, m.ergebnis())
        }
    }
    private func pruefeAugen() { let u = fotos.map(\.datei); rechne { let m = try Montage(u.map(Datei.lies), grund: 0); return (m, m.ergebnis()) } }
    /// Von Hand ein anderes Gesicht nehmen, nil lässt das ursprüngliche. Wer für die Person schon „Nur Augen“ oder „Ganzes Gesicht“ gewählt hat, behält das.
    func nimm(_ p: Person, _ foto: Int?) { guard let m = montage, !rechnet else { return }; vorher = false; let t = teile[p.id]; rechne { m.setze(person: p.id, foto: foto, teil: t); return (m, m.ergebnis()) } }
    private var teile: [Int: Teil] = [:]
    /// Was gerade eingesetzt ist, nil, wenn die Person bleibt, wie sie ist
    func teil(_ p: Person) -> Teil? { kandidat(p)?.teil }
    func nimm(_ p: Person, teil: Teil) { guard !rechnet, let f = p.gewaehlt, teil != self.teil(p) else { return }; teile[p.id] = teil; nimm(p, f) }

    /// Was gerade zu sehen ist: das Foto, wie es war, oder mit den gewählten Gesichtern. Beide sind gleich groß.
    var gezeigt: CGImage? { vorher || !geht ? montage?.bilder[0] : ergebnis }
    /// Der Ausschnitt um ein Gesicht, quadratisch, mit etwas Umgebung für die Übergänge
    func fokus(_ p: Person) -> CGRect {
        guard let b = montage?.bilder[0] else { return .zero }
        let W = Double(b.width), H = Double(b.height), s = min(max(p.gesicht.width, p.gesicht.height) * 2, W, H)
        return CGRect(x: max(0, min(W - s, p.gesicht.midX - s / 2)), y: max(0, min(H - s, p.gesicht.midY - s / 2)), width: s, height: s).integral
    }

    // MARK: Die Antwort

    var zue: [Person] { personen.filter(\.zu) }
    var geht: Bool { personen.contains { $0.gewaehlt != nil } }
    /// Was auf dem Foto zu sehen ist, für die Auswahl
    func ausdruck(_ foto: Int, _ r: CGRect, _ offen: Double) -> String {
        guard let b = montage?.bilder[foto] else { return "" }
        let q = Gesicht(x: r.minX / Double(b.width), y: r.minY / Double(b.height), w: r.width / Double(b.width), h: r.height / Double(b.height))
        let lacht = fotos[foto].gesichter.first { $0.trifft(q) }.flatMap(Serien.laecheln).map { $0 >= 0.6 } ?? false
        return (offen < Montage.zu ? L("Augen zu") : offen < Montage.offenGenug ? L("Augen halb offen") : L("Augen offen")) + (lacht ? L(", lächelt") : "")
    }
    private func kandidat(_ p: Person) -> Kandidat? { p.kandidaten.first { $0.foto == p.gewaehlt } }
    /// Hier gibt es etwas auszusuchen
    var tauschbar: [Person] { personen.filter { !$0.kandidaten.isEmpty } }
    /// Was zu einem Gesicht in der Auswahl steht. Es ordnet nur ein, wählen lässt sich jedes.
    func hinweis(_ k: Kandidat) -> String {
        let e = ausdruck(k.foto, k.gesicht, k.offen); return k.urteil == .gut ? e : "\(e), \(k.urteil.text)"
    }
    var titel: String {
        if rechnet, montage == nil { return gesicht == nil ? L("Gesichter tauschen") : L("Anderes Gesicht suchen") }
        if tauschbar.isEmpty { return L("Kein anderes Gesicht gefunden") }
        guard gesicht != nil else { return L("Gesichter tauschen") }
        let n = personen[0].kandidaten.count
        return n == 1 ? L("Ein Gesicht zur Auswahl") : L("\(n) Gesichter zur Auswahl")
    }
    var text: String {
        if rechnet, montage == nil {
            return (gesicht == nil ? L("PhotoSort sucht jede Person auf den anderen Fotos dieser Serie.") : L("PhotoSort sucht dieselbe Person in der Serie und auf Fotos bis zwei Minuten davor und danach.")) + (stand.map { L(" Foto \($0.n) von \($0.von).") } ?? "")
        }
        if let f = fehler { return f }
        let weiter = L("Mit Rechtsklick auf ein Gesicht sucht PhotoSort auch auf Fotos bis zwei Minuten davor und danach.")
        if tauschbar.isEmpty { return L("Auf \(anzahl(fotos.count - 1, "anderen Foto", "anderen Fotos")) war es nicht zu finden.") + (gesicht == nil ? " " + weiter : "") }
        var t: [String] = []
        let g = personen.compactMap { p in kandidat(p).map { (p, $0) } }
        if g.isEmpty { t.append(gesicht == nil && tauschbar.count > 1 ? L("Wähle eine Person und dann das Gesicht, das dir am besten gefällt.") : L("Wähle das Gesicht, das dir am besten gefällt.")) }
        else if gesicht != nil { t.append(L("Das Gesicht kommt aus \(namen[g[0].1.foto])\(fremd.contains(g[0].1.foto) ? L(", einer anderen Serie") : ""), erfunden wird nichts.")) }
        else { t.append(g.count == 1 ? L("Ein Gesicht kommt aus einem anderen Foto der Serie, erfunden wird nichts.") : L("\(g.count) Gesichter kommen aus anderen Fotos der Serie, erfunden wird nichts.")) }
        for (p, k) in g where k.urteil != .gut { if let w = k.warum { t.append("\(personen.count == 1 ? L("Sieh genau hin") : wer(p)): \(w)\(w.hasSuffix("?") ? "" : ".")") } }
        if g.isEmpty, gesicht == nil { t.append(weiter) }
        if !zue.isEmpty, let s = schonOffen { t.append(L("Auf \(s) haben schon alle die Augen offen.")) }
        return t.joined(separator: " ")
    }
    func wer(_ p: Person) -> String { personen.count == 1 ? L("Das Gesicht") : L("Person \(p.id + 1) von links") }
    /// Was in voller Auflösung noch einmal zusammengesetzt wird
    var wahl: [Wahl] {
        guard let g = montage?.bilder.first else { return [] }
        let b = Double(g.width), h = Double(g.height)
        return personen.compactMap { p in kandidat(p).map { k in
            let q = montage!.bilder[k.foto], x = Double(q.width), y = Double(q.height)
            return Wahl(ort: CGRect(x: p.gesicht.minX / b, y: p.gesicht.minY / h, width: p.gesicht.width / b, height: p.gesicht.height / h), aus: fotos[k.foto], dort: CGRect(x: k.gesicht.minX / x, y: k.gesicht.minY / y, width: k.gesicht.width / x, height: k.gesicht.height / y), teil: k.teil)
        } }
    }
}

extension Ablauf {
    /// Setzt das Foto aus den Originalen zusammen und legt es als neues Foto ins Album.
    /// Liefert dessen Kennung und ob ein Übergang in voller Auflösung zu sehen sein könnte. Gewählt ist gewählt, abgelehnt wird deshalb nichts.
    static func zusammensetzen(_ quelle: Quelle, _ b: Bereich, _ grund: Bild, _ wahl: [Augenpruefung.Wahl], einzeln: Bool = false) throws -> (id: String, genauAnsehen: Bool) {
        let ort = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoSort-Augen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: ort, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ort) }
        var alle = [grund]
        for w in wahl where !alle.contains(where: { $0.id == w.aus.id }) { alle.append(w.aus) }
        let urls = try alle.map { try quelle.original($0.foto, b.id, in: ort) }
        let ganz = try zip(alle, urls).map { p, u in
            let c = try Datei.lies(u)
            return p.dreh == 0 ? c : try Bilddatei.gedreht(c, p.dreh, c.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        let fehlt = Fehler("In voller Auflösung ist ein Gesicht nicht zu erkennen. Es wurde nichts gesichert.")
        func sichern(_ m: Montage, _ was: String) throws -> (String, Bool) {
            let name = (grund.foto.name as NSString).deletingPathExtension, neu = ort.appendingPathComponent("\(name.isEmpty ? L("Foto") : name) \(was).jpg")
            try Datei.schreibe(m.ergebnis(), neu, wie: urls[0])
            return (try quelle.hinzufuegen(b.id, neu, zu: grund.foto), m.personen.contains { p in p.kandidaten.contains { $0.foto == p.gewaehlt && $0.urteil == .schlecht } })
        }
        if einzeln, let w = wahl.first {
            let m = try Montage(ganz, gesicht: w.ort, orte: [1: w.dort])
            guard !m.personen[0].kandidaten.isEmpty else { throw fehlt }
            m.setze(person: 0, foto: 1, teil: w.teil)
            return try sichern(m, L("anderes Gesicht"))
        }
        let m = try Montage(ganz, tausche: wahl.map { w in (w.ort, alle.firstIndex { $0.id == w.aus.id }!, w.dort) })
        guard m.personen.filter({ !$0.kandidaten.isEmpty }).count == wahl.count else { throw fehlt }
        let W = Double(m.bilder[0].width), H = Double(m.bilder[0].height)
        for p in m.personen { if let k = p.kandidaten.first {
            func weit(_ w: Augenpruefung.Wahl) -> Double { hypot(w.ort.midX * W - p.gesicht.midX, w.ort.midY * H - p.gesicht.midY) }
            m.setze(person: p.id, foto: k.foto, teil: wahl.min { weit($0) < weit($1) }!.teil)
        } }
        let offen = m.personen.allSatisfy { p in p.gewaehlt == nil || p.zu && p.kandidaten.contains { $0.foto == p.gewaehlt && $0.offen >= Montage.offenGenug } }
        return try sichern(m, offen ? L("Augen offen") : L("andere Gesichter"))
    }
}
