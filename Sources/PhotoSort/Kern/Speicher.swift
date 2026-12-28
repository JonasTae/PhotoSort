import Foundation

/// Wie viel Platz der Datenordner braucht, und das Löschen von Vorschaubildern
enum Speicher {
    struct Stand: Equatable, Sendable { var gesamt: Int64 = 0; var loeschbar: Int64 = 0 }

    private static func groesse(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
    }
    /// Aussortierte Fotos, die sich noch zurückholen lassen
    private static func entfernte(_ o: URL) -> Set<String> {
        let s = o.appendingPathComponent("sicherungen"), da = Set((try? JSONDatei.lies(AlbumDatei.self, o.appendingPathComponent("album.json")))?.fotos.map(\.id) ?? [])
        return ((try? FileManager.default.contentsOfDirectory(at: s, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            .reduce(into: Set<String>()) { r, u in r.formUnion((try? JSONDatei.lies(Sicherung.self, u))?.entfernt ?? []) }.subtracting(da)
    }
    /// Was sich neu laden lässt. Hier gedrehte Fotos bleiben, weil ihr Vorschaubild die Drehung trägt, und das offene Album bleibt ganz.
    /// Auch die Bilder aussortierter Fotos bleiben, damit man sie später wieder ins Album holen kann.
    private static func loeschbare(ohne offen: String?) -> [(ordner: URL, dateien: [URL])] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: Ablage.daten, includingPropertiesForKeys: nil)) ?? []).compactMap { o in
            guard o.lastPathComponent != offen, fm.fileExists(atPath: o.appendingPathComponent("album.json").path),
                  let gedreht = try? JSONDatei.lies([String: Int].self, o.appendingPathComponent("drehung.json")) ?? [:] else { return nil }
            let alle = (try? fm.contentsOfDirectory(at: o.appendingPathComponent("bilder"), includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
            let entfernt = entfernte(o)
            let weg = alle.filter { let id = String($0.lastPathComponent.prefix { $0 != "." }); return gedreht[id] == nil && !entfernt.contains(id) }
            return weg.isEmpty ? nil : (o, weg)
        }
    }
    static func messen(ohne offen: String?) -> Stand {
        var s = Stand()
        if let e = FileManager.default.enumerator(at: Ablage.wurzel, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) { for case let u as URL in e { s.gesamt += groesse(u) } }
        for a in loeschbare(ohne: offen) { for u in a.dateien { s.loeschbar += groesse(u) } }
        return s
    }
    /// Auswahl, Bewertung und Sicherungen bleiben. Beim nächsten Öffnen lädt PhotoSort die Bilder neu.
    @discardableResult static func vorschauenLoeschen(ohne offen: String?) throws -> Int64 {
        var n: Int64 = 0
        for a in loeschbare(ohne: offen) {
            try Data().write(to: a.ordner.appendingPathComponent(Bereich.leer))       // zuerst, falls das Löschen mittendrin abbricht
            for u in a.dateien { let g = groesse(u); try FileManager.default.removeItem(at: u); n += g }
        }
        return n
    }

    /// Entfernt alles Geladene von Alben, deren Quelle es hier nicht mehr gibt. Auswahl, Drehungen und Sicherungen bleiben, falls sie wiederkommt.
    static func aufraeumen(bleibt: (QuellenID, String) -> Bool) throws {
        let fm = FileManager.default
        for o in (try? fm.contentsOfDirectory(at: Ablage.daten, includingPropertiesForKeys: nil)) ?? [] {
            let id = o.lastPathComponent
            guard let a = try? JSONDatei.lies(AlbumDatei.self, o.appendingPathComponent("album.json")), !bleibt(a.quelle, id) else { continue }
            // album.json zuletzt: Bricht es mittendrin ab, geht es beim nächsten Start weiter
            for n in ["bilder", "analyse.json", Bereich.leer, "album.json"] {
                let u = o.appendingPathComponent(n)
                if fm.fileExists(atPath: u.path) { try fm.removeItem(at: u) }
            }
            // rmdir löscht nur leere Ordner
            rmdir(o.appendingPathComponent("sicherungen").path); rmdir(o.path)
        }
        if let id = try? JSONDatei.lies(Ablage.Zuletzt.self, Ablage.zuletzt)?.album_id, !fm.fileExists(atPath: Ablage.daten.appendingPathComponent(id).appendingPathComponent("album.json").path) {
            try? fm.removeItem(at: Ablage.zuletzt)
        }
    }
}
