import Foundation

func anzahl(_ n: Int, _ eins: String.LocalizationValue, _ viele: String.LocalizationValue) -> String { "\(n.formatted()) \(imSatz(L(n == 1 ? eins : viele)))" }
func ordnerzahl(_ n: Int) -> String { n == 1 ? L("1 Ordner") : L("\(n) Ordner") }

/// Abgewiesen, bevor irgendetwas geändert wurde
struct Unveraendert: LocalizedError { var text: String; var errorDescription: String? { text } }

/// Die längeren Abläufe rund um ein Album. Alles hier wartet und gehört in den Hintergrund.
enum Ablauf {
    /// Holt Fotoliste und fehlende Vorschaubilder
    static func abgleichen(_ quelle: Quelle, _ album: AlbumInfo, _ melde: @escaping Melde) throws -> Bereich {
        try melde(L("Album wird abgefragt"), 0, 0)
        let b = try Bereich(album.id)
        let alt = Dictionary((try b.album()?.fotos ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let fotos = try quelle.fotos(album, alt: alt, melde: melde)
        try b.speichere(album: AlbumDatei(id: album.id, name: album.name, quelle: quelle.id, aenderbar: album.aenderbar, abgeglichen: Zeit.iso(), fotos: fotos))

        nachtragen(quelle, b)
        if Zeitraum(album.id) != nil { try bilderUebernehmen(b, fotos, quelle.id) }
        // Aussortierte bleiben in ihrer Serie sichtbar. Fehlt ihr Bild an der Quelle, ist das kein Fehler.
        // Ein an der Quelle bearbeitetes Foto behält dort oft seine Kennung, dann ist nur das Vorschaubild veraltet.
        let im = Set(fotos.map(\.id)), veraltet = Set(fotos.filter(b.veraltet).map(\.id))
        let fehlend = (fotos + b.entfernte(ohne: im)).filter { b.bild($0.id, original: true) == nil || veraltet.contains($0.id) }
        try b.merke(staende: fotos.filter { !veraltet.contains($0.id) })
        guard !fehlend.isEmpty else { b.bilderFehlen = false; return b }
        try melde(L("Vorschaubilder werden geladen"), 0, fehlend.count)
        let n = Kasten(0), fehler = Kasten<[(name: String, text: String)]>([]), geladen = Kasten<Set<String>>([]), halt = Kasten(false)
        parallel(fehlend, quelle.parallel) { f in
            if halt.wert { return }
            do { let (d, e) = try quelle.vorschau(f, album.id); try b.speichereBild(d, f.id, endung: e); geladen.aendere { _ = $0.insert(f.id) } }
            // Von einem veralteten bleibt das bisherige Bild, und beim nächsten Abgleich kommt ein neuer Versuch
            catch { if im.contains(f.id), !veraltet.contains(f.id) { fehler.aendere { $0.append((f.name, meldung(error))) } } }
            do { try melde(L("Vorschaubilder werden geladen"), n.aendere { $0 += 1; return $0 }, fehlend.count) } catch { halt.aendere { $0 = true } }
        }
        // Auch nach dem Abbrechen: Neue Bilder brauchen eine neue Auswertung. Erst danach gilt der neue Stand.
        b.erneuert = veraltet.intersection(geladen.wert)
        if !b.erneuert.isEmpty { var a = try b.analyse(); for i in b.erneuert { a[i]?.v = 0 }; try b.speichere(analyse: a) }
        try b.merke(staende: fotos.filter { geladen.wert.contains($0.id) })
        if halt.wert { throw Abgebrochen() }
        let f = fehler.wert
        if !f.isEmpty, f.count == fotos.count { throw Fehler("Kein einziges Foto ließ sich laden. \(f[0].text)") }
        if !f.isEmpty { b.hinweis = quelle.hinweis(f) }
        b.bilderFehlen = false
        return b
    }

    /// Ältere Sicherungen kennen nur die Kennungen der entfernten Fotos. Wo die Quelle sie noch hat, kommen Name und Zeit dazu.
    private static func nachtragen(_ quelle: Quelle, _ b: Bereich) {
        for u in b.offeneSicherungen() {
            guard var s = try? JSONDatei.lies(Sicherung.self, u), s.fotos == nil, let f = try? quelle.angaben(s) else { continue }
            s.fotos = f; try? JSONDatei.schreibe(s, u)
        }
    }

    /// Lässt sich das Album ohne die Quelle zeigen? Einzelne unlesbare Fotos sollen das nicht verhindern.
    static func vollstaendig(_ id: String) -> Bool {
        guard FileManager.default.fileExists(atPath: Ablage.daten.appendingPathComponent(id).appendingPathComponent("album.json").path),
              let b = try? Bereich(id), !b.bilderFehlen, let fotos = try? b.album()?.fotos, !fotos.isEmpty else { return false }
        return fotos.filter { b.bild($0.id, original: true) == nil }.count * 20 <= fotos.count
    }

    /// Analysiert, was neu ist oder ein anderes Vorschaubild bekommen hat
    static func analysieren(_ b: Bereich, _ melde: @escaping Melde) throws {
        let album = try b.album()
        let analyse = Kasten(try b.analyse())
        let da = album?.fotos ?? []
        let offen: [(String, URL)] = (da + b.entfernte(ohne: Set(da.map(\.id)))).compactMap { f in
            guard let u = b.bild(f.id) else { return nil }
            let a = analyse.wert[f.id]
            return a == nil || a!.datei != u.lastPathComponent || a!.v != Bildanalyse.version ? (f.id, u) : nil
        }
        guard !offen.isEmpty else { return }
        try melde(L("Fotos werden analysiert"), 0, offen.count)
        let n = Kasten(0), halt = Kasten(false), schreiben = NSLock()
        struct Auftrag: Sendable { let id: String, url: URL }
        parallel(offen.map { Auftrag(id: $0.0, url: $0.1) }, max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))) { o in
            if halt.wert { return }
            var a = analysiere(o.url)
            a.datei = o.url.lastPathComponent; a.v = Bildanalyse.version
            analyse.aendere { $0[o.id] = a }
            let k = n.aendere { $0 += 1; return $0 }
            if k % 100 == 0, schreiben.try() { try? b.speichere(analyse: analyse.wert); schreiben.unlock() }
            do { try melde(L("Fotos werden analysiert"), k, offen.count) } catch { halt.aendere { $0 = true } }
        }
        try b.speichere(analyse: analyse.wert)
        if halt.wert { throw Abgebrochen() }
    }

    /// Nimmt Fotos aus dem Album oder macht mit ihnen, was `art` sagt. Vorher entsteht eine Sicherung, damit sie sich zurückholen lassen.
    /// Geht das bei dieser Art nicht, bleibt die Datei als Protokoll und endet auf .papierkorb oder .loeschen.
    static func anwenden(_ quelle: Quelle, _ b: Bereich, _ ids: Set<String>, schutz: Schutz, art gewaehlt: Aktion? = nil) throws -> (entfernt: Int, fehler: [(String, String)], rest: [String]) {
        guard var album = try b.album() else { throw Fehler("Das Album ist nicht mehr da.") }
        guard album.aenderbar else { throw Fehler("Aus diesem Album kann PhotoSort nichts entfernen.") }
        var raus = album.fotos.filter { ids.contains($0.id) && !schutz.gilt($0) }
        if raus.isEmpty { return (0, [], []) }
        let standard = quelle.id.info.aktion ?? .album, art = gewaehlt ?? quelle.id.info(fuer: b.id).aktion ?? standard
        guard quelle.id.info(fuer: b.id).arten.contains(art) else { throw Fehler("„\(art.name)“ geht bei \(quelle.id.info.name) nicht.") }
        // Das Herz kann nach dem letzten Abgleich dazugekommen sein. Lässt es sich nicht prüfen, ändert sich nichts.
        var bleibt: [(String, String)] = []
        if schutz.favoriten {
            let neu: Set<String>
            do { neu = try quelle.favoriten(raus) } catch { throw Unveraendert(text: L("PhotoSort konnte nicht prüfen, welche Fotos Favoriten sind. Es wurde nichts verändert. \(meldung(error))")) }
            if !neu.isEmpty {
                bleibt = raus.filter { neu.contains($0.id) }.map { ($0.name, L("ist ein Favorit und bleibt")) }
                raus.removeAll { neu.contains($0.id) }
                for i in album.fotos.indices where neu.contains(album.fotos[i].id) { album.fotos[i].favorit = true }
                try b.speichere(album: album)
                if raus.isEmpty { return (0, bleibt, []) }
            }
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        // Je Sekunde nur eine, auch wenn die frühere schon zurückgeholt ist und anders endet
        let schon = Set(((try? FileManager.default.contentsOfDirectory(atPath: b.sicherungen.path)) ?? []).map { ($0 as NSString).deletingPathExtension })
        var zeit = Date.now
        while schon.contains(f.string(from: zeit)) { zeit += 1 }
        let ziel = b.sicherungen.appendingPathComponent(f.string(from: zeit) + (art.umkehrbar(quelle.id) ? ".json" : ".\(art.rawValue)"))
        var s = Sicherung(album_id: album.id, album: album.name, quelle: quelle.id, entfernt: raus.map(\.id), album_vorher: album.fotos.map(\.id).sorted())
        if art != standard { s.art = art }
        if raus.contains(where: { $0.pfad != nil }) { s.pfade = Dictionary(raus.map { ($0.id, $0.pfad ?? "") }, uniquingKeysWith: { a, _ in a }) }
        s.fotos = raus
        try JSONDatei.schreibe(s, ziel)
        let r: [Ergebnis]
        do { r = try quelle.aussortieren(album.id, raus, art) } catch {
            // Die Fotos-App ändert alles oder nichts. Sonst bleibt die Sicherung: Vielleicht ist schon etwas entfernt.
            if quelle.id == .apple || error is Unveraendert { try? FileManager.default.removeItem(at: ziel) }
            throw error
        }
        let ok = Set(r.filter { $0.fehler == nil }.map(\.id)), namen = Dictionary(raus.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        s.entfernt = ok.sorted()
        if quelle.id.server != nil, ok.count < raus.count {
            // Bei Servern kann eine Anfrage trotz Fehlermeldung angekommen sein. In die Sicherung kommt alles, was nicht nachweislich noch im Album ist.
            let info = AlbumInfo(id: album.id, quelle: quelle.id, name: album.name, anzahl: album.fotos.count)
            let noch = (try? quelle.fotos(info, alt: Dictionary(album.fotos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { _, _, _ in }).map { Set($0.map(\.id)) } ?? []
            s.entfernt = raus.map(\.id).filter { ok.contains($0) || !noch.contains($0) }.sorted()
        }
        if s.entfernt.isEmpty { try? FileManager.default.removeItem(at: ziel) } else {
            let weg = Set(s.entfernt); s.fotos = raus.filter { weg.contains($0.id) }
            if r.contains(where: { $0.nach != nil }) { s.verschoben = Dictionary(r.compactMap { e in e.nach.map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a }) }
            if r.contains(where: { $0.begleiter != nil }) { s.begleiter = Dictionary(r.compactMap { e in e.begleiter.map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a }) }
            try JSONDatei.schreibe(s, ziel)
        }
        album.fotos.removeAll { ok.contains($0.id) }
        try b.speichere(album: album)
        return (ok.count, r.compactMap { e in e.fehler.map { (namen[e.id] ?? "", $0) } } + bleibt, r.flatMap { $0.rest ?? [] })
    }

    static func zurueckholen(_ quelle: Quelle, _ b: Bereich, _ datei: URL) throws -> Int {
        guard let s = try JSONDatei.lies(Sicherung.self, datei), !s.entfernt.isEmpty else { throw Fehler("In dieser Sicherung stehen keine entfernten Fotos.") }
        let vorher = Set(try b.album()?.fotos.map(\.id) ?? [])
        var n = try quelle.zurueckholen(s)
        try FileManager.default.moveItem(at: datei, to: datei.deletingPathExtension().appendingPathExtension("wiederhergestellt"))
        if var album = try b.album() {
            let info = AlbumInfo(id: album.id, quelle: quelle.id, name: album.name, anzahl: album.fotos.count)
            album.fotos = try quelle.fotos(info, alt: Dictionary(album.fotos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { _, _, _ in }
            try b.speichere(album: album)
        }
        // Zurückgeholte Fotos gelten wieder als offen, damit sie nicht gleich noch einmal entfernt werden
        var e = try b.entscheidungen()
        let zurueck = s.entfernt.filter { !vorher.contains($0) }
        for i in zurueck { e.fotos[i] = nil }
        try ueberallSo(b, zurueck, nil)
        if quelle.id.server != nil { n = min(n, zurueck.count) }
        try b.speichere(entscheidungen: e)
        return n
    }

    /// Holt einzelne Fotos zurück. Die übrigen bleiben in ihren Sicherungen. Liefert, was wieder im Album ist, und wenn nötig, warum etwas fehlt.
    static func zurueckholen(_ quelle: Quelle, _ b: Bereich, nur ids: Set<String>) throws -> (da: Set<String>, fehler: String?) {
        guard var album = try b.album() else { throw Fehler("Das Album ist nicht mehr da.") }
        let sicherungen = try b.offeneSicherungen().reversed().compactMap { u in try JSONDatei.lies(Sicherung.self, u).map { (u, $0) } }
        var offen = ids.subtracting(album.fotos.map(\.id)), geholt = Set<String>(), grund: String?
        for (_, s) in sicherungen {
            var teil = s
            teil.entfernt = s.entfernt.filter(offen.contains)
            if teil.entfernt.isEmpty { continue }
            let t = Set(teil.entfernt)
            teil.pfade = s.pfade?.filter { t.contains($0.key) }; teil.verschoben = s.verschoben?.filter { t.contains($0.key) }
            do { _ = try quelle.zurueckholen(teil); geholt.formUnion(t) } catch { grund = grund ?? meldung(error) }
            offen.subtract(t)
        }
        // Was wirklich angekommen ist, sagt nur das Album selbst
        let info = AlbumInfo(id: album.id, quelle: quelle.id, name: album.name, anzahl: album.fotos.count)
        let bekannt = album.fotos + sicherungen.flatMap { $0.1.fotos ?? [] }
        album.fotos = try quelle.fotos(info, alt: Dictionary(bekannt.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { _, _, _ in }
        try b.speichere(album: album)
        let da = ids.intersection(album.fotos.map(\.id))
        // In einem Ordner kann eine Datei beim Zurücklegen einen anderen Namen und damit eine neue Kennung bekommen haben
        let erledigt = quelle.id.info.ordner ? da.union(geholt) : da
        for (u, s) in sicherungen where s.entfernt.contains(where: erledigt.contains) {
            var rest = s; rest.entfernt.removeAll(where: erledigt.contains); rest.fotos?.removeAll { erledigt.contains($0.id) }
            if rest.entfernt.isEmpty { try FileManager.default.moveItem(at: u, to: u.deletingPathExtension().appendingPathExtension("wiederhergestellt")) }
            else { try JSONDatei.schreibe(rest, u) }
        }
        var e = try b.entscheidungen()
        for i in da { e.fotos[i] = Entscheidung(keep: true, done: true) }
        try ueberallSo(b, Array(da), Entscheidung(keep: true, done: true))
        try b.speichere(entscheidungen: e)
        let fehlt = ids.subtracting(erledigt).count
        return (da.union(erledigt), fehlt == 0 ? (quelle.id.info.ordner ? grund : nil) : grund ?? L("\(anzahl(fehlt, "Foto gibt", "Fotos gibt")) es \(quelle.id.info.wo.prefix(1).lowercased() + quelle.id.info.wo.dropFirst()) vielleicht nicht mehr."))
    }

    static func originaleDrehen(_ quelle: Quelle, _ b: Bereich, _ melde: Melde) throws -> (gedreht: Int, offen: [String]) {
        let fotos = (try b.album()?.fotos ?? []).compactMap { f in b.drehung[f.id].map { (f, grad: $0) } }
        if fotos.isEmpty { return (0, []) }
        let r = try quelle.drehen(b.id, fotos, melde: melde)
        try b.uebernimmDrehung(r)
        let namen = Dictionary(fotos.map { ($0.0.id, $0.0.name) }, uniquingKeysWith: { a, _ in a })
        return (r.filter { $0.fehler == nil }.count, r.compactMap { e in e.fehler.map { "\(namen[e.id] ?? "") \($0)" } })
    }
}
