import AppKit
import Foundation
import Testing
@testable import PhotoSort

private final class FalscherTresor: Schluesselspeicher, @unchecked Sendable {
    var inhalt: [String: String] = [:], kaputt = false
    func lies(_ k: String) throws -> String? { if kaputt { throw Fehler("zu") }; return inhalt[k] }
    func schreibe(_ k: String, _ w: String) throws { if kaputt { throw Fehler("zu") }; inhalt[k] = w }
    func loesche(_ k: String) throws { if kaputt { throw Fehler("zu") }; inhalt[k] = nil }
}

extension Alle { @Suite @MainActor final class Neues {
    let ort: URL
    init() throws {
        ort = FileManager.default.temporaryDirectory.appendingPathComponent("photosort-neu-\(UUID().uuidString)")
        Ablage.wurzel = ort.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: Ablage.wurzel, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: ort) }
    private func warte(_ was: String, _ f: () -> Bool) async throws {
        for _ in 0..<1200 { if f() { return }; try await Task.sleep(for: .milliseconds(25)) }
        Issue.record("Zeit abgelaufen: \(was)"); throw Fehler(fertig: was)
    }
    private func modell() -> Modell { let m = Modell(); m.testQuelle = FalscheFotos(); m.starten(); return m }
    private var datei: String { (try? String(contentsOf: Ablage.einstellungen, encoding: .utf8)) ?? "" }

    @Test func schutztextIstLeer() throws {
        #expect(EinstellungenDatei().geschuetzt.isEmpty && EinstellungenDatei().schutz == [] && EinstellungenDatei().schutz.favoriten)
        #expect(try JSONDecoder().decode(EinstellungenDatei.self, from: Data(#"{"geschuetzt":"Muster"}"#.utf8)).schutz == ["muster"])
    }

    @Test func schluesselZiehenUm() throws {
        let t = FalscherTresor(); EinstellungenDatei.testTresor = t; defer { EinstellungenDatei.testTresor = nil }
        try Data(#"{"immich":{"url":"http://a","schluessel":"geheim1"},"server":{"piwigo":{"url":"http://p","nutzer":"n","schluessel":"geheim2"}}}"#.utf8).write(to: Ablage.einstellungen)
        // Geht der Schlüsselbund nicht, bleibt alles in der Datei
        t.kaputt = true; var e = try EinstellungenDatei.lies(); #expect(e.hatKlartext); try e.speichere(); #expect(datei.contains("geheim1") && datei.contains("geheim2"))
        t.kaputt = false; e = try EinstellungenDatei.lies(); #expect(e.hatKlartext); try e.speichere()
        #expect(!datei.contains("geheim") && t.inhalt == ["immich": "geheim1", "piwigo": "geheim2"] && !e.hatKlartext)
        let n = try EinstellungenDatei.lies(); #expect(n == e && n.zugang(.piwigo)?.schluessel == "geheim2" && !n.hatKlartext)
        // Kurz gesperrt: Der Zugang bleibt sichtbar, und nichts geht verloren
        t.kaputt = true; let g = try EinstellungenDatei.lies(); #expect(g.zugang(.immich)?.url == "http://a"); try g.speichere(); t.kaputt = false
        #expect(try EinstellungenDatei.lies() == e)
        // Neuer Schlüssel und Entfernen
        var x = try EinstellungenDatei.lies(); x.setze(.immich, Zugang(url: "http://a", schluessel: "neu")); x.setze(.piwigo, nil); try x.speichere()
        #expect(t.inhalt == ["immich": "neu"] && !datei.contains("neu"))
    }
    /// Der echte Schlüsselbund, unter einem eigenen Namen und gleich wieder aufgeräumt
    @Test func echterSchluesselbund() throws {
        let s = Schluesselbund(dienst: "photosort-test-\(UUID().uuidString)"); defer { try? s.loesche("immich") }
        #expect(try s.lies("immich") == nil); try s.schreibe("immich", "ä1"); #expect(try s.lies("immich") == "ä1")
        try s.schreibe("immich", "2"); #expect(try s.lies("immich") == "2"); try s.loesche("immich"); #expect(try s.lies("immich") == nil); try s.loesche("immich")
    }

    @Test func kopienStelle() {
        var a = [UInt8](repeating: 100, count: 576), b = a
        for i in b.indices { b[i] = 101 }; #expect(Kopien.groessteStelle(a, b) == 1)
        a = [UInt8](repeating: 100, count: 576); b = a; for y in 10..<13 { for x in 5..<8 { b[y * 24 + x] = 118 } }      // im Mittel nur 0,28
        #expect(Kopien.groessteStelle(a, b) == 18 && Kopien.groessteStelle([], []) == 0)
    }

    @Test func beispielalbum() async throws {
        let m = modell(); m.beispielOeffnen(); try await warte("Beispiel") { m.job == nil && m.arbeitet == nil && m.album != nil }
        #expect(m.frage == nil && m.album?.name == "Beispielalbum" && m.bilder.count == Beispiel.motive.count)
        #expect(m.serien.map(\.fotos.count) == [3, 4, 3, 3], "\(m.alleSerien.map { $0.fotos.map(\.foto.name) })")
        #expect(m.serien.map { ($0.vorschlag.foto.name as NSString).deletingPathExtension } == ["See 2", "Gruppe 3", "Zu zweit 2", "Abend 2"])
        #expect(m.bilder.filter { $0.kopie != nil }.map(\.foto.name) == ["Abend 2 aus dem Chat.jpg"] && m.liegende.isEmpty)
        #expect(m.alleSerien.flatMap(\.fotos).first { $0.foto.name == "Gruppe 1.jpg" }?.werte[.augen] != nil)
        m.beispielOeffnen(); try await warte("noch einmal") { m.arbeitet == nil && m.job == nil }; #expect(m.bilder.count == Beispiel.motive.count)
    }

    @Test func ordnerHineinziehen() async throws {
        let m = modell(), a = ort.appendingPathComponent("Flach"), b = ort.appendingPathComponent("Tief"), c = ort.appendingPathComponent("Beides"), leer = ort.appendingPathComponent("Leer")
        try Testbilder.ordner(a, serien: [2], einzelne: 0); try Testbilder.ordner(b.appendingPathComponent("innen"), serien: [2], einzelne: 0)
        try Testbilder.ordner(c, serien: [2], einzelne: 0); try Testbilder.ordner(c.appendingPathComponent("innen"), serien: [2], einzelne: 0)
        try FileManager.default.createDirectory(at: leer, withIntermediateDirectories: true)
        m.ordnerFallen([a]); try await warte("flach") { m.arbeitet == nil && m.job == nil && m.album?.name == "Flach" }
        #expect(m.einst.ordner.count == 1 && m.einst.ordner.values.first?.unterordner == false)
        m.ordnerFallen([b]); try await warte("tief") { m.album?.name == "Tief" && m.job == nil }; #expect(m.bilder.count == 2)
        // Fotos direkt und in Unterordnern: Da fragt das Fenster nach
        m.ordnerFallen([c]); try await warte("beides") { m.ordnerBlatt == .ordner }; #expect(m.ordnerVorgabe?.lastPathComponent == "Beides" && m.einst.ordner.count == 2); m.ordnerBlatt = nil
        m.ordnerFallen([leer]); try await warte("leer") { m.frage != nil }; #expect(m.frage?.nurInfo == true); m.frage = nil
        m.ordnerFallen([a.appendingPathComponent("IMG_0001.jpg")]); #expect(m.hinweis?.text.contains("keine einzelnen") == true && m.arbeitet == nil)
        try await warte("Liste") { m.alben[.ordner]?.count == 2 }; #expect(m.zuletzt.map(\.name) == ["Tief", "Flach"])
    }

    @Test func vorschaubilderLoeschen() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"), b = ort.appendingPathComponent("Zwei")
        try Testbilder.ordner(a, serien: [3], einzelne: 0); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try await m.ordnerDazu(a, unterordner: false); try await warte("eins") { m.job == nil }
        let p = m.serie!.fotos[1]; m.drehen(p, 90); try await warte("drehen") { m.arbeitet == nil }
        m.fertigWeiter(); let wahl = Dictionary(uniqueKeysWithValues: m.bilder.map { ($0.id, m.behalten($0)) }), eins = m.album!
        try await m.ordnerDazu(b, unterordner: false); try await warte("zwei") { m.job == nil && m.album?.name == "Zwei" }
        let vorher = await m.speicherMessen(); #expect(vorher.loeschbar > 0 && vorher.gesamt > vorher.loeschbar)
        #expect(await m.vorschauenLoeschen().contains("freigegeben")); #expect(await m.speicherMessen().loeschbar == 0)
        #expect(m.bilder.allSatisfy { FileManager.default.fileExists(atPath: $0.datei.path) })                    // das offene Album bleibt ganz
        #expect(try Bereich(eins.id).bilderFehlen)
        m.oeffnen(AlbumInfo(id: eins.id, quelle: .ordner, name: "Eins", anzahl: 3)); try await warte("wieder") { m.job == nil && m.album?.name == "Eins" }
        #expect(m.bilder.count == 3 && m.bild(p.id)?.dreh == 90 && m.bilder.allSatisfy { m.behalten($0) == wahl[$0.id] })
        #expect(try !Bereich(eins.id).bilderFehlen)
    }

    @Test func abbrechenWirktSofort() async throws {
        let m = modell(), a = ort.appendingPathComponent("Viele"), b = ort.appendingPathComponent("Andere")
        try Testbilder.ordner(a, serien: [4, 4, 4, 4]); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try await m.ordnerDazu(a, unterordner: false); try await warte("lädt") { (m.job?.n ?? 0) > 0 }
        m.abbrechen(); #expect(m.job == nil)                       // ohne zu warten
        // Gleich danach etwas anderes öffnen: Das Abgebrochene kommt nicht dazwischen
        try await m.ordnerDazu(b, unterordner: false); try await warte("anderes") { m.job == nil && m.album != nil }; #expect(m.album?.name == "Andere")
        try await Task.sleep(for: .milliseconds(400)); #expect(m.album?.name == "Andere" && m.frage == nil)
        m.oeffnen(AlbumInfo(id: m.einst.ordner.first { $0.value.pfad.hasSuffix("Viele") }!.key, quelle: .ordner, name: "Viele", anzahl: 18)); try await warte("dasselbe") { m.job == nil && m.album?.name == "Viele" }
        #expect(m.bilder.count == 18)
    }

    @Test func bekanntesAlbumSofort() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"), b = ort.appendingPathComponent("Zwei")
        try Testbilder.ordner(a, serien: [3], einzelne: 0); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try await m.ordnerDazu(a, unterordner: false); try await warte("eins") { m.job == nil }; let eins = AlbumInfo(id: m.album!.id, quelle: .ordner, name: "Eins", anzahl: 3)
        try await m.ordnerDazu(b, unterordner: false); try await warte("zwei") { m.job == nil }
        // Inzwischen kam ein Foto dazu: Das Album ist sofort da, das neue erscheint von selbst, und die Auswahl bleibt
        try FileManager.default.copyItem(at: b.appendingPathComponent("IMG_0001.jpg"), to: a.appendingPathComponent("Neu.jpg"))
        m.oeffnen(eins); #expect(m.job?.sofort == true); try await warte("sofort") { m.job == nil }; #expect(m.album?.name == "Eins" && m.gleichtAb)
        let s = m.serie!; m.nurDieses(s, s.fotos[1]); let wahl = s.fotos.map(m.behalten)
        try await warte("Abgleich") { !m.gleichtAb }; #expect(m.bilder.count == 4 && s.fotos.map(m.behalten) == wahl && m.hinweis?.text == "Aktualisiert: 1 neues Foto.")
        // Eine Änderung mitten im Abgleich: erst stoppt er, dann wird gedreht
        m.ort = .start; try await m.ordnerDazu(b, unterordner: false); try await warte("zwei") { m.job == nil }
        m.oeffnen(eins); try await warte("wieder") { m.job == nil }
        let p = m.bilder[0]; m.drehen([p.id: 90], begleiter: []); try await warte("drehen") { m.arbeitet == nil && !m.gleichtAb }
        #expect(m.bild(p.id)?.dreh == 90 && m.frage == nil); #expect(try Bereich(eins.id).drehung == [p.id: 90])
        // Quelle weg: Der letzte Stand bleibt zu sehen
        try await m.ordnerDazu(b, unterordner: false); try await warte("zwei") { m.job == nil }
        try FileManager.default.moveItem(at: a, to: ort.appendingPathComponent("Fort"))
        m.oeffnen(eins); try await warte("fort") { m.job == nil && !m.gleichtAb }; #expect(m.album?.name == "Eins" && m.bilder.count == 4 && m.frage == nil && m.hinweis?.text.contains("letzten Stand") == true)
    }

    /// Album fertig, später kommen Fotos dazu: Es geht bei den neuen los, das Frühere ist gekennzeichnet und bleibt erreichbar
    @Test func neuerDurchgang() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"), b = ort.appendingPathComponent("Zwei"), voll = ort.appendingPathComponent("Voll"), fm = FileManager.default
        try Testbilder.ordner(voll, serien: [2, 3, 2], einzelne: 0); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        let n = try fm.contentsOfDirectory(atPath: voll.path).sorted(); #expect(n.count == 7)
        func kopiere(_ s: ArraySlice<String>) throws { for x in s { try fm.copyItem(at: voll.appendingPathComponent(x), to: a.appendingPathComponent(x)) } }
        func wechsle() async throws { try await m.ordnerDazu(b, unterordner: false); try await warte("anderes") { m.job == nil && !m.gleichtAb && m.album?.name == "Zwei" } }
        let info = { AlbumInfo(id: m.einst.ordner.first { $0.value.pfad.hasSuffix("Eins") }!.key, quelle: .ordner, name: "Eins", anzahl: 0) }
        func oeffne() async throws { m.oeffnen(info()); try await warte("öffnen") { m.job == nil && !m.gleichtAb && m.album?.name == "Eins" } }
        // Erster Durchgang, nur halb: Beim Wiederkommen ist alles wie bisher
        try kopiere(n[2...]); try await m.ordnerDazu(a, unterordner: false); try await warte("eins") { m.job == nil }
        #expect(m.serien.map(\.fotos.count) == [3, 2] && !m.hatFruehere); m.fertigWeiter()
        try await wechsle(); try await oeffne(); #expect(!m.hatFruehere && m.durchgang.count == 2 && !m.istFrueher(m.serien[0]))
        // Fertig: im selben Durchgang bleibt es grün, beim nächsten Öffnen ist es Früheres
        m.fertigWeiter(); #expect(m.durch && !m.istFrueher(m.serien[0]))
        try await wechsle(); try await oeffne(); #expect(m.durch && m.durchgang.isEmpty && m.serien.count == 2 && m.serien.allSatisfy(m.istFrueher))
        // Es kommt eine Serie dazu, während das Album schon zu sehen ist
        try await wechsle(); try kopiere(n[..<2]); try await oeffne()
        #expect(m.serien.count == 3 && m.durchgang.count == 1 && !m.durch && m.serie?.id == m.durchgang[0].id && m.serie!.fotos.allSatisfy(m.istNeu))
        // Von Hand zurück: Früheres ist noch da und änderbar, danach gehört es zu diesem Durchgang
        m.blaettern(1); let alt = m.serie!; #expect(m.istFrueher(alt)); let p = alt.fotos[0], war = m.behalten(p)
        m.umschalten(p); #expect(!m.istFrueher(alt) && m.behalten(p) != war && m.istFertig(alt))
        m.naechsteOffene(); #expect(m.serie!.fotos.allSatisfy(m.istNeu)); m.fertigWeiter(); #expect(m.durch)
        try await wechsle(); try await oeffne(); #expect(m.durchgang.isEmpty && m.behalten(p) != war)
        // Nach einem Neustart ist das Album sofort da, und Neues kommt von selbst dazu
        m.allesSichern(); try fm.copyItem(at: voll.appendingPathComponent(n[0]), to: a.appendingPathComponent("Neu 1.jpg")); try fm.copyItem(at: voll.appendingPathComponent(n[1]), to: a.appendingPathComponent("Neu 2.jpg"))
        let r = modell(); try await warte("Neustart") { r.bilder.count == 9 && !r.gleichtAb }; #expect(r.album?.name == "Eins" && r.ort == .start && r.bilder.filter(r.istNeu).count == 2)
        // Auch ein Klick auf das schon offene Album sieht nach
        try fm.copyItem(at: voll.appendingPathComponent(n[2]), to: a.appendingPathComponent("Neu 3.jpg")); r.oeffnen(info()); try await warte("Klick") { r.bilder.count == 10 && !r.gleichtAb }
        // Auch ohne Vorschaubilder und nach dem Entfernen der Quelle bleibt der Vermerk
        #expect(try Bereich(info().id).gesehen()!.count >= 7)
    }

    /// Album nur halb durchgesehen, aber schon einmal aussortiert: Was damals im Album war, ist nicht neu, auch wenn es noch nicht entschieden ist
    @Test func neuNurWennSpaeterDazugekommen() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"), b = ort.appendingPathComponent("Zwei"), fm = FileManager.default
        try Testbilder.ordner(a, serien: [3, 2], einzelne: 0); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try await m.ordnerDazu(a, unterordner: false); try await warte("eins") { m.job == nil && !m.gleichtAb }
        let id = m.album!.id, da = m.album!.fotos; #expect(m.serien.map(\.fotos.count) == [3, 2]); m.fertigWeiter(); m.allesSichern()
        func oeffne() async throws {
            try await m.ordnerDazu(b, unterordner: false); try await warte("anderes") { m.job == nil && !m.gleichtAb && m.album?.name == "Zwei" }
            m.oeffnen(AlbumInfo(id: id, quelle: .ordner, name: "Eins", anzahl: 0)); try await warte("öffnen") { m.job == nil && !m.gleichtAb && m.album?.name == "Eins" }
        }
        let datei = try Bereich(id).sicherungen.appendingPathComponent("2026-01-01_10-00-00.json")
        var s = Sicherung(album_id: id, album: "Eins", quelle: .ordner, entfernt: ["weg"], album_vorher: da.map(\.id) + ["weg"])
        try JSONDatei.schreibe(s, datei)
        try await oeffne(); #expect(m.durchgang.count == 1 && m.bilder.filter(m.istNeu).isEmpty)
        // Später dazugekommen ist neu
        let offen = m.durchgang[0].fotos[0]; try fm.copyItem(at: a.appendingPathComponent(offen.foto.name), to: a.appendingPathComponent("Dazu.jpg"))
        try await oeffne(); #expect(m.bilder.count == 6 && m.bilder.filter(m.istNeu).map(\.foto.name) == ["Dazu.jpg"])
        // Eine Sicherung ohne Albumliste belegt nichts, dann heißt auch nichts neu
        s.album_vorher = nil; try JSONDatei.schreibe(s, datei)
        try await oeffne(); #expect(m.bilder.filter(m.istNeu).isEmpty && m.durchgang.count == 1)
    }

    /// Eingegebenes https bleibt https, und ohne Vorsatz geht nichts unverschlüsselt ins Internet
    @Test func serveradresse() {
        for (ein, aus) in [("https://fotos.example.org", "https://fotos.example.org"), (" HTTPS://fotos.example.org/ ", "https://fotos.example.org"), ("https:/fotos.example.org", "https://fotos.example.org"),
                           ("https//fotos.example.org", "https://fotos.example.org"), ("https:fotos.example.org:8443/x", "https://fotos.example.org:8443/x"), ("http://https://fotos.example.org/api", "https://fotos.example.org"),
                           ("fotos.example.org", "https://fotos.example.org"), ("8.8.8.8", "https://8.8.8.8"), ("http://fotos.example.org", "http://fotos.example.org"),
                           ("192.168.178.50:2283", "http://192.168.178.50:2283"), ("172.20.1.1", "http://172.20.1.1"), ("172.40.1.1", "https://172.40.1.1"), ("nas", "http://nas"), ("immich.fritz.box:2283", "http://immich.fritz.box:2283"),
                           ("httpserver.example.org", "https://httpserver.example.org"), ("https.example.org", "https://https.example.org"), ("http:8080", "http://http:8080"), ("ftp://x.de", "ftp://x.de"), ("", ""), ("https://", "")] {
            #expect(EinstellungenDatei.adresse(ein) == aus, "\(ein)")
        }
    }

    /// Links und rechts wechseln die Serie, hoch und runter nur das Foto. In der Großansicht blättern links und rechts durch die Fotos.
    @Test func pfeiltasten() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"); try Testbilder.ordner(a, serien: [3, 2], einzelne: 0)
        try await m.ordnerDazu(a, unterordner: false); try await warte("öffnen") { m.job == nil }
        _ = NSApplication.shared
        let f = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false); f.isReleasedWhenClosed = false; f.identifier = .init("haupt"); defer { f.close() }
        func taste(_ k: UInt16, gehalten: Bool = false) throws -> Bool { Tastatur.nimm(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: f.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: gehalten, keyCode: k)), m) }
        let (links, rechts, runter, hoch): (UInt16, UInt16, UInt16, UInt16) = (123, 124, 125, 126)
        m.zeige(m.serien[0]); let eins = m.serie!.id, zwei = m.serien[1].id
        #expect(try taste(runter)); #expect(m.serie?.id == eins && m.fokus == 1)
        #expect(try taste(hoch)); #expect(m.serie?.id == eins && m.fokus == 0)
        #expect(try taste(rechts)); #expect(m.serie?.id == zwei && m.fokus == 0)
        #expect(try taste(links)); #expect(m.serie?.id == eins)
        m.grossAuf(); #expect(try taste(rechts)); #expect(m.serie?.id == eins && m.fokus == 1)
        #expect(try taste(runter)); #expect(m.serie?.id == eins && m.fokus == 1); m.grossZu()
        m.durch = true; #expect(try !taste(runter)); #expect(m.durch); #expect(try taste(links)); #expect(!m.durch)
        // Etwas länger gedrückt ist trotzdem nur ein Schritt, und die Eingabetaste bestätigt keine ungesehene Serie
        m.zeige(m.serien[1]); #expect(try taste(links, gehalten: true)); #expect(m.serie?.id == zwei)
        m.zeige(m.serien[0]); #expect(try taste(rechts, gehalten: true)); #expect(m.serie?.id == eins)
        #expect(try taste(36, gehalten: true)); #expect(m.serie?.id == eins && !m.istFertig(m.serie!))
        m.grossAuf(m.serie!, m.serie!.fotos[2]); #expect(try taste(links, gehalten: true)); #expect(m.fokus == 2); m.grossZu()
        m.zeige(m.serien[1]); m.durch = true; #expect(try taste(links, gehalten: true)); #expect(m.durch); #expect(try !taste(runter, gehalten: true))
    }

    /// Steht nach dem Widerrufen ein ausgeblendetes Einzelfoto da, geht es von dort aus weiter und nicht vom Anfang des Albums
    @Test func blaetternVonAusgeblendetem() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"); try Testbilder.ordner(a, serien: [2, 2, 2], einzelne: 1)
        try await m.ordnerDazu(a, unterordner: false); try await warte("öffnen") { m.job == nil }
        m.einzelneZeigen(true); let e = try #require(m.alleSerien.firstIndex { !$0.mehrere }), einzeln = m.alleSerien[e]
        m.zeige(einzeln); m.umschalten(einzeln.fotos[0]); m.einzelneZeigen(false); m.widerrufen(); #expect(m.serie?.id == einzeln.id)
        let davor = m.alleSerien[..<e].last { $0.mehrere }, danach = m.alleSerien[(e + 1)...].first { $0.mehrere }
        m.blaettern(-1); #expect(m.serie?.id == (davor ?? danach)?.id)
        m.einzelneZeigen(true); m.zeige(einzeln); m.umschalten(einzeln.fotos[0]); m.einzelneZeigen(false); m.widerrufen()
        m.blaettern(1); #expect(m.serie?.id == (danach ?? davor)?.id)
    }

    /// ⌫ führt dorthin zurück, wo es vor dem Sprung war. Pfeile zählen nicht als Sprung, und die Auswahl bleibt.
    @Test func zurueckZurLetztenStelle() async throws {
        let m = modell(), a = ort.appendingPathComponent("Eins"); try Testbilder.ordner(a, serien: [2, 2, 2, 2, 2], einzelne: 1)
        try await m.ordnerDazu(a, unterordner: false); try await warte("öffnen") { m.job == nil }
        _ = NSApplication.shared
        let f = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false); f.isReleasedWhenClosed = false; f.identifier = .init("haupt"); defer { f.close() }
        func taste(_ k: UInt16, gehalten: Bool = false) throws -> Bool { Tastatur.nimm(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: f.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: gehalten, keyCode: k)), m) }
        let (enter, links, zurueck): (UInt16, UInt16, UInt16) = (36, 123, 51), s = m.serien.map(\.id); #expect(s.count == 5 && m.serie?.id == s[0] && m.stellen.isEmpty)
        #expect(try taste(zurueck)); #expect(m.serie?.id == s[0])                                             // noch kein Sprung
        // Die mittleren sind schon fertig: Von der ersten geht es gleich zur letzten
        for i in 1...3 { m.zeige(m.serien[i], merken: false); m.alleBehalten(m.serien[i]); m.fertigWeiter() }
        m.zeige(m.serien[0], merken: false); while !m.stellen.isEmpty { m.letzteStelle() }; m.zeige(m.serien[0], merken: false)
        #expect(try taste(enter)); #expect(m.serie?.id == s[4])
        #expect(try taste(links)); #expect(m.serie?.id == s[3])
        #expect(try taste(zurueck, gehalten: true)); #expect(m.serie?.id == s[3])
        #expect(try taste(zurueck)); #expect(m.serie?.id == s[0] && m.istFertig(m.serie!) && m.stellen.isEmpty)
        // Mehrere Sprünge nacheinander, auch über Balken und Übersicht
        m.zeige(m.serien[2]); m.ort = .uebersicht; m.zeige(m.serien[4]); #expect(m.stellen == [s[0], s[2]])
        m.grossAuf(); #expect(try taste(zurueck)); #expect(m.serie?.id == s[4] && m.gross); m.grossZu()
        #expect(try taste(zurueck)); #expect(m.serie?.id == s[2]); #expect(try taste(zurueck)); #expect(m.serie?.id == s[0])
        // Von der Seite „Alles durchgesehen“ zurück zur zuletzt bestätigten
        m.zeige(m.serien[4], merken: false); #expect(try taste(enter)); #expect(m.durch); #expect(try taste(zurueck)); #expect(!m.durch && m.serie?.id == s[4])
        // Ausgeblendetes wird übergangen
        m.einzelneZeigen(true); let e = try #require(m.serien.first { !$0.mehrere }); m.zeige(m.serien.first { $0.id == s[1] }!, merken: false); m.zeige(e); m.zeige(m.serien.first { $0.id == s[3] }!)
        m.einzelneZeigen(false); #expect(m.stellen == [s[1], e.id]); m.letzteStelle(); #expect(m.serie?.id == s[1] && m.stellen.isEmpty)
    }

    /// Mit der Quelle geht alles Geladene. Nur die Auswahl bleibt und ist nach dem Wiederkommen da.
    @Test func entfernenRaeumtAuf() async throws {
        let m = modell(), fm = FileManager.default, a = ort.appendingPathComponent("Eins"), b = ort.appendingPathComponent("Zwei")
        try Testbilder.ordner(a, serien: [3], einzelne: 0); try Testbilder.ordner(b, serien: [2], einzelne: 0)
        try await m.ordnerDazu(b, unterordner: false); try await warte("zwei") { m.job == nil }; let zwei = m.album!.id
        try await m.ordnerDazu(a, unterordner: false); try await warte("eins") { m.job == nil && m.alben[.ordner]?.count == 2 }; let eins = m.album!.id
        let s = m.serie!, p = s.fotos[0]; m.nurDieses(s, s.fotos[1]); let wahl = Dictionary(uniqueKeysWithValues: s.fotos.map { ($0.id, m.behalten($0)) })
        m.drehen([p.id: 90], begleiter: []); try await warte("drehen") { m.arbeitet == nil }
        func da(_ id: String, _ n: String) -> Bool { fm.fileExists(atPath: Ablage.daten.appendingPathComponent(id).appendingPathComponent(n).path) }
        // Nur ein Ordner: Das Album ist sofort zu, das andere bleibt
        m.ordnerVergessen(m.alben[.ordner]!.first { $0.id == eins }!); m.frage!.ja(); m.frage = nil
        #expect(m.album == nil && m.bilder.isEmpty && m.serien.isEmpty && m.ort == .start && m.zuletzt.map(\.id) == [zwei])
        try await warte("räumen") { m.raeumt == nil }
        #expect(!da(eins, "bilder") && !da(eins, "album.json") && !da(eins, "analyse.json") && da(eins, "entscheidungen.json") && da(eins, "drehung.json"))
        #expect(da(zwei, "bilder") && da(zwei, "album.json") && !fm.fileExists(atPath: Ablage.zuletzt.path)); #expect(try fm.contentsOfDirectory(atPath: a.path).count == 3)
        // Wieder da, mit Auswahl und Drehung
        try await m.ordnerDazu(a, unterordner: false); try await warte("wieder") { m.job == nil }
        #expect(m.bilder.count == 3 && wahl.allSatisfy { m.behalten(m.bild($0.key)!) == $0.value } && m.bild(p.id)?.dreh == 90)
        let g = try #require(try Bereich(eins).bild(p.id)); #expect(g.lastPathComponent.contains(".d90."))
        // Die ganze Quelle, mitten im Laden: Nichts kommt zurück, auch nicht nach einem Neustart
        m.neuLaden(); #expect(m.job != nil); m.entfernen(.ordner); m.frage!.ja(); m.frage = nil
        #expect(m.job == nil && m.album == nil); try await warte("räumen") { m.raeumt == nil }
        #expect(!da(eins, "album.json") && !da(eins, "bilder") && !fm.fileExists(atPath: Ablage.daten.appendingPathComponent(zwei).path))
        let n = modell(); try await warte("start") { n.raeumt == nil }; #expect(n.album == nil && n.alben[.ordner] == nil)
    }
    /// Reste einer Quelle, die schon früher entfernt wurde, gehen beim Start. Ohne lesbare Einstellungen bleibt alles liegen.
    @Test func resteGehenBeimStart() async throws {
        func lege() throws { let b = try Bereich("rest"); try b.speichere(album: .init(id: "rest", name: "Rest", quelle: .immich, aenderbar: true, abgeglichen: nil, fotos: [])); try b.speichereBild(Data([1]), "x", endung: "jpg"); try JSONDatei.schreibe(Ablage.Zuletzt(album_id: "rest", quelle: .immich), Ablage.zuletzt) }
        let o = Ablage.daten.appendingPathComponent("rest").path, fm = FileManager.default
        try lege(); let ohne = modell(); try await warte("ohne Datei") { ohne.raeumt == nil }; #expect(fm.fileExists(atPath: o) && ohne.album == nil)
        try Data("kaputt".utf8).write(to: Ablage.einstellungen); let k = modell(); try await warte("kaputt") { k.raeumt == nil }; #expect(fm.fileExists(atPath: o))
        try fm.removeItem(at: Ablage.einstellungen); try EinstellungenDatei().speichere()
        let m = modell(); try await warte("Start") { m.raeumt == nil }; #expect(!fm.fileExists(atPath: o) && !fm.fileExists(atPath: Ablage.zuletzt.path) && m.album == nil)
    }

    /// Ein Test hat einmal die echten Einstellungen überschrieben, weil das verzögerte Speichern nach seinem Ende kam
    @Test func spaetesSpeichernBleibtImOrdner() async throws {
        let m = modell(), hier = Ablage.wurzel, dort = ort.appendingPathComponent("dort"); defer { Ablage.wurzel = hier }
        try FileManager.default.createDirectory(at: dort, withIntermediateDirectories: true)
        m.einst.geschuetzt = "Test"; Ablage.wurzel = dort
        try await Task.sleep(for: .milliseconds(900))
        #expect(!FileManager.default.fileExists(atPath: dort.appendingPathComponent("einstellungen.json").path))
    }
    @Test func testsKennenDieEchtenDatenNicht() { #expect(!Ablage.vorgabe().path.hasPrefix(URL.applicationSupportDirectory.path)) }

    @Test func hilfetext() {
        let k = HilfeAnsicht.lies("# T\n\nEins\nzwei\n\n## Installieren\nx\n```bash\n- y\n```\n## So\n- a\n  b\n- c\n\nEnde\n")
        #expect(k.map(\.id) == ["Überblick", "So"] && k[0].absaetze.map(\.text) == ["Eins zwei"] && k[1].absaetze.map(\.text) == ["a b", "c", "Ende"])
    }
} }
