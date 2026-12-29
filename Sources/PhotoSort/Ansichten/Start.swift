import SwiftUI

struct StartAnsicht: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if let v = modell.neueVersion { NeueVersion(version: v) }
                if modell.album != nil { Aktuell() } else { Willkommen() }
                Zuletzt()
                Neue()
            }.padding(.horizontal, 30).padding(.vertical, 24).frame(maxWidth: 1180, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    static func andere(_ m: Modell) -> [AlbumInfo] { QuellenID.gebaute.flatMap { m.alben[$0] ?? [] }.filter { $0.id != m.album?.id } }
}

private struct NeueVersion: View {
    let version: String
    @Environment(Modell.self) private var modell
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) { Text("PhotoSort \(version) ist da").fontWeight(.semibold); Text("Du hast Version \(modell.version).").font(.callout).foregroundStyle(.secondary) }
            Spacer()
            Button("Zur Download-Seite") { NSWorkspace.shared.open(Version.seite) }.buttonStyle(.glass)
        }.padding(.horizontal, 18).padding(.vertical, 12).background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 18))
    }
}

private struct Willkommen: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Willkommen").font(.largeTitle.bold())
            Text("PhotoSort findet ähnliche Fotos, schlägt die schönsten vor, und du entscheidest, welche bleiben. Alles bleibt auf deinem Mac. Wo liegen deine Fotos?").foregroundStyle(.secondary).frame(maxWidth: 560, alignment: .leading)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                ForEach([QuellenID.apple, .ordner, .kamera, .immich]) { q in
                    Button { if modell.eingerichtet(q) { modell.ort = .quelle(q) } else { modell.hinzufuegen(q) } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: q.info.symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.tint).frame(height: 38)
                            Text(q.info.name).font(.headline); Text(q.info.unter).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 18)).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }.padding(.top, 16)
            HStack(spacing: 10) {
                Button("Alle Bildquellen ansehen") { modell.quellenBlatt = true }
                Button("Mit Beispielfotos ausprobieren") { modell.beispielOeffnen() }.help("Öffnet ein Album mit gezeichneten Fotos")
            }.buttonStyle(.glass).controlSize(.large).padding(.top, 6)
            Text("Du kannst auch einfach einen Ordner aus dem Finder hierher ziehen.").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
        }
    }
}

/// Das geöffnete Album: Hier geht es weiter
private struct Aktuell: View {
    @Environment(Modell.self) private var modell
    private func reihe(_ s: Serie?) -> [Bild] {
        // So viele Fotos, wie nebeneinander passen, immer vollständig
        var r: [Bild] = [], b = 0.0
        for p in s?.fotos ?? modell.serien.compactMap({ $0.fotos.first(where: modell.behalten) }) { if !r.isEmpty, b + p.verhaeltnis > 2.6 { break }; b += p.verhaeltnis; r.append(p) }
        return r
    }
    var body: some View {
        let s = modell.serien, jetzt = modell.durchgang, weiter = modell.weiterMit, fertig = jetzt.filter(modell.istFertig).count, raus = modell.raus.count, fotos = reihe(weiter), was = imSatz(modell.mitEinzelnen ? L("Serien und Einzelfotos") : L("Serien"))
        HStack(alignment: .center, spacing: 28) {
            if !fotos.isEmpty {
                let summe = fotos.map(\.verhaeltnis).reduce(0, +), h = min(270, 560 / summe)
                Button { if let w = weiter { modell.zeige(w) } else { modell.ort = .uebersicht } } label: {
                    HStack(spacing: 8) { ForEach(fotos) { Fotobild(bild: $0, seite: 1000).frame(width: h * $0.verhaeltnis, height: h).clipShape(.rect(cornerRadius: 10)) } }
                }.buttonStyle(.plain).layoutPriority(1)
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(modell.album?.name ?? "").font(.title.bold()).lineLimit(3)
                Text(s.isEmpty ? "Keine ähnlichen Fotos gefunden" : weiter == nil ? "Alle \(s.count) \(was) durchgesehen" : "\(fertig) von \(jetzt.count) \(modell.hatFruehere ? L("neuen ") : "")\(was) fertig")
                if !jetzt.isEmpty { ProgressView(value: Double(fertig), total: Double(jetzt.count)).tint(.ja) }
                Text([anzahl(modell.bilder.count, "Foto", "Fotos"), raus > 0 ? L("\(raus) aussortiert, noch \(modell.imBehaelter)") : nil].compactMap { $0 }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 9) {
                    if let w = weiter { Button { modell.zeige(w) } label: { Text(fertig == 0 ? "Loslegen" : "Weitermachen").frame(minWidth: 130) }.buttonStyle(.glassProminent).tint(.ja) }
                    HStack { 
                        if raus > 0, modell.darfAendern { Button(modell.anwendenTitel) { modell.anwenden() }.help("\(modell.aktionText) \(Modell.einstellbar)").buttonStyle(.glass) }
                        if !s.isEmpty { Button("Übersicht") { modell.ort = .uebersicht }.buttonStyle(.glass) }
                    }
                }.controlSize(.large).padding(.top, 8)
            }.frame(minWidth: 250, maxWidth: .infinity, alignment: .leading)
        }
        .padding(22).background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 26))
    }
}

private struct Zuletzt: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        let l = modell.zuletzt.filter { $0.id != modell.album?.id }.prefix(8)
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Zuletzt geöffnet").font(.title2.bold()).padding(.bottom, 2)
                ForEach(Array(l)) { Albumzeile(album: $0, stand: modell.stand($0)!) }
            }
        }
    }
}
private struct Albumzeile: View {
    let album: AlbumInfo, stand: EinstellungenDatei.AlbumStand
    @Environment(Modell.self) private var modell
    @State private var drueber = false
    var body: some View {
        Button { modell.oeffnen(album) } label: {
            HStack(spacing: 14) {
                Titelbild(album: album).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) { Text(album.name).fontWeight(.medium).lineLimit(1); Text(album.quelle.info.name + (album.anzahl == 0 && Zeitraum(album.id) != nil ? "" : ", \(anzahl(album.anzahl, "Foto", "Fotos"))")).font(.callout).foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if stand.serien == 0 { Text("Keine Serien").foregroundStyle(.secondary) }
                    else if stand.fertig >= stand.serien { Label("Fertig", systemImage: "checkmark.circle.fill").foregroundStyle(Color.ja) }
                    else { VStack(alignment: .leading, spacing: 3) { ProgressView(value: Double(stand.fertig), total: Double(stand.serien)).tint(.ja); Text("\(stand.fertig) von \(stand.serien) Serien").font(.caption).foregroundStyle(.secondary) } }
                }.frame(width: 150, alignment: .leading)
                Text(stand.raus > 0 ? "\(stand.raus) noch \(album.quelle.info.ordner ? L("im Ordner") : Zeitraum(album.id) != nil ? L("im Zeitraum") : L("im Album"))" : "").foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                Text(wannText(stand.zuletzt)).foregroundStyle(.secondary).frame(width: 140, alignment: .trailing)
            }.font(.callout).monospacedDigit().padding(.horizontal, 10).padding(.vertical, 7).background(.primary.opacity(drueber ? 0.06 : 0), in: .rect(cornerRadius: 13)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { drueber = $0 }.help(album.ort ?? album.name)
    }
}
private struct Neue: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        let l = StartAnsicht.andere(modell).filter { modell.stand($0) == nil && $0.anzahl > 0 }.sorted { ($0.geaendert ?? "") > ($1.geaendert ?? "") }.prefix(12)
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Noch nicht geöffnet").font(.title2.bold())
                ScrollView(.horizontal) { HStack(alignment: .top, spacing: 16) { ForEach(Array(l)) { Albumkarte(album: $0).frame(width: 168) } } }.scrollIndicators(.never)
            }
        }
    }
}

struct Albumkarte: View {
    let album: AlbumInfo
    @Environment(Modell.self) private var modell
    @State private var drueber = false
    private var zusatz: String {
        let s = modell.stand(album)
        let z = !album.erreichbar ? L("nicht erreichbar") : album.id == modell.album?.id ? L("geöffnet") : !album.aenderbar ? L("nur ansehen") : s.map { $0.serien > 0 && $0.fertig >= $0.serien ? L("fertig") : $0.fertig > 0 ? L("angefangen") : "" } ?? (album.geteilt ? L("geteilt") : "")
        return [album.erreichbar ? anzahl(album.anzahl, "Bild", "Bilder") : "", z].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    var body: some View {
        Button { modell.oeffnen(album) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Titelbild(album: album).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(drueber ? 0.3 : 0.08)) }.padding(.bottom, 5)
                Text(album.name).fontWeight(.medium).lineLimit(1); Text(zusatz).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }.contentShape(.rect)
        }.buttonStyle(.plain).onHover { drueber = $0 }.disabled(!album.erreichbar).help(album.ort ?? album.name)
        .contextMenu {
            Button("Öffnen") { modell.oeffnen(album) }
            if album.quelle.info.ordner {
                Button("Im Finder zeigen") { if let o = album.ort { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: o)]) } }
                Divider(); Button("Aus der Liste nehmen …") { modell.ordnerVergessen(album) }
            }
        }
    }
}
