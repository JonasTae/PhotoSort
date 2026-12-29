import SwiftUI

@main struct PhotoSortApp: App {
    @NSApplicationDelegateAdaptor(Delegierter.self) private var delegierter
    @State private var modell = Modell()

    var body: some Scene {
        Window("PhotoSort", id: "haupt") {
            Fenster()
                .environment(modell)
                .frame(minWidth: 860, minHeight: 580)
                .onAppear { delegierter.verbinde(modell) }
        }
        .defaultSize(width: 1280, height: 860)
        .windowToolbarStyle(.unified)
        .commands { Menues(modell: modell) }

        Window("PhotoSort-Hilfe", id: "hilfe") { HilfeAnsicht() }
            .defaultSize(width: 820, height: 620).defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled).commandsRemoved()

        Settings { EinstellungenAnsicht().environment(modell) }
    }
}

@MainActor final class Delegierter: NSObject, NSApplicationDelegate {
    private weak var modell: Modell?
    private var tasten: Any?

    func verbinde(_ m: Modell) {
        guard modell == nil else { return }
        modell = m
        tasten = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            MainActor.assumeIsolated {
                if e.type == .leftMouseDown { if m.tasten { m.tasten = false }; return e }
                return Tastatur.nimm(e, m) ? nil : e
            }
        }
        m.starten()
        if !wartend.isEmpty { m.ordnerFallen(wartend); wartend = [] }
    }
    /// Auf das Dock-Symbol gezogene Ordner. Beim Start kommen sie an, bevor das Fenster da ist.
    private var wartend: [URL] = []
    func application(_ app: NSApplication, open urls: [URL]) {
        if let m = modell { m.ordnerFallen(urls) } else { wartend += urls }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let m = modell else { return .terminateNow }
        if m.arbeitet != nil { m.hinweisen(L("Einen Moment noch, es wird gerade etwas geändert.")); return .terminateCancel }
        m.abbrechen()
        return m.allesSichern() ? .terminateNow : .terminateCancel
    }
}

/// Einzelne Tasten ohne ⌘. In der Oberfläche stehen sie nur hinter dem i-Knopf.
@MainActor enum Tastatur {
    static let liste: [([String], String)] = [
        (["⏎"], L("Fertig, nächste Serie")), (["←", "→"], L("Serie wechseln, in der Großansicht das Foto")), (["⌫"], L("zurück zur Serie vor dem letzten Sprung")), (["↑", "↓"], L("Foto in der Serie wählen")), ([L("Leertaste")], L("behalten oder raus, beim Gesichtertauschen vorher und nachher")),
        (["1", "–", "9"], L("nur dieses behalten")), (["A"], L("alle behalten")), (["F"], L("groß anzeigen")), (["R"], L("nach rechts drehen, mit ⇧ nach links")),
        (["O"], L("Übersicht")), (["E"], L("Einzelfotos ein und aus")), (["S"], L("Startseite")), (["Esc"], L("Ansicht schließen")), (["⌘", "Z"], L("Auswahl widerrufen")), (["⇧", "⌘", "Z"], L("Auswahl wiederholen")),
    ]

    static func nimm(_ e: NSEvent, _ m: Modell) -> Bool {
        // Beim Gesichtertauschen schaltet die Leertaste immer zwischen vorher und nachher um, egal was gerade ausgewählt ist
        if m.blatt == .augen, m.frage == nil, let a = m.augen, e.window?.sheetParent?.identifier?.rawValue.hasPrefix("haupt") == true, e.keyCode == 49, e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if !e.isARepeat, a.geht { a.vorher.toggle() }
            return true
        }
        guard let f = e.window, f.identifier?.rawValue.hasPrefix("haupt") == true, f.attachedSheet == nil, !(f.firstResponder is NSText),
              e.modifierFlags.intersection([.command, .control, .option]).isEmpty, m.frage == nil, m.blatt == nil, m.imAlbum || m.album == nil else { return false }
        let k = e.keyCode, z = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let (links, rechts, runter, hoch, esc, enter, leer, loesch) = (k == 123, k == 124, k == 125, k == 126, k == 53, k == 36 || k == 76, k == 49, k == 51)
        guard m.album != nil else { return false }
        if !m.gross {
            if e.isARepeat, ["s", "e", "o"].contains(z) { return true }
            if z == "s" { m.ort = .start; return true }
            if z == "e", m.ort == .vergleich || m.ort == .uebersicht { m.einzelneZeigen(!m.mitEinzelnen); return true }
            if z == "o" { m.ort = m.ort == .uebersicht ? .vergleich : .uebersicht; return true }
        }
        switch m.ort {
        case .start:
            if enter, let s = m.weiterMit { m.zeige(s); return true }
            return false
        case .quelle: return false
        case .uebersicht where !m.gross:
            if esc { m.ort = .vergleich; return true }
            return false
        default: break
        }
        if m.durch, !m.gross {
            // Die Eingabetaste sortiert hier nichts aus: Wer sie nach der letzten Serie noch einmal drückt, soll keine Fotos verlieren
            if enter { return true }
            if links || esc { if !e.isARepeat { m.blaettern(0) }; return true }
            if loesch { if !e.isARepeat { m.letzteStelle() }; return true }
            return false
        }
        // Ein Tastendruck ist ein Schritt. Sonst überspringt schon ein etwas längerer Druck mehrere Serien oder bestätigt ungesehene.
        if e.isARepeat, links || rechts || runter || hoch || esc || enter || leer || loesch || ["a", "f", "r"].contains(z) || Int(z) != nil { return true }
        guard let s = m.serie else { return false }
        // Die Großansicht zeigt ein Foto mit Pfeilen links und rechts, der Vergleich eine Serie
        if m.gross ? rechts : runter { m.fokusVerschieben(1); return true }
        if m.gross ? links : hoch { m.fokusVerschieben(-1); return true }
        if leer { if s.mehrere || m.mitEinzelnen, let p = m.fokusBild { m.umschalten(p) }; return true }
        if z == "r", let p = m.fokusBild { m.drehen(p, e.modifierFlags.contains(.shift) ? 270 : 90); return true }
        if m.gross { if esc || z == "f" { m.grossZu(); return true }; return hoch || runter || enter || loesch }
        if let n = Int(z), n >= 1, n <= s.fotos.count { m.fokus = n - 1; m.nurDieses(s, s.fotos[n - 1]); return true }
        if esc, m.gezoomt { m.ganzZeigen(); return true }
        if enter { m.fertigWeiter(); return true }
        if rechts { m.blaettern(1); return true }
        if links { m.blaettern(-1); return true }
        if loesch { m.letzteStelle(); return true }
        if z == "f" { m.grossAuf(); return true }
        if z == "a" { m.alleBehalten(s); return true }
        return false
    }
}

/// Das gewohnte Fenster von macOS. Name, Version und Copyright nimmt es aus der Info.plist.
@MainActor enum Ueber {
    static let projekt = "https://github.com/JonasTae/PhotoSort"
    static let text: NSAttributedString = {
        let mitte = NSMutableParagraphStyle(); mitte.alignment = .center; mitte.paragraphSpacing = 7
        let r = NSMutableAttributedString()
        func dazu(_ s: String, _ ziel: String? = nil) {
            var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: mitte]
            if let ziel, let u = URL(string: ziel) { a[.link] = u }
            r.append(NSAttributedString(string: s, attributes: a))
        }
        dazu(L("Vergleicht ähnliche Fotos und hilft dir, die schönsten zu behalten. Deine Fotos bleiben auf deinem Mac.\n"))
        dazu(L("Quelltext"), projekt); dazu("   "); dazu(L("Fehler melden"), projekt + "/issues"); dazu("   "); dazu(L("Lizenz"), projekt + "/blob/main/LICENSE"); dazu("\n")
        dazu(L("Freie Software unter der GNU GPL, Version 3. Ohne jede Gewährleistung."))
        return r
    }()
    static func zeigen() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
    }
}

struct Menues: Commands {
    @Bindable var modell: Modell
    @Environment(\.openWindow) private var openWindow

    /// In Textfeldern gehört ⌘Z dem Text
    private func text(_ f: (UndoManager) -> Void) -> Bool {
        guard let t = NSApp.keyWindow?.firstResponder as? NSTextView, t.isEditable else { return false }
        if let u = t.undoManager { f(u) }
        return true
    }
    private var serie: Serie? { modell.imVergleich ? modell.serie : nil }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) { Button("Über PhotoSort") { Ueber.zeigen() }; Button("Nach neuer Version suchen …") { modell.versionPruefen(vonHand: true) } }
        CommandGroup(replacing: .newItem) {
            Button("Album öffnen …") { if let q = modell.album?.quelle ?? modell.eingerichtete.first { modell.ort = .quelle(q) } else { modell.quellenBlatt = true } }.keyboardShortcut("o").disabled(modell.job != nil)
            Menu("Zuletzt geöffnet") { ForEach(modell.zuletzt.filter(\.erreichbar).prefix(10)) { a in Button(a.name) { modell.oeffnen(a) } } }.disabled(modell.job != nil || modell.zuletzt.isEmpty)
            Divider()
            Button("Ordner hinzufügen …") { modell.ordnerBlatt = .ordner }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(modell.job != nil)
            Button("Quelle hinzufügen …") { modell.quellenBlatt = true }.keyboardShortcut("n").disabled(modell.job != nil)
            Divider()
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Auswahl widerrufen") { if !text({ $0.undo() }) { modell.widerrufen() } }.keyboardShortcut("z")
            Button("Auswahl wiederholen") { if !text({ $0.redo() }) { modell.wiederholen() } }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button("Start") { modell.ort = .start }.keyboardShortcut("1").disabled(modell.job != nil)
            Button("Vergleich") { modell.ort = .vergleich }.keyboardShortcut("2").disabled(!modell.imAlbum)
            Button("Übersicht") { modell.ort = .uebersicht }.keyboardShortcut("3").disabled(!modell.imAlbum)
            Divider()
            Toggle("Einzelfotos einblenden", isOn: Binding { modell.mitEinzelnen } set: { modell.einzelneZeigen($0) }).disabled(!modell.imAlbum)
            Picker("Darstellung", selection: $modell.einst.seite.ansicht.thema) { Text("Automatisch").tag("auto"); Text("Hell").tag("hell"); Text("Dunkel").tag("dunkel") }
            Divider()
        }
        CommandMenu("Album") {
            Button("Album neu laden") { modell.neuLaden() }.keyboardShortcut("r").disabled(!modell.imAlbum)
            Divider()
            Button(modell.anwendenTitel) { modell.anwenden() }.keyboardShortcut(.return).disabled(!modell.imAlbum || modell.raus.isEmpty || !modell.darfAendern)
            Button("Entfernte Fotos zurückholen …") { modell.zurueckholenFragen() }.disabled(!modell.imAlbum || modell.sicherungen.isEmpty)
            Button("Angeklickte Fotos zurückholen") { modell.hinzufuegen() }.disabled(!modell.imAlbum || modell.zurueck.isEmpty || !modell.darfAendern)
            Divider()
            Button("Liegende Fotos aufrichten …") { modell.blatt = .aufrichten }.disabled(!modell.imAlbum || modell.liegende.isEmpty)
            Button("Drehung ins Original übernehmen …") { modell.originaleDrehenFragen() }.disabled(!modell.imAlbum || modell.gedrehte.isEmpty || modell.info.drehen == nil)
        }
        CommandMenu("Serie") {
            Button("Fertig, weiter") { modell.fertigWeiter() }.disabled(serie == nil)
            Divider()
            Button("Vorherige Serie") { modell.blaettern(-1) }.disabled(serie == nil)
            Button("Nächste Serie") { modell.blaettern(1) }.disabled(serie == nil)
            Button("Zurück zum letzten Sprung") { modell.letzteStelle() }.disabled(!modell.imAlbum || modell.stellen.isEmpty)
            Button("Nächste offene Serie") { modell.naechsteOffene() }.disabled(!modell.imAlbum || modell.weiterMit == nil)
            Divider()
            if let s = serie { SerienKnoepfe(serie: s) } else { Button("Alle Fotos behalten") {}.disabled(true); Button("Vorschlag wiederherstellen") {}.disabled(true) }
            Divider()
            if let s = serie, let p = modell.fokusBild { FotoKnoepfe(serie: s, bild: p) }
        }
        CommandGroup(replacing: .help) {
            Button("PhotoSort-Hilfe") { openWindow(id: "hilfe") }.keyboardShortcut("?")
            Button("Beispielalbum öffnen") { modell.beispielOeffnen() }.disabled(modell.job != nil)
        }
    }

    @ViewBuilder private func SerienKnoepfe(serie s: Serie) -> some View { SerienMenue(modell: modell, serie: s) }
    @ViewBuilder private func FotoKnoepfe(serie s: Serie, bild p: Bild) -> some View { FotoMenue(modell: modell, serie: s, bild: p) }
}

/// Dieselben Einträge im Menü und bei Rechtsklick
struct SerienMenue: View {
    let modell: Modell, serie: Serie
    var body: some View {
        Button("Alle Fotos behalten") { modell.alleBehalten(serie) }.disabled(!serie.mehrere)
        Button("Vorschlag wiederherstellen") { modell.vorschlagen(serie) }.disabled(!serie.mehrere || modell.blind)
        Button("Serie wieder öffnen") { modell.wiederOeffnen(serie) }.disabled(!modell.istFertig(serie) || serie.nurGeschuetzt)
    }
}
struct FotoMenue: View {
    let modell: Modell, serie: Serie, bild: Bild
    var ort: CGPoint?                            // Klickstelle auf dem Foto, 0 bis 1 von oben links. Im Menü oben gibt es keine.
    var body: some View {
        if modell.gesichterMoeglich {
            if let o = ort {
                if let g = bild.gesicht(bei: o) { GesichtMenue(modell: modell, bild: bild, gesicht: g) } else {
                    Button("Gesicht hier hinzufügen") { modell.gesichtDazu(bild, o) }
                    let f = modell.fehlendeGesichter(bild)
                    ForEach(f, id: \.self) { w in Button(f.count == 1 ? "Das hinzugefügte Gesicht ist hier" : "Hinzugefügtes Gesicht \(f.firstIndex(of: w)! + 1) ist hier") { modell.gesichtDazu(bild, o, person: w) } }
                }
                Divider()
            } else if !bild.alleGesichter.isEmpty {
                let g = bild.alleGesichter
                Menu("Gesichter") { ForEach(g.indices, id: \.self) { i in Menu(g.count == 1 ? "Das Gesicht" : "Gesicht \(i + 1) von links") { GesichtMenue(modell: modell, bild: bild, gesicht: g[i]) } } }
                Divider()
            }
        }
        Button(bild.entfernt ? (modell.behalten(bild) ? "Doch nicht zurückholen" : "Wieder ins Album holen") : modell.behalten(bild) ? "Foto rausnehmen" : "Foto behalten") { modell.umschalten(bild) }.disabled(bild.geschuetzt)
        Button("Nur dieses Foto behalten") { modell.nurDieses(serie, bild) }.disabled(!serie.mehrere || bild.entfernt)
        if modell.gesichterMoeglich { Button("Gesichter tauschen …") { modell.augenPruefen(bild) }.disabled(!modell.tauschMoeglich(bild)) }
        Divider()
        if modell.einst.seite.ansicht.gemeinsam, serie.mehrere, !modell.gross {
            if modell.gezoomt { Button("Alle Fotos wieder ganz zeigen") { modell.ganzZeigen() } }
            else if let o = ort { Button("Alle Fotos hier vergrößern") { modell.zoomen(bild, o) } }
        }
        Button("Groß anzeigen") { modell.grossAuf(serie, bild) }
        Button("Nach rechts drehen") { modell.drehen(bild, 90) }
        Button("Nach links drehen") { modell.drehen(bild, 270) }
    }
}

/// Was sich mit einem Gesicht machen lässt
struct GesichtMenue: View {
    let modell: Modell, bild: Bild, gesicht: Gesicht
    var body: some View {
        Button("Anderes Gesicht suchen …") { modell.gesichtSuchen(bild, gesicht) }.disabled(bild.entfernt)
        if let w = gesicht.person {
            Button("Rahmen größer") { modell.gesichtGroesse(bild, w, 1.25) }
            Button("Rahmen kleiner") { modell.gesichtGroesse(bild, w, 0.8) }
            Button("Gesicht nur hier entfernen") { modell.gesichtWeg(bild, w, ueberall: false) }
            Button("Gesicht auf allen Fotos entfernen") { modell.gesichtWeg(bild, w, ueberall: true) }
        } else if !bild.gezeigteGesichter.contains(gesicht) {
            Button("Neben den Fotos mit vergleichen") { modell.gesichtDazu(bild, .zero, rahmen: gesicht.rahmen) }
        }
    }
}
