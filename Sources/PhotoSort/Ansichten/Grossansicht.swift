import SwiftUI

struct Grossansicht: View {
    @Environment(Modell.self) private var modell
    @State private var zoom = 1.0
    @State private var anker = UnitPoint.center

    var body: some View {
        if let s = modell.serie, let p = modell.fokusBild {
            let jaFarbe = modell.istFrueher(s) ? Color.frueher : .ja
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.mehrere ? L("\(modell.fokus + 1) von \(s.fotos.count), \(p.punkte) Punkte") : p.zeitText).fontWeight(.semibold)
                        Text(p.foto.beschreibung).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Nach rechts drehen", systemImage: "rotate.right") { modell.drehen(p, 90) }.labelStyle(.iconOnly).buttonStyle(.glass).help("Nach rechts drehen")
                    if s.mehrere || modell.mitEinzelnen || p.entfernt {
                        let ja = modell.behalten(p)
                        Button { modell.umschalten(p) } label: {
                            Label(p.geschuetzt ? "Bleibt immer" : p.entfernt ? (ja ? "Kommt zurück" : "Entfernt, zurückholen") : ja ? "Behalten" : "Raus", systemImage: p.geschuetzt ? "lock.fill" : ja ? "checkmark" : p.entfernt ? "plus" : "xmark").fontWeight(.semibold).frame(minWidth: 96)
                        }.buttonStyle(.glassProminent).tint(p.geschuetzt ? .fest : ja ? jaFarbe : .gray)
                    }
                    Button("Schließen", systemImage: "xmark") { modell.grossZu() }.labelStyle(.iconOnly).buttonStyle(.glass).help("Schließen")
                }.controlSize(.large).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10).padding(.leading, 64)
                GeometryReader { g in
                    Fotobild(bild: p, seite: 2048)
                        .frame(width: g.size.width, height: g.size.height)
                        .scaleEffect(zoom, anchor: anker)
                        .overlay { Gesichterebene(serie: s, bild: p, lupe: false, zoom: zoom, anker: anker) }
                        .contentShape(.rect)
                        .onTapGesture { o in anker = UnitPoint(x: o.x / g.size.width, y: o.y / g.size.height); withAnimation(.snappy(duration: 0.25)) { zoom = zoom > 1 ? 1 : 2.4 } }
                        .onContinuousHover { h in if zoom > 1, case .active(let o) = h { anker = UnitPoint(x: o.x / g.size.width, y: o.y / g.size.height) } }
                        .gesture(MagnifyGesture().onChanged { zoom = max(1, min(6, $0.magnification)); anker = $0.startAnchor }.onEnded { _ in if zoom < 1.1 { withAnimation(.snappy) { zoom = 1 } } })
                }.clipped().padding(.horizontal, 20)
                    .overlay(alignment: .leading) { pfeil(L("Voriges Foto"), "chevron.left", -1).disabled(modell.fokus == 0).opacity(modell.fokus == 0 ? 0 : 1) }
                    .overlay(alignment: .trailing) { pfeil(L("Nächstes Foto"), "chevron.right", 1).disabled(modell.fokus >= s.fotos.count - 1).opacity(modell.fokus >= s.fotos.count - 1 ? 0 : 1) }
                if s.mehrere {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(Array(s.fotos.enumerated()), id: \.element.id) { i, q in
                                Button { modell.fokus = i } label: {
                                    Fotobild(bild: q, seite: 400).frame(height: 62).clipShape(.rect(cornerRadius: 7)).padding(3)
                                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(i == modell.fokus ? Color.primary : .clear, lineWidth: 2.5) }
                                        .overlay(alignment: .bottom) { Capsule().fill(modell.behalten(q) ? (q.geschuetzt ? Color.fest : jaFarbe) : .clear).frame(width: 22, height: 4).offset(y: 7) }
                                }.buttonStyle(.plain).accessibilityLabel("Foto \(i + 1)")
                            }
                        }.padding(.horizontal, 20).padding(.vertical, 12)
                    }.scrollIndicators(.never).defaultScrollAnchor(.center).frame(height: 96).fixedSize(horizontal: false, vertical: true)
                } else { Color.clear.frame(height: 18) }
            }
            .background(Color.buehne).ignoresSafeArea()
            .onChange(of: p.id) { zoom = 1 }
        }
    }
    private func pfeil(_ t: String, _ b: String, _ d: Int) -> some View {
        Button(t, systemImage: b) { modell.fokusVerschieben(d) }.labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.extraLarge).buttonBorderShape(.circle).padding(22)
    }
}
