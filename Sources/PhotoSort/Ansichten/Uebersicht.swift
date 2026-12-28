import SwiftUI

struct UebersichtAnsicht: View {
    @Environment(Modell.self) private var modell

    private func menge(_ f: Filter) -> [Serie] {
        switch f {
        case .alle: modell.serien
        case .offen: modell.serien.filter { !modell.istFertig($0) }
        case .fertig: modell.serien.filter(modell.istFertig)
        case .einzeln: modell.alleSerien.filter { !$0.mehrere && !$0.nurGeschuetzt }
        }
    }
    private func tage(_ s: [Serie]) -> [(tag: Date?, serien: [Serie])] {
        var r: [(tag: Date?, serien: [Serie])] = []
        for x in s { let t = x.beginn.map(Calendar.current.startOfDay); if r.last.map({ $0.tag == t }) == true { r[r.count - 1].serien.append(x) } else { r.append((t, [x])) } }
        return r
    }

    var body: some View {
        @Bindable var modell = modell
        let filter = Filter(rawValue: modell.einst.seite.ansicht.filter) ?? .alle, liste = menge(filter)
        ScrollViewReader { roll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(tage(liste), id: \.serien[0].id) { t in
                        Text(t.tag?.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) ?? L("Ohne Datum")).font(.title3.weight(.semibold)).padding(.top, 20).padding(.leading, 6)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 14, alignment: .bottom)], alignment: .leading, spacing: 14) {
                            ForEach(t.serien) { Stapel(serie: $0).id($0.id) }
                        }
                    }
                }.padding(.horizontal, 24).padding(.bottom, 30)
            }
            .onAppear { if let s = modell.serie { roll.scrollTo(s.id, anchor: .center) } }
        }
        .overlay { if liste.isEmpty { ContentUnavailableView(filter == .offen ? "Keine offenen Serien mehr" : "Hier ist nichts", systemImage: filter == .offen ? "checkmark.circle" : "photo.on.rectangle.angled") } }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Filter", selection: $modell.einst.seite.ansicht.filter) { ForEach(Filter.allCases) { Text("\($0.name)  \(menge($0).count)").tag($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.vertical, 8).frame(maxWidth: .infinity)
        }
        .background(Color.buehne)
    }
}

struct Stapel: View {
    let serie: Serie
    @Environment(Modell.self) private var modell
    @State private var drueber = false
    var body: some View {
        let fertig = modell.istFertig(serie), offenbar = serie.mehrere || modell.mitEinzelnen, raus = !serie.mehrere && offenbar && !modell.behalten(serie.fotos[0]), hier = offenbar && serie.id == modell.serie?.id
        let frueher = modell.istFrueher(serie), uhr = serie.beginn?.formatted(date: .omitted, time: .shortened)
        Button { if offenbar { modell.zeige(serie) } else { modell.grossAuf(serie) } } label: {
            VStack(spacing: 7) {
                ZStack {
                    if serie.mehrere {
                        ForEach([2, 1], id: \.self) { i in Color.fein.aspectRatio(serie.vorschlag.verhaeltnis, contentMode: .fit).clipShape(.rect(cornerRadius: 7)).overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.14)) }
                            .rotationEffect(.degrees(Double(i) * 2.6)).offset(x: Double(i) * 2.5) }
                    }
                    Fotobild(bild: serie.vorschlag, seite: 480).clipShape(.rect(cornerRadius: 7)).shadow(color: .black.opacity(0.18), radius: 4, y: 2).opacity(raus ? 0.4 : 1)
                        .overlay(alignment: .topTrailing) {
                            if fertig, offenbar, !raus { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(frueher ? Color.aufFrueher : .aufJa).frame(width: 22, height: 22).background(frueher ? Color.frueher : .ja, in: .circle).padding(6) }
                        }
                }.frame(height: 132)
                HStack(spacing: 6) {
                    Text(serie.mehrere ? L("\(serie.fotos.count) Fotos") : uhr ?? L("Foto")).fontWeight(.medium)
                    if offenbar {
                        Text(serie.mehrere ? [uhr, fertig ? L("\(serie.da.filter(modell.behalten).count) behalten") : L("offen")].compactMap { $0 }.joined(separator: ", ") : serie.fotos[0].entfernt ? (raus ? L("entfernt") : L("kommt zurück")) : raus ? (fertig ? L("raus") : L("raus, noch offen")) : fertig ? L("behalten") : L("offen")).foregroundStyle(.secondary)
                    }
                }.font(.callout).lineLimit(1)
            }
            .padding(12).frame(maxWidth: .infinity)
            .background(hier ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.primary.opacity(drueber ? 0.06 : 0)), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { drueber = $0 }
        .contextMenu {
            Button(offenbar ? "Serie vergleichen" : "Groß anzeigen") { if offenbar { modell.zeige(serie) } else { modell.grossAuf(serie) } }
            if serie.mehrere { Divider(); SerienMenue(modell: modell, serie: serie) }
        }
    }
}
