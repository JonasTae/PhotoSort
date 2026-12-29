import SwiftUI

struct EinstellungenAnsicht: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        @Bindable var modell = modell
        TabView(selection: $modell.reiter) {
            Tab("Serien", systemImage: "rectangle.stack", value: .serien) { SerienReiter() }
            Tab("Bewertung", systemImage: "star", value: .bewertung) { BewertungReiter() }
            Tab("Aussortieren", systemImage: "tray.and.arrow.down", value: .aussortieren) { AussortierenReiter() }
            Tab("Bildquellen", systemImage: "photo.on.rectangle.angled", value: .quellen) { QuellenReiter() }
            Tab("Allgemein", systemImage: "gearshape", value: .allgemein) { AllgemeinReiter() }
        }.frame(width: 560, height: 500)
    }
}

private struct Reglerzeile: View {
    let name: String, text: String
    @Binding var wert: Double
    let bereich: ClosedRange<Double>, schritt: Double
    var zeige: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...2))) }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(name); Spacer(); Text(zeige(wert)).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: Binding { wert } set: { wert = ($0 / schritt).rounded() * schritt }, in: bereich).labelsHidden().accessibilityLabel(name)
            if !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

private struct SerienReiter: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        @Bindable var modell = modell
        let s = modell.alleSerien.filter { $0.mehrere && !$0.nurGeschuetzt }
        Form {
            Section {
                Reglerzeile(name: L("Zeitabstand"), text: L("So viel Zeit darf höchstens zwischen zwei Fotos einer Serie liegen."), wert: $modell.einst.seite.cfg.gap, bereich: 5...600, schritt: 5) { $0 >= 60 ? "\(($0 / 60).formatted(.number.precision(.fractionLength(0...1)))) min" : "\(Int($0)) s" }
                Reglerzeile(name: L("Unterschied"), text: L("Kleiner heißt: Nur sehr ähnliche Fotos bilden eine Serie."), wert: $modell.einst.seite.cfg.dist, bereich: 0.2...0.8, schritt: 0.01)
            } footer: { Text(modell.album.map { "So entstehen \(anzahl(s.count, "Serie", "Serien")) mit \(s.reduce(0) { $0 + $1.fotos.count }) Fotos in „\($0.name)“." } ?? "Öffne ein Album, um das Ergebnis zu sehen.").foregroundStyle(.secondary) }
            Section { Toggle("Auch Einzelfotos durchsehen", isOn: Binding { modell.mitEinzelnen } set: { modell.einzelneZeigen($0) }) }
            Button("Auf Standard zurücksetzen") { let r = Regler(); modell.einst.seite.cfg.gap = r.gap; modell.einst.seite.cfg.dist = r.dist }
        }.formStyle(.grouped)
    }
}
private struct BewertungReiter: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        @Bindable var modell = modell
        Form {
            Section("Was beim Vorschlag wie viel zählt") {
                Reglerzeile(name: L("Lächeln"), text: "", wert: $modell.einst.seite.cfg.wSmile, bereich: 0...5, schritt: 0.5)
                Reglerzeile(name: L("Offene Augen"), text: "", wert: $modell.einst.seite.cfg.wEyes, bereich: 0...5, schritt: 0.5)
                Reglerzeile(name: L("Schärfe"), text: "", wert: $modell.einst.seite.cfg.wSharp, bereich: 0...5, schritt: 0.5)
                Reglerzeile(name: L("Gesichter gut getroffen"), text: "", wert: $modell.einst.seite.cfg.wFace, bereich: 0...5, schritt: 0.5)
                Reglerzeile(name: L("Belichtung"), text: "", wert: $modell.einst.seite.cfg.wExp, bereich: 0...5, schritt: 0.5)
            }
            Section {
                Toggle(isOn: $modell.einst.seite.ansicht.blind) { Text("Ohne Vorschlag und Punkte entscheiden"); Text("Die Fotos stehen dann in der Reihenfolge der Aufnahme, und zu Beginn sind alle auf „Behalten“ gesetzt.") }
                Toggle(isOn: $modell.einst.seite.ansicht.gesichterfarben) { Text("Gesichter farbig umranden"); Text("Grün heißt Lächeln, offene Augen und gut getroffen. Gelb heißt offene Augen ohne Lächeln, Rot heißt Augen zu.") }
            }
            Button("Auf Standard zurücksetzen") { var r = Regler(); r.gap = modell.einst.seite.cfg.gap; r.dist = modell.einst.seite.cfg.dist; modell.einst.seite.cfg = r }
        }.formStyle(.grouped)
    }
}
struct AussortierenReiter: View {
    @Environment(Modell.self) private var modell
    @State private var schutz: String?          // was gerade getippt wird
    var body: some View {
        @Bindable var modell = modell
        Form {
            Section {
                if modell.eingerichtete.isEmpty { Text("Noch keine Bildquelle hinzugefügt").foregroundStyle(.secondary) }
                ForEach(modell.eingerichtete) { q in
                    zeile(q, q.info, q.info.name, false)
                    if let i = q.zeitinfo { zeile(q, i, L("\(i.name), Zeiträume"), true) }
                }
            } header: { Text("Was mit aussortierten Fotos geschieht") } footer: { Text("Das macht der Knopf oben rechts im Album, ohne noch einmal zu fragen. Nur vor dem Papierkorb und dem endgültigen Löschen fragt PhotoSort nach. Mit dem ersten Eintrag jeder Liste bleiben die Fotos erhalten. Nur für Zeiträume in der Fotos-App gibt es allein den Papierkorb.").foregroundStyle(.secondary) }
            Section {
                Toggle(isOn: $modell.einst.favoriten) { Text("Favoriten schützen"); Text("Was du in der Fotos-App oder in Immich mit einem Herz markiert hast, bleibt immer.") }
                TextField("Text im Dateinamen", text: Binding { schutz ?? modell.einst.geschuetzt } set: { schutz = $0 }).onSubmit(sichern)
                    // Gilt auch ohne Eingabetaste, sobald eine kurze Pause entsteht
                    .task(id: schutz) { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { sichern() } }
            } header: { Text("Geschützte Fotos") } footer: { Text("Fotos mit diesem Text im Dateinamen bleiben immer. Mehrere Texte trennst du durch Kommas.").foregroundStyle(.secondary) }
            Section { Toggle(isOn: $modell.einst.speicherplatz) { Text("Frei werdenden Speicher anzeigen"); Text("Sagt vor dem Papierkorb und vor dem endgültigen Löschen, wie viel Platz die Fotos belegen.") } }
        }.formStyle(.grouped).onDisappear(perform: sichern)
    }
    @ViewBuilder private func zeile(_ q: QuellenID, _ i: Steckbrief, _ name: String, _ zeit: Bool) -> some View {
        let art = modell.einst.aktion(q, zeitraum: zeit), text = [i.weitere[art] ?? art.text, i.vorher].filter { !$0.isEmpty }.joined(separator: " ")
        if i.arten.count > 1 {
            Picker(selection: Binding { art } set: { modell.einst.setze(q, $0, zeitraum: zeit) }) { ForEach(i.arten) { Text($0.name).tag($0) } } label: { Text(name); Text(text) }
        } else { LabeledContent { Text(art.name) } label: { Text(name); Text(text) } }
    }
    private func sichern() { guard let s = schutz?.trimmingCharacters(in: .whitespaces) else { return }; if s != modell.einst.geschuetzt { modell.einst.geschuetzt = s } }
}
private struct QuellenReiter: View {
    @Environment(Modell.self) private var modell
    private func lage(_ q: QuellenID) -> String {
        guard q.gebaut else { return q.info.unter }
        return switch modell.zustand[q] { case .verbunden: q.info.ordner ? ordnerzahl(modell.einst.ordner(q).count) : q == .kamera ? L("Per Kabel anschließen") : L("Verbunden"); case .offline: L("Gerade nicht erreichbar"); case .fehlt: L("Noch nicht eingerichtet"); case .offen: L("Zugriff noch nicht erlaubt"); case .fragt: L("macOS wartet auf deine Antwort"); case .abgelehnt: L("Zugriff abgelehnt"); case .eingeschraenkt: L("Zugriff eingeschränkt"); case .gestoert(let t): t; case nil: "" }
    }
    var body: some View {
        Form {
            ForEach(modell.eingerichtete) { q in
                LabeledContent {
                    if q.gebaut { Button("Öffnen") { if modell.job == nil { modell.ort = .quelle(q); NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("haupt") == true }?.makeKeyAndOrderFront(nil) } } } else { Text("Geplant") }
                } label: { Label { VStack(alignment: .leading) { Text(q.info.name); Text(lage(q)).font(.callout).foregroundStyle(.secondary) } } icon: { Image(systemName: q.info.symbol) } }
            }
        }.formStyle(.grouped)
    }
}
private struct AllgemeinReiter: View {
    @Environment(Modell.self) private var modell
    @State private var stand: Speicher.Stand?
    @State private var fragen = false
    @State private var meldung: String?
    @State private var sprachwahl = Sprachwahl.gewaehlt
    private func text(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }
    var body: some View {
        @Bindable var modell = modell
        Form {
            Section {
                Picker("Darstellung", selection: $modell.einst.seite.ansicht.thema) { Text("Automatisch").tag("auto"); Text("Hell").tag("hell"); Text("Dunkel").tag("dunkel") }
                Picker(selection: $sprachwahl) { Text("Wie im System").tag(""); ForEach(Sprachwahl.sprachen, id: \.0) { Text(verbatim: $0.1).tag($0.0) } } label: { Text("Sprache"); Text("Gilt ab dem nächsten Start von PhotoSort.") }
                    .onChange(of: sprachwahl) { Sprachwahl.gewaehlt = sprachwahl }
                Toggle(isOn: $modell.einst.seite.ansicht.gemeinsam) { Text("Gemeinsam vergrößern"); Text("Vergrößerst du ein Foto, zeigen alle Fotos der Serie dieselbe Stelle, möglichst dasselbe Gesicht.") }
                Toggle(isOn: $modell.einst.mitteilen) { Text("Mitteilen, wenn etwas fertig ist"); Text("Nur wenn es länger dauert und du gerade in einer anderen App bist.") }
            }
            Section {
                Toggle(isOn: $modell.einst.versionen) { Text("Auf neue Versionen hinweisen"); Text("Fragt beim Start höchstens einmal am Tag bei GitHub nach. Über dich und deine Fotos wird dabei nichts übertragen.") }
            }
            Section {
                LabeledContent("Belegter Speicher") { if let s = stand { Text(text(s.gesamt)).monospacedDigit() } else { ProgressView().controlSize(.small) } }
                LabeledContent {
                    Button("Löschen …") { fragen = true }.disabled((stand?.loeschbar ?? 0) == 0 || modell.job != nil || modell.arbeitet != nil)
                } label: { Text("Vorschaubilder"); Text(meldung ?? stand.map { $0.loeschbar == 0 ? L("Gerade gibt es nichts zu löschen.") : L("\(text($0.loeschbar)) lassen sich freigeben.") } ?? L("Wird berechnet …")) }
                LabeledContent("Speicherort") { Button("Im Finder zeigen") { modell.allesSichern(); NSWorkspace.shared.activateFileViewerSelecting([Ablage.einstellungen]) } }
            } header: { Text("Daten") } footer: { Text("Einstellungen, Vorschaubilder und deine Auswahl liegen nur auf diesem Mac, in lesbaren Dateien. Passwörter und API-Schlüssel liegen im Schlüsselbund.").foregroundStyle(.secondary) }
        }.formStyle(.grouped)
        .task(id: modell.album?.id) { stand = await modell.speicherMessen() }
        .alert("Vorschaubilder löschen?", isPresented: $fragen) {
            Button("Löschen", role: .destructive) { Task { meldung = await modell.vorschauenLoeschen(); stand = await modell.speicherMessen() } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Deine Fotos, deine Auswahl und die Bewertungen bleiben erhalten. PhotoSort lädt die Bilder beim nächsten Öffnen eines Albums neu, dafür muss die Bildquelle erreichbar sein. Das geöffnete Album behält seine Vorschaubilder.") }
    }
}
