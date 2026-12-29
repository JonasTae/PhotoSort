import Foundation

/// Fotos aus der ganzen Mediathek nach Aufnahmezeit, zum Beispiel „Letzte 3 Monate“. Verhält sich überall wie ein Album, die Kennung sagt alles Nötige.
struct Zeitraum: Equatable, Sendable {
    enum Art: Equatable, Sendable { case monate(Int), fest(von: Date, bis: Date) }      // monate: bis heute, wandert mit
    let quelle: QuellenID, art: Art
    static let vorgaben = [1, 3, 6, 12]

    init(_ q: QuellenID, monate: Int) { quelle = q; art = .monate(monate) }
    init(_ q: QuellenID, von: Date, bis: Date) { let k = Calendar.current; quelle = q; art = .fest(von: k.startOfDay(for: min(von, bis)), bis: k.startOfDay(for: max(von, bis))) }
    /// nil: ein gewöhnliches Album
    init?(_ id: String) {
        let t = id.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard t.count >= 3, t[1] == "zeit", let q = QuellenID(rawValue: t[0]) else { return nil }
        if t.count == 3, t[2].hasSuffix("m"), let n = Int(t[2].dropLast()), 1...1200 ~= n { self.init(q, monate: n) }
        else if t.count == 4, let a = Self.tag(t[2]), let b = Self.tag(t[3]) { self.init(q, von: a, bis: b) } else { return nil }
    }
    private static func tag(_ s: String) -> Date? { s.count == 8 ? Zeit.lies("\(s.prefix(4))-\(s.dropFirst(4).prefix(2))-\(s.suffix(2))T00:00:00") : nil }
    private static func text(_ d: Date) -> String { let k = Calendar.current.dateComponents([.year, .month, .day], from: d); return String(format: "%04d%02d%02d", k.year!, k.month!, k.day!) }

    var id: String { switch art { case .monate(let n): "\(quelle.rawValue)_zeit_\(n)m"; case .fest(let a, let b): "\(quelle.rawValue)_zeit_\(Self.text(a))_\(Self.text(b))" } }
    var fest: Bool { if case .fest = art { true } else { false } }
    var name: String {
        switch art {
        case .monate(1): return L("Letzter Monat")
        case .monate(let n): return L("Letzte \(n) Monate")
        case .fest(let a, let b):
            func t(_ d: Date, _ jahr: Bool) -> String { let f = Date.FormatStyle(locale: sprache).day().month(.wide); return d.formatted(jahr ? f.year() : f) }
            return a == b ? t(a, true) : L("\(t(a, !Calendar.current.isDate(a, equalTo: b, toGranularity: .year))) bis \(t(b, true))")
        }
    }
    /// Vom Beginn des ersten Tages bis vor `bis`. nil: bis jetzt
    func grenzen(_ jetzt: Date = .now) -> (von: Date, bis: Date?) {
        let k = Calendar.current
        switch art {
        case .monate(let n): return (k.startOfDay(for: k.date(byAdding: .month, value: -n, to: jetzt)!), nil)
        case .fest(let a, let b): return (a, k.date(byAdding: .day, value: 1, to: b)!)
        }
    }
    func enthaelt(_ f: Foto) -> Bool { guard let d = Zeit.lies(f.zeit) else { return true }; let g = grenzen(); return d >= g.von && g.bis.map { d < $0 } ?? true }
    func album(_ anzahl: Int = 0) -> AlbumInfo { AlbumInfo(id: id, quelle: quelle, name: name, anzahl: anzahl) }
}

extension Ablauf {
    /// Was für dieselben Fotos schon da ist, muss nicht noch einmal geladen und ausgewertet werden
    static func bilderUebernehmen(_ b: Bereich, _ fotos: [Foto], _ q: QuellenID) throws {
        var offen = Set(fotos.map(\.id).filter { b.bild($0, original: true) == nil }); if offen.isEmpty { return }
        var analyse = try b.analyse(); let je = Dictionary(fotos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for a in Ablage.alben(q) where a.id != b.id && !offen.isEmpty {
            guard let o = try? Bereich(a.id) else { continue }
            let da = offen.compactMap { i in o.veraltet(je[i]!) ? nil : o.bild(i, original: true).map { (i, $0) } }; if da.isEmpty { continue }
            let fertig = (try? o.analyse()) ?? [:]
            for (i, u) in da {
                guard let d = try? Data(contentsOf: u) else { continue }
                try b.speichereBild(d, i, endung: u.pathExtension); offen.remove(i)
                if let x = fertig[i], x.datei == u.lastPathComponent { analyse[i] = x }
            }
        }
        try b.speichere(analyse: analyse)
    }
    /// Zurückgeholt gilt für alle Zeiträume, sonst käme die alte Entscheidung aus einem anderen wieder herein
    static func ueberallSo(_ b: Bereich, _ ids: [String], _ neu: Entscheidung?) throws {
        guard let z = Zeitraum(b.id) else { return }
        for a in Ablage.alben(z.quelle) where a.id != b.id && Zeitraum(a.id) != nil {
            let o = try Bereich(a.id); var e = try o.entscheidungen(); let vorher = e
            for i in ids where e.fotos[i] != nil { e.fotos[i] = neu }
            if e != vorher { try o.speichere(entscheidungen: e) }
        }
    }
    /// Was in einem anderen Zeitraum schon entschieden ist, gilt auch hier. Nur aufrufen, solange dieses Album nicht zu sehen ist.
    static func entscheidungenUebernehmen(_ b: Bereich) throws {
        guard let z = Zeitraum(b.id), let fotos = try b.album()?.fotos else { return }
        var e = try b.entscheidungen(); let vorher = e, offen = fotos.map(\.id).filter { e.fotos[$0]?.done != true }; if offen.isEmpty { return }
        for a in Ablage.alben(z.quelle) where a.id != b.id && Zeitraum(a.id) != nil {
            guard let o = try? Bereich(a.id).entscheidungen() else { continue }
            for i in offen where e.fotos[i]?.done != true { if let x = o.fotos[i], x.done { e.fotos[i] = x }; if e.gruppen[i] == nil { e.gruppen[i] = o.gruppen[i] } }
            e.zusammengesetzt.formUnion(o.zusammengesetzt.intersection(offen))
        }
        if e != vorher { try b.speichere(entscheidungen: e) }
    }
}
