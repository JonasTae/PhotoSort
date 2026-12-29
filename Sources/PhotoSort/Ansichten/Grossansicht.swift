import SwiftUI

struct Grossansicht: View {
    @Environment(Modell.self) private var modell
    @State private var maus: CGPoint?            // zuletzt über dem Foto
    @State private var versatz = CGSize.zero     // so weit liegt die vergrößerte Stelle neben der Maus, zum Beispiel nach dem Wechsel zum nächsten Foto
    @State private var anfang: Double?           // Vergrößerung zu Beginn des Aufziehens

    private static func anker(_ ort: CGPoint?, _ g: CGSize, _ p: Bild) -> UnitPoint {
        guard let o = ort, g.width > 0, g.height > 0 else { return .center }
        let l = Gesichterebene.lage(g, p.verhaeltnis, 1, .center)
        return UnitPoint(x: (l.minX + o.x * l.width) / g.width, y: (l.minY + o.y * l.height) / g.height)
    }
    private static func bildort(_ o: CGPoint, _ g: CGSize, _ p: Bild) -> CGPoint {
        let l = Gesichterebene.lage(g, p.verhaeltnis, 1, .center)
        return Blick.klemme(CGPoint(x: (o.x - l.minX) / max(1, l.width), y: (o.y - l.minY) / max(1, l.height)))
    }

    var body: some View {
        if let s = modell.serie, let p = modell.fokusBild {
            let jaFarbe = modell.istFrueher(s) ? Color.frueher : .ja
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.mehrere ? (modell.blind ? L("\(modell.fokus + 1) von \(s.fotos.count)") : L("\(modell.fokus + 1) von \(s.fotos.count), \(p.punkte) Punkte")) : p.zeitText).fontWeight(.semibold)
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
                    let b = modell.blick(auf: p), zoom = b?.faktor ?? 1, anker = Self.anker(b?.ort, g.size, p)
                    Fotobild(bild: p, seite: 2048)
                        .frame(width: g.size.width, height: g.size.height)
                        .scaleEffect(zoom, anchor: anker)
                        .overlay { Gesichterebene(serie: s, bild: p, lupe: false, zoom: zoom, anker: anker) }
                        .contentShape(.rect)
                        .onTapGesture { o in if zoom > 1 { modell.ganzZeigen() } else { versatz = .zero; modell.zoomen(p, Self.bildort(o, g.size, p)) } }
                        .onContinuousHover { h in
                            guard case .active(let o) = h else { return }
                            maus = o
                            guard zoom > 1, anfang == nil else { return }
                            let m = Self.bildort(o, g.size, p), ort = Blick.klemme(CGPoint(x: m.x + versatz.width, y: m.y + versatz.height))
                            versatz = CGSize(width: ort.x - m.x, height: ort.y - m.y)
                            modell.blick = Blick(faktor: zoom, ort: ort, bild: p.id)
                        }
                        .gesture(MagnifyGesture().onChanged { v in
                            let start = anfang ?? zoom; anfang = start
                            var ort = b?.ort ?? CGPoint(x: 0.5, y: 0.5)
                            if start <= 1 { versatz = .zero; ort = Self.bildort(CGPoint(x: v.startAnchor.x * g.size.width, y: v.startAnchor.y * g.size.height), g.size, p) }
                            modell.blick = Blick(faktor: max(1, min(Blick.hoechstens, start * v.magnification)), ort: ort, bild: p.id)
                        }.onEnded { _ in anfang = nil; if (modell.blick?.faktor ?? 1) < 1.1 { modell.ganzZeigen() } })
                        // Beim nächsten Foto bleibt dieselbe Stelle groß, auch wenn die Maus woanders steht
                        .onChange(of: p.id) {
                            anfang = nil; versatz = .zero
                            guard let n = modell.blick(auf: p) else { modell.blick = nil; return }
                            if let o = maus { let m = Self.bildort(o, g.size, p); versatz = CGSize(width: n.ort.x - m.x, height: n.ort.y - m.y) }
                        }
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
        }
    }
    private func pfeil(_ t: String, _ b: String, _ d: Int) -> some View {
        Button(t, systemImage: b) { modell.fokusVerschieben(d) }.labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.extraLarge).buttonBorderShape(.circle).padding(22)
    }
}
