import SwiftUI

struct BibliothekAnsicht: View {
    let quelle: QuellenID
    @Environment(Modell.self) private var modell
    @State private var suche = ""

    var body: some View {
        let alle = modell.alben[quelle] ?? [], liste = suche.isEmpty ? alle : alle.filter { $0.name.localizedStandardContains(suche) }, zeiten = suche.isEmpty ? modell.zeitraeume(quelle) : []
        Group {
            if let z = modell.zustand[quelle], !z.mitAlben { zugang(z) }
            else if alle.isEmpty, zeiten.isEmpty { leer } else {
                ScrollView {
                    if modell.zustand[quelle] == .offline { Label("\(modell.stoerung[quelle] ?? L("\(quelle.info.name) ist gerade nicht erreichbar.")) Schon geladene Alben kannst du trotzdem durchsehen.", systemImage: "wifi.slash").padding(.horizontal, 26).foregroundStyle(.secondary).padding(.top, 16) }
                    if !zeiten.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Zeiträume").font(.title2.bold())
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 12)], alignment: .leading, spacing: 12) { ForEach(zeiten) { Zeitkarte(album: $0) }; Zeitwahl(quelle: quelle) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top], 26)
                        if !liste.isEmpty { Text("Alben").font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.top, 22).padding(.bottom, -12) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 20, alignment: .top)], spacing: 24) { ForEach(liste) { Albumkarte(album: $0) } }.padding(26)
                }
                .overlay { if liste.isEmpty, !suche.isEmpty { ContentUnavailableView.search(text: suche) } }
                .searchable(text: $suche, prompt: "Suchen")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            if quelle.gebaut {
                ToolbarItemGroup(placement: .primaryAction) {
                    if modell.laedt.contains(quelle) { ProgressView().controlSize(.small) } else { Button("Aktualisieren", systemImage: "arrow.clockwise") { modell.albenHolen(quelle) }.help("Alben neu laden") }
                    if quelle.info.ordner { Button("Ordner hinzufügen", systemImage: "plus") { modell.ordnerBlatt = quelle }.help("Ordner hinzufügen") }
                    if quelle.server != nil, modell.eingerichtet(quelle) { Button("Zugang", systemImage: "key") { modell.zugangBlatt = quelle }.help("Zugang zu \(quelle.info.name) ändern") }
                }
            }
        }
        .onAppear { if quelle == .apple || quelle == .kamera || modell.zustand[quelle] == nil { modell.albenHolen(quelle) } }
    }

    @ViewBuilder private var leer: some View {
        if modell.laedt.contains(quelle) { ProgressView() } else if quelle == .kamera {
            erklaerung(L("Kein Gerät gefunden"), quelle.info.symbol) { Button("Erneut suchen") { modell.albenHolen(.kamera) } }
        } else if quelle.info.ordner {
            erklaerung(L("Noch kein Ordner"), "folder.badge.plus") { Button("Ordner hinzufügen …") { modell.ordnerBlatt = quelle }.buttonStyle(.glassProminent) }
        } else { ContentUnavailableView("Hier gibt es noch keine Alben", systemImage: "photo.on.rectangle") }
    }
    /// Linksbündig, weil manche Quellen nummerierte Schritte haben
    private func erklaerung(_ titel: String, _ symbol: String, @ViewBuilder _ knopf: () -> some View) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                Text(titel).font(.title2.bold())
                VStack(alignment: .leading, spacing: 12) { Text(quelle.info.text); Text(quelle.info.grenze).foregroundStyle(.secondary) }.frame(maxWidth: 480, alignment: .leading).textSelection(.enabled)
                knopf().controlSize(.large).padding(.top, 6)
            }.padding(30).frame(maxWidth: .infinity).containerRelativeFrame(.vertical, alignment: .center) { h, _ in max(h, 420) }
        }
    }
    @ViewBuilder private func zugang(_ z: Zustand) -> some View {
        if z == .fehlt { erklaerung(titel(z), quelle.info.symbol) { Button("\(quelle.info.name) einrichten …") { modell.zugangBlatt = quelle }.buttonStyle(.glassProminent) } } else { hindernis(z) }
    }
    private func hindernis(_ z: Zustand) -> some View {
        ContentUnavailableView { Label(titel(z), systemImage: quelle.info.symbol) } description: { Text(text(z)).frame(maxWidth: 440) } actions: {
            switch z {
            case .offen: Button("Zugriff auf Fotos erlauben …") { Task { await modell.fotosErlauben() } }.buttonStyle(.glassProminent).controlSize(.large)
            case .abgelehnt, .eingeschraenkt:
                Button("Systemeinstellungen öffnen") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!) }.buttonStyle(.glassProminent).controlSize(.large)
                Button("Erneut prüfen") { modell.albenHolen(quelle) }
            case .fragt: ProgressView().controlSize(.small)
            default:
                Button("Erneut versuchen") { modell.albenHolen(quelle) }.buttonStyle(.glassProminent).controlSize(.large)
                if quelle.server != nil { Button("Zugang ändern …") { modell.zugangBlatt = quelle } }
            }
        }
    }
    private func titel(_ z: Zustand) -> String {
        switch z { case .fehlt: L("Mit \(quelle.info.name) verbinden"); case .offen: L("Alben aus der Fotos-App"); case .fragt: L("macOS fragt dich jetzt um Erlaubnis"); case .abgelehnt, .eingeschraenkt: L("Kein Zugriff auf deine Fotos"); default: L("\(quelle.info.name) ist nicht erreichbar") }
    }
    private func text(_ z: Zustand) -> String {
        switch z {
        case .offen: L("\(quelle.info.text) Es wird nichts hochgeladen. Aussortierte Fotos verlassen nur das Album, in deiner Mediathek bleiben sie. macOS fragt dich gleich um Erlaubnis, bitte erlaube den vollen Zugriff.")
        case .fragt: L("Bestätige im Dialog, dass PhotoSort auf deine Fotos zugreifen darf. Danach erscheinen hier deine Alben.")
        case .abgelehnt: L("Schalte „PhotoSort“ in den Systemeinstellungen unter „Datenschutz & Sicherheit“, „Fotos“ ein und prüfe dann erneut.")
        case .eingeschraenkt: L("PhotoSort darf nur einzelne Fotos sehen und kennt deshalb deine Alben nicht. Erlaube in den Systemeinstellungen den vollen Zugriff.")
        case .gestoert(let t): t
        default: "\(quelle.info.text) \(quelle.info.grenze)"
        }
    }
}

/// Alle Fotos der Mediathek aus einer Zeit
private struct Zeitkarte: View {
    let album: AlbumInfo
    @Environment(Modell.self) private var modell
    private var zusatz: String {
        let s = modell.stand(album), z = album.id == modell.album?.id ? L("geöffnet") : s.map { $0.serien > 0 && $0.fertig >= $0.serien ? L("fertig") : $0.fertig > 0 ? L("\($0.fertig) von \($0.serien) Serien") : "" } ?? ""
        return [album.anzahl > 0 ? anzahl(album.anzahl, "Foto", "Fotos") : "", z].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    var body: some View {
        Button { modell.oeffnen(album) } label: { Zeitflaeche(symbol: "calendar", titel: album.name, text: zusatz) }.buttonStyle(.plain)
            .contextMenu { if Zeitraum(album.id)?.fest == true { Button("Aus der Liste nehmen", systemImage: "minus.circle") { modell.zeitraumVergessen(album) }.disabled(album.id == modell.album?.id) } }
    }
}
private struct Zeitflaeche: View {
    let symbol: String, titel: String, text: String
    @State private var drueber = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 19, weight: .light)).foregroundStyle(.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) { Text(titel).fontWeight(.medium).lineLimit(2); if !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1) } }
            Spacer(minLength: 0)
        }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(.quaternary.opacity(drueber ? 0.9 : 0.5), in: .rect(cornerRadius: 14)).contentShape(.rect).onHover { drueber = $0 }
    }
}
private struct Zeitwahl: View {
    let quelle: QuellenID
    @Environment(Modell.self) private var modell
    @State private var offen = false
    @State private var von = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
    @State private var bis = Date.now
    var body: some View {
        Button { offen = true } label: { Zeitflaeche(symbol: "calendar.badge.plus", titel: L("Eigener Zeitraum …"), text: "") }.buttonStyle(.plain)
            .popover(isPresented: $offen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Form { DatePicker("Von", selection: $von, in: ...Date.now, displayedComponents: .date); DatePicker("Bis", selection: $bis, in: ...Date.now, displayedComponents: .date) }.formStyle(.columns)
                    HStack { Spacer(); Button("Öffnen") { offen = false; modell.oeffnen(Zeitraum(quelle, von: von, bis: bis).album()) }.keyboardShortcut(.defaultAction) }
                }.padding(18).frame(width: 260)
            }
    }
}

/// Was sich noch hinzufügen lässt, nach Art geordnet. Ordner stehen immer da, weil es mehrere sein können.
struct QuellenBlatt: View {
    @Binding var wahl: QuellenID?
    @Environment(Modell.self) private var modell
    @Environment(\.dismiss) private var zu
    private let gruppen: [(String, [QuellenID])] = [(L("Auf diesem Mac"), [.apple, .ordner, .kamera, .xmp]), (L("Eigener Server oder NAS"), [.immich, .photoprism, .nextcloud, .piwigo, .librephotos, .lychee, .synology, .qnap])]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Quelle hinzufügen").font(.title2.bold()).padding([.horizontal, .top], 22).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(gruppen, id: \.0) { g in
                        let l = g.1.filter { $0.gebaut && (!modell.eingerichtet($0) || $0 == .ordner) }
                        if !l.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(g.0).font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], alignment: .leading, spacing: 12) { ForEach(l) { q in Quellenkarte(quelle: q) { wahl = q; zu() } } }
                            }
                        }
                    }
                    Text("Google Drive, Dropbox, OneDrive und iCloud Drive öffnest du über „Ordner“. Google Fotos und Amazon Photos lassen fremde Apps nicht an deine Alben.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 22).padding(.bottom, 8)
            }
            HStack { Spacer(); Button("Abbrechen", role: .cancel) { zu() }.keyboardShortcut(.cancelAction) }.padding(22)
        }.frame(width: 580, height: 650)
    }
}
private struct Quellenkarte: View {
    let quelle: QuellenID, tu: () -> Void
    @State private var drueber = false
    var body: some View {
        Button(action: tu) {
            HStack(spacing: 14) {
                Image(systemName: quelle.info.symbol).font(.system(size: 20, weight: .light)).foregroundStyle(.tint).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) { Text(quelle.info.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8); Text(quelle.info.unter).font(.callout).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(.quaternary.opacity(drueber ? 0.9 : 0.5), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { drueber = $0 }
    }
}

struct OrdnerBlatt: View {
    let art: QuellenID
    @Environment(Modell.self) private var modell
    @Environment(\.dismiss) private var zu
    @State private var ordner: URL?
    @State private var unter = false
    @State private var wahl = false
    @State private var laeuft = false
    @State private var fehler: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ordner hinzufügen").font(.title2.bold())
            Text(art.info.text).foregroundStyle(.secondary)
            HStack { Image(systemName: "folder").foregroundStyle(.tint); Text(ordner?.path(percentEncoded: false) ?? L("Noch kein Ordner gewählt")).lineLimit(1).truncationMode(.middle).foregroundStyle(ordner == nil ? .secondary : .primary); Spacer(); Button("Auswählen …") { wahl = true } }
                .padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            Toggle("Mit Unterordnern", isOn: $unter)
            Text(art.info.grenze).font(.callout).foregroundStyle(.secondary)
            if let f = fehler { Text(f).foregroundStyle(Color.warnung) }
            HStack { Spacer(); if laeuft { ProgressView().controlSize(.small) }; Button("Abbrechen", role: .cancel) { zu() }.keyboardShortcut(.cancelAction); Button("Öffnen") { los() }.keyboardShortcut(.defaultAction).disabled(ordner == nil || laeuft) }
        }.padding(22).frame(width: 480)
        .fileImporter(isPresented: $wahl, allowedContentTypes: [.folder]) { if case .success(let u) = $0 { ordner = u; fehler = nil } }
        .onAppear { if let u = modell.ordnerVorgabe { ordner = u; unter = true; modell.ordnerVorgabe = nil } }
    }
    private func los() {
        guard let o = ordner else { return }
        laeuft = true; fehler = nil
        Task { do { try await modell.ordnerDazu(o, unterordner: unter, art: art); zu() } catch { fehler = meldung(error) }; laeuft = false }
    }
}

struct ZugangBlatt: View {
    let quelle: QuellenID
    @Environment(Modell.self) private var modell
    @Environment(\.dismiss) private var zu
    @State private var eingabe = Zugang()
    @State private var laeuft = false
    @State private var fehler: String?
    @State private var code: String?
    @State private var halt = Kasten(false)
    var body: some View {
        let da = modell.zugang(quelle), f = quelle.info.formular ?? Formular(anleitung: "", felder: [])
        VStack(alignment: .leading, spacing: 14) {
            Text("Mit \(quelle.info.name) verbinden").font(.title2.bold())
            if !da, !quelle.info.grenze.isEmpty { Text(quelle.info.grenze).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            // Lange Anleitungen scrollen, damit das Fenster auf kleine Bildschirme passt
            if f.anleitung.count > 600 { ScrollView { anleitung(f) }.frame(height: 285) } else { anleitung(f) }
            Form {
                ForEach(f.felder, id: \.name) { x in
                    switch x.art {
                    case .adresse: TextField(x.name, text: $eingabe.url, prompt: Text(verbatim: x.beispiel))
                    case .nutzer: TextField(x.name, text: $eingabe.nutzer, prompt: Text(verbatim: x.beispiel))
                    case .schluessel: SecureField(x.name, text: $eingabe.schluessel, prompt: Text(verbatim: da ? L("Gespeichert, leer lassen zum Behalten") : x.beispiel))
                    }
                }
            }.formStyle(.columns).disabled(laeuft)
            Text("\(f.hinweis)\(f.hinweis.isEmpty ? "" : " ")Der Zugang bleibt auf diesem Mac.").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if let c = code { LabeledContent("Code für die Anmeldung") { Text(c).font(.title2.monospaced().bold()).textSelection(.enabled) }.padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)) }
            if laeuft, f.knopf != L("Verbinden") { Text("Bestätige die Anmeldung jetzt im Browser.").foregroundStyle(.secondary) }
            if let f = fehler { Text(f).foregroundStyle(Color.warnung).textSelection(.enabled) }
            HStack {
                if da { Button("Zugang entfernen …") { zu(); modell.trennen(quelle) }.disabled(laeuft) }
                Spacer(); if laeuft { ProgressView().controlSize(.small) }
                Button("Abbrechen", role: .cancel) { zu() }.keyboardShortcut(.cancelAction)
                Button(f.knopf) { los() }.keyboardShortcut(.defaultAction).disabled(laeuft)
            }
        }.padding(22).frame(width: 520)
        .onAppear { let z = modell.einst.zugang(quelle); eingabe.url = z?.url ?? ""; eingabe.nutzer = z?.nutzer ?? "" }
        .onDisappear { let h = halt; h.aendere { $0 = true } }
    }
    private func anleitung(_ f: Formular) -> some View {
        Text(.init(f.anleitung)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func los() {
        laeuft = true; fehler = nil; code = nil
        let h = Kasten(false); halt = h
        Task {
            do {
                try await modell.verbinden(quelle, eingabe, zeige: { u, c in DispatchQueue.main.async { code = c; if ["https", "http"].contains(u.scheme) { NSWorkspace.shared.open(u) } } }, weiter: { !h.wert })
                modell.hinweisen(L("\(quelle.info.name) ist verbunden.")); modell.ort = .quelle(quelle); zu()
            } catch { if !(error is Abgebrochen) { fehler = meldung(error) } }
            laeuft = false; code = nil
        }
    }
}
