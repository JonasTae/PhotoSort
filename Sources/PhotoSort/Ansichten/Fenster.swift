import SwiftUI

struct Fenster: View {
    @Environment(Modell.self) private var modell
    @State private var spalten = NavigationSplitViewVisibility.all      // bleibt offen, bis man sie selbst einklappt
    @State private var kuerzel = false
    @State private var ziehen = false                            // ein Ordner schwebt über dem Fenster
    @State private var neueQuelle: QuellenID?                    // geht auf, sobald das Auswahlfenster zu ist

    private var wahl: Binding<Ort?> { Binding { modell.ort == .uebersicht ? .vergleich : modell.ort } set: { if let o = $0, modell.job == nil, !(o == .vergleich && modell.ort == .uebersicht) { modell.ort = o } } }
    private var imAlbumOrt: Bool { modell.job == nil && modell.album != nil && (modell.ort == .vergleich || modell.ort == .uebersicht) }

    var body: some View {
        @Bindable var modell = modell
        NavigationSplitView(columnVisibility: $spalten) {
            List(selection: wahl) {
                Label("Start", systemImage: "house").tag(Ort.start)
                if let a = modell.album {
                    // Vergleich oder Übersicht wählt man oben in der Leiste
                    Section("Geöffnet") { Label(a.name, systemImage: "photo.stack").tag(Ort.vergleich) }
                }
                Section("Bildquellen") {
                    // Eingerichtete Quellen, dazu die gerade gezeigte
                    ForEach(QuellenID.gebaute.filter { modell.eingerichtet($0) || modell.ort == .quelle($0) }) { q in
                        Label(q.info.name, systemImage: q.info.symbol).badge(Text(kurzlage(q))).tag(Ort.quelle(q))
                            .contextMenu {
                                Button("Aktualisieren", systemImage: "arrow.clockwise") { modell.aktualisieren(q) }.disabled(modell.laedt.contains(q))
                                if q.info.ordner { Button("Ordner hinzufügen …", systemImage: "plus") { modell.ordnerBlatt = q } }
                                if modell.zugang(q) { Button("Zugang ändern …", systemImage: "key") { modell.zugangBlatt = q } }
                                if modell.eingerichtet(q) {
                                    Divider()
                                    Button(q == .apple || q == .kamera ? "Entfernen" : "Entfernen …", systemImage: "trash", role: .destructive) { modell.entfernen(q) }.disabled(modell.arbeitet != nil)
                                }
                            }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack { Button { modell.quellenBlatt = true } label: { Label("Quelle hinzufügen", systemImage: "plus") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Bildquelle hinzufügen"); Spacer() }.padding(.horizontal, 16).padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 300)
            .disabled(modell.job != nil)
        } detail: {
            inhalt
                .overlay(alignment: .bottom) { hinweis }
                .overlay { if let t = modell.arbeitet { Arbeitsanzeige(text: t, abbrechen: modell.abbruch == nil ? nil : { modell.arbeitAbbrechen() }) } }
                .toolbar { leiste }
                .navigationTitle(titel).navigationSubtitle(untertitel)
        }
        .overlay { if modell.gross { Grossansicht().transition(.opacity) } }
        .dropDestination(for: URL.self) { u, _ in modell.ordnerFallen(u); return true } isTargeted: { ziehen = $0 }
        .overlay { if ziehen { Ablegen() } }
        .toolbar(modell.gross ? .hidden : .automatic, for: .windowToolbar)
        .sheet(item: $modell.blatt, onDismiss: { modell.augen = nil }) { b in switch b { case .aufrichten: AufrichtenBlatt(); case .augen: if let a = modell.augen { AugenBlatt(pruefung: a) } } }
        .sheet(isPresented: $modell.quellenBlatt, onDismiss: { if let q = neueQuelle { neueQuelle = nil; modell.hinzufuegen(q) } }) { QuellenBlatt(wahl: $neueQuelle) }
        .sheet(item: $modell.ordnerBlatt) { OrdnerBlatt(art: $0) }
        .sheet(item: $modell.zugangBlatt) { ZugangBlatt(quelle: $0) }
        .alert(modell.frage?.titel ?? "", isPresented: Binding { modell.frage != nil } set: { if !$0 { modell.frage = nil } }, presenting: modell.frage) { f in
            // Geht etwas unwiderruflich verloren, liegt die Eingabetaste auf „Abbrechen“
            if f.gefahr { Button(f.knopf, role: .destructive) { f.ja() }; Button("Abbrechen", role: .cancel) {}.keyboardShortcut(.defaultAction) }
            else { Button(f.knopf) { f.ja() }.keyboardShortcut(.defaultAction); if !f.nurInfo { Button("Abbrechen", role: .cancel) {} } }
        } message: { Text($0.text) }
    }

    private func kurzlage(_ q: QuellenID) -> String {
        switch modell.zustand[q] {
        case .fehlt: return L("Einrichten")
        case .offen: return L("Erlauben")
        case .fragt: return L("Wartet")
        case .offline: return L("Offline")
        case .abgelehnt, .eingeschraenkt: return L("Kein Zugriff")
        case .gestoert: return L("Gestört")
        default: return modell.alben[q].flatMap { $0.isEmpty ? nil : $0.count.formatted() } ?? ""
        }
    }

    @ViewBuilder private var inhalt: some View {
        if let j = modell.job, !j.sofort { Ladeanzeige(job: j) } else {
            switch modell.ort {
            case .start: StartAnsicht()
            case .vergleich: if modell.album != nil { VergleichAnsicht() } else { StartAnsicht() }
            case .uebersicht: if modell.album != nil { UebersichtAnsicht() } else { StartAnsicht() }
            case .quelle(let q): BibliothekAnsicht(quelle: q).id(q)
            }
        }
    }
    private var titel: String {
        if let j = modell.job, !j.sofort { return L("Album öffnen") }
        return switch modell.ort { case .start: L("Start"); case .quelle(let q): q.info.name; default: modell.album?.name ?? "PhotoSort" }
    }
    private var untertitel: String {
        guard imAlbumOrt else { if case .quelle(let q) = modell.ort, modell.job == nil { return q.info.unter }; return "" }
        let s = modell.durchgang
        if modell.hatFruehere, s.isEmpty { return L("Nichts Neues") }
        return s.isEmpty ? anzahl(modell.bilder.count, "Foto", "Fotos") : L("\(s.filter(modell.istFertig).count) von \(s.count) \(modell.hatFruehere ? L("neuen ") : "")fertig")
    }

    @ToolbarContentBuilder private var leiste: some ToolbarContent {
        @Bindable var modell = modell
        if imAlbumOrt {
            ToolbarItem(placement: .principal) {
                Picker("Ansicht", selection: $modell.ort) {
                    Label("Vergleich", systemImage: "square.split.2x1").tag(Ort.vergleich)
                    Label("Übersicht", systemImage: "square.grid.2x2").tag(Ort.uebersicht)
                }.pickerStyle(.segmented).labelStyle(.titleAndIcon)
            }
            if !modell.zurueck.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { modell.hinzufuegen() } label: { Text("Zurückholen (\(modell.zurueck.count))").padding(.horizontal, 4) }
                        .disabled(!modell.darfAendern || modell.arbeitet != nil).help("Die angeklickten entfernten Fotos wieder in „\(modell.album?.name ?? "")“ holen")
                }
            }
            if !modell.raus.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { modell.anwenden() } label: { Text("\(modell.anwendenName) (\(modell.raus.count))").padding(.horizontal, 4) }
                        .disabled(!modell.darfAendern || modell.arbeitet != nil)
                        .help(modell.darfAendern ? "\(modell.aktionText) \(Modell.einstellbar)" : "Aus diesem Album lässt sich nichts entfernen")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding { modell.mitEinzelnen } set: { modell.einzelneZeigen($0) }) { Label("Einzelfotos", systemImage: "photo").labelStyle(.titleAndIcon) }
                    .help(modell.mitEinzelnen ? "Einzelfotos ausblenden" : "Auch Einzelfotos zeigen")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Tastenkürzel", systemImage: "info.circle") { kuerzel.toggle() }.help("Tastenkürzel").popover(isPresented: $kuerzel, arrowEdge: .bottom) { Tastenliste() }
            }
        }
    }

    @ViewBuilder private var hinweis: some View {
        if let h = modell.hinweis {
            Text(h.text).font(.callout.weight(.medium)).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 11).frame(maxWidth: 520)
                .fixedSize(horizontal: false, vertical: true)
                .glassEffect(.regular, in: .rect(cornerRadius: 20)).padding(.bottom, imAlbumOrt && modell.ort == .vergleich && !modell.durch ? 84 : 24)
                .transition(.move(edge: .bottom).combined(with: .opacity)).allowsHitTesting(false).id(h.id)
        }
    }
}

private struct Ablegen: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 22).strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [10, 8])).padding(20)
            VStack(spacing: 10) { Image(systemName: "folder.badge.plus").font(.system(size: 46, weight: .light)).foregroundStyle(.tint); Text("Ordner hier ablegen").font(.title2.bold()); Text("PhotoSort öffnet ihn wie ein Album.").foregroundStyle(.secondary) }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct Arbeitsanzeige: View {
    let text: String
    var abbrechen: (() -> Void)?
    @State private var sichtbar = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.001).contentShape(.rect).onTapGesture {}      // solange nichts anklicken
            if sichtbar { HStack(spacing: 12) { ProgressView().controlSize(.small); Text(text).font(.callout.weight(.medium)).monospacedDigit(); if let abbrechen { Button("Abbrechen", action: abbrechen).keyboardShortcut(.cancelAction).controlSize(.small) } }.padding(.horizontal, 20).padding(.vertical, 14).glassEffect() }
        }.task { try? await Task.sleep(for: .milliseconds(250)); sichtbar = true }
    }
}

struct Ladeanzeige: View {
    let job: Job
    @Environment(Modell.self) private var modell
    var body: some View {
        VStack(spacing: 14) {
            Text(job.album).font(.title2.weight(.semibold))
            if job.gesamt > 0 { ProgressView(value: Double(job.n), total: Double(job.gesamt)) } else { ProgressView().progressViewStyle(.linear) }
            Text(job.schritt + (job.gesamt > 0 ? L(", \(job.n.formatted()) von \(job.gesamt.formatted())") : " …")).monospacedDigit().foregroundStyle(.secondary)
            Button("Abbrechen", role: .cancel) { modell.abbrechen() }.keyboardShortcut(.cancelAction).padding(.top, 6)
        }
        .frame(width: 380).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.buehne)
    }
}
