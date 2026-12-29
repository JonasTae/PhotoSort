import SwiftUI

/// Wie viele Fotos nebeneinander stehen, hängt vom Fenster ab. Kein Foto wird beschnitten.
/// Hochformat: eine Reihe. Querformat: bis zu zwei Reihen. Weitere Fotos stehen darunter;
/// weil nach Punkten sortiert ist, sind das die schwächeren. Nur beim blinden Entscheiden geht es nach der Zeit.
struct Aufteilung: Equatable {
    var seitlich = false         // Gesichter neben dem Foto statt darunter
    var w = 300.0                // Breite des Fotos
    var gw = 0.0                 // Größe der Gesichter: Höhe unter dem Foto, Breite daneben
    var spalten = 1
    var kartenbreite: Double { w + (seitlich && gw > 0 ? gw + Self.spalt : 0) }

    static let gx = 28.0, gy = 26.0, spalt = 2.0, textUnten = 104.0, textSeite = 72.0

    static func fuer(_ verhaeltnisse: [Double], gesichter: Int, breite W: Double, hoehe H: Double) -> Aufteilung {
        let n = verhaeltnisse.count, a = verhaeltnisse.min() ?? 1.5, nf = Double(gesichter), hoch = a < 1, minW = hoch ? 280.0 : 330.0, reihenMax = hoch ? 1 : 2
        func karte(_ seitlich: Bool, _ w: Double, _ c: Int) -> Aufteilung {
            Aufteilung(seitlich: seitlich, w: w, gw: nf == 0 ? 0 : seitlich ? min(124, max(70, w * 0.24)) : min(130, max(46, w / nf / 1.45)), spalten: c)
        }
        func hoehe(_ m: Aufteilung) -> Double { m.w / a + (m.seitlich ? textSeite : (m.gw > 0 ? m.gw + spalt : 0) + textUnten) }
        let cMax = max(1, min(n, Int((W + gx) / (minW + gx))))
        var best: (Aufteilung, sichtbar: Int)?
        // Zweiter Durchgang für niedrige Fenster: kleinere Fotos, aber vollständig sichtbar
        for mind in [minW, minW * 0.68] where best == nil {
            for seitlich in [false, true] {
                for c in 1...cMax {
                    let reihen = min((n + c - 1) / c, reihenMax)
                    var lo = 0.0, hi = max(0, W)
                    for _ in 0..<22 {
                        let w = (lo + hi) / 2, m = karte(seitlich, w, c)
                        if m.kartenbreite * Double(c) + gx * Double(c - 1) <= W, hoehe(m) * Double(reihen) + gy * Double(reihen - 1) <= H { lo = w } else { hi = w }
                    }
                    let m = karte(seitlich, lo.rounded(.down), c), sichtbar = min(n, c * reihen)
                    if m.w < mind || (seitlich && m.kartenbreite < 440) { continue }
                    if best == nil || sichtbar > best!.sichtbar || (sichtbar == best!.sichtbar && m.w > best!.0.w) { best = (m, sichtbar) }
                }
            }
        }
        if let b = best { return b.0 }
        return karte(false, max(120, min((W - gx * Double(cMax - 1)) / Double(cMax), minW * 1.15).rounded(.down)), cMax)   // sehr kleines Fenster: lieber scrollen
    }
}

struct VergleichAnsicht: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        VStack(spacing: 0) {
            if !modell.serien.isEmpty { Serienleiste().padding(.horizontal, 24).padding(.top, 2).zIndex(2) }
            if modell.durch || modell.serie == nil { FertigSeite() } else if let s = modell.serie { Buehne(serie: s) }
        }
        .background(Color.buehne)
    }
}

/// Jede Serie ein Strich. Fertige sind grün, die offene steht hoch.
struct Serienleiste: View {
    @Environment(Modell.self) private var modell
    @State private var unter: (i: Int, x: Double)?
    var body: some View {
        let s = modell.serien, n = s.count, teile = min(n, 120), hier = modell.durch ? nil : s.firstIndex { $0.id == modell.serie?.id }
        let fertig = s.map(modell.istFertig), frueher = s.map(modell.istFrueher)
        GeometryReader { g in
            Canvas { c, groesse in
                let b = (groesse.width - 3 * Double(teile - 1)) / Double(teile)
                func strich(_ i: Int) -> Int { i * teile / n }
                var zahl = Array(repeating: (n: 0, fertig: 0, frueher: 0), count: teile)
                for i in 0..<n { zahl[strich(i)].n += 1; if frueher[i] { zahl[strich(i)].frueher += 1 } else if fertig[i] { zahl[strich(i)].fertig += 1 } }
                for t in 0..<teile {
                    let hoch = hier.map(strich) == t ? 18.0 : unter.map({ strich($0.i) }) == t ? 12 : 5
                    let r = CGRect(x: Double(t) * (b + 3), y: (groesse.height - hoch) / 2, width: max(1, b), height: hoch)
                    let p = Path(roundedRect: r, cornerRadius: min(2.5, b / 2))
                    c.fill(p, with: .color(.primary.opacity(0.16)))
                    if hier.map(strich) == t { c.fill(p, with: .color(.primary)) } else if zahl[t].frueher == zahl[t].n { c.fill(p, with: .color(.frueher)) }
                    else if zahl[t].fertig > 0 { c.fill(p, with: .color(.ja.opacity(Double(zahl[t].fertig) / Double(zahl[t].n - zahl[t].frueher)))) }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { p in
                if case .active(let o) = p, n > 0 { unter = (i: max(0, min(n - 1, Int(o.x / g.size.width * Double(n)))), x: Double(o.x)) } else { unter = nil }
            }
            .onTapGesture { o in if n > 0 { modell.zeige(s[max(0, min(n - 1, Int(o.x / g.size.width * Double(n))))]) } }
            .overlay(alignment: .topLeading) {
                if let u = unter, s.indices.contains(u.i) {
                    vorschau(s[u.i], fertig[u.i], frueher[u.i] ? L("Früher") : L("Fertig")).fixedSize().alignmentGuide(.leading) { d in -max(0, min(g.size.width - d.width, u.x - d.width / 2)) }.offset(y: 32).allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: Double(n) * 56).frame(height: 28)
        .accessibilityElement().accessibilityLabel("\(fertig.filter { $0 }.count) von \(n) fertig")
    }
    private func vorschau(_ s: Serie, _ fertig: Bool, _ wort: String) -> some View {
        HStack(spacing: 11) {
            Fotobild(bild: s.vorschlag, seite: 400).frame(width: 84, height: 64).clipShape(.rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(s.mehrere ? "\(s.fotos.count) Fotos" : "Einzelfoto").fontWeight(.semibold)
                Text(s.beginn?.formatted(date: .abbreviated, time: .shortened) ?? L("ohne Datum"))
                Text(!fertig ? "Noch offen" : s.mehrere ? "\(wort), \(s.da.filter(modell.behalten).count) behalten" : modell.behalten(s.fotos[0]) ? "\(wort), behalten" : "\(wort), raus")
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(8).padding(.trailing, 8).glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

struct Buehne: View {
    let serie: Serie
    @Environment(Modell.self) private var modell
    var body: some View {
        GeometryReader { geo in
            let nf = serie.fotos.map(\.gezeigteGesichter.count).max() ?? 0, hoehe = max(200, geo.size.height - 84)
            let m = Aufteilung.fuer(serie.fotos.map(\.verhaeltnis), gesichter: nf, breite: geo.size.width - 60, hoehe: hoehe - 28)
            ScrollViewReader { roll in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(m.kartenbreite), spacing: Aufteilung.gx, alignment: .top), count: m.spalten), spacing: Aufteilung.gy) {
                        ForEach(Array(serie.fotos.enumerated()), id: \.element.id) { i, p in Fotokarte(serie: serie, bild: p, stelle: i, m: m, gesichter: nf, beste: beste).id(p.id) }
                    }
                    .padding(.top, 14).padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: hoehe)
                }
                .contentMargins(.bottom, 84, for: .scrollContent)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollPhaseChange { _, p in if p != .idle { modell.ausschnitt = nil } }
                .onChange(of: modell.fokus) { _, f in if modell.tasten, serie.fotos.indices.contains(f) { withAnimation(.snappy) { roll.scrollTo(serie.fotos[f].id) } } }
            }
            .id(serie.id)
            .coordinateSpace(.named("buehne"))
            .overlay { lupe(geo.size) }
        }
        .overlay(alignment: .bottom) { Dock(serie: serie).padding(.bottom, 16) }
        .task(id: serie.id) {
            // Die nächsten Serien schon laden, damit das Blättern sofort geht
            let s = modell.serien; guard let i = s.firstIndex(where: { $0.id == serie.id }) else { return }
            for n in [i + 1, i + 2, i - 1] where s.indices.contains(n) { for p in s[n].fotos.prefix(6) { if Task.isCancelled { return }; _ = await Bildlader.hier.lade(p, 1600) } }
        }
    }
    /// Bester Wert je Merkmal, nur wenn sich die Fotos darin unterscheiden
    private var beste: [Merkmal: Int] {
        guard serie.mehrere else { return [:] }
        return Dictionary(uniqueKeysWithValues: Merkmal.allCases.compactMap { k in
            let v = serie.fotos.compactMap { $0.werte[k].map { Int(($0 * 100).rounded()) } }
            guard v.count > 1, let a = v.max(), let b = v.min(), a > b else { return nil }
            return (k, a)
        })
    }
    /// Gesicht unter der Maus groß, neben der Kachel, damit die anderen erreichbar bleiben
    @ViewBuilder private func lupe(_ g: CGSize) -> some View {
        if let a = modell.ausschnitt {
            let r = a.rahmen, s = min(440, max(200, min(g.height * 0.55, g.width * 0.36)))
            let rechtsFrei = g.width - r.maxX > s + 20, x = rechtsFrei ? r.maxX + 12 + s / 2 : max(s / 2 + 8, r.minX - 12 - s / 2)
            Gesichtsbild(bild: a.bild, gesicht: a.gesicht, kachel: 1).frame(width: s, height: s).clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.karte, lineWidth: 4) }.shadow(color: .black.opacity(0.35), radius: 24, y: 10)
                .position(x: x, y: max(s / 2 + 8, min(g.height - s / 2 - 8, r.midY))).allowsHitTesting(false).transition(.opacity)
        }
    }
}

struct Fotokarte: View {
    let serie: Serie, bild: Bild, stelle: Int, m: Aufteilung, gesichter: Int, beste: [Merkmal: Int]
    @Environment(Modell.self) private var modell
    @State private var drueber = false
    @State private var anfang: Blick?            // vergrößerte Stelle zu Beginn des Aufziehens oder Schiebens
    private var hoehe: Double { (m.w / bild.verhaeltnis).rounded() }
    private var behalten: Bool { modell.behalten(bild) }
    private var jaFarbe: Color { modell.istFrueher(serie) ? .frueher : .ja }

    var body: some View {
        let fokus = modell.tasten && modell.fokus == stelle, rand = bild.geschuetzt ? Color.fest : behalten ? jaFarbe : fokus ? Color.secondary : Color.clear
        VStack(alignment: .leading, spacing: 0) {
            flaeche
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: bild.geschuetzt ? 14 : 16).inset(by: bild.geschuetzt ? -3 : -4.5).stroke(rand, lineWidth: bild.geschuetzt ? 6 : 3) }
                .overlay { if fokus, behalten { RoundedRectangle(cornerRadius: 20).inset(by: -8.5).stroke(rand.opacity(0.35), lineWidth: 4) } }
                .opacity(bild.entfernt && !behalten ? (drueber ? 0.75 : 0.45) : 1)
                .scaleEffect(behalten ? 1 : 0.955)
                .animation(.snappy(duration: 0.22), value: behalten)
                .contentShape(.rect)
                .onTapGesture { modell.fokus = stelle; modell.umschalten(bild) }
                .accessibilityElement(children: .ignore).accessibilityAddTraits([.isButton, behalten ? .isSelected : []])
                .accessibilityLabel(modell.blind ? "Foto \(stelle + 1), \(urteil)" : "Foto \(stelle + 1), \(bild.punkte) Punkte, \(urteil)").accessibilityAction { modell.umschalten(bild) }
                .overlay(alignment: .topLeading) { fragen }
            if m.seitlich { textSeitlich } else { textUnten }
        }
        .frame(width: m.kartenbreite)
        .onHover { drueber = $0 }
        .contextMenu { FotoMenue(modell: modell, serie: serie, bild: bild) }
        .help(bild.foto.beschreibung)
    }

    private var flaeche: some View {
        let g = gesichter == 0 ? [] : bild.gezeigteGesichter
        return Group {
            if m.seitlich {
                HStack(alignment: .top, spacing: Aufteilung.spalt) {
                    foto
                    if gesichter > 0 {
                        let k = min(m.gw / 0.48 / (gesichter == 1 ? 1.25 : 1), max(m.gw / 1.45, (hoehe - Aufteilung.spalt * Double(gesichter - 1)) / Double(gesichter)))
                        VStack(spacing: Aufteilung.spalt) { ForEach(g.indices, id: \.self) { kachel(g[$0], m.gw, k) } }.frame(width: m.gw, alignment: .top).frame(maxHeight: hoehe, alignment: .top).clipped()
                    }
                }
            } else {
                VStack(spacing: Aufteilung.spalt) {
                    foto
                    if gesichter > 0 {
                        if g.isEmpty { Text("Kein Gesicht erkannt").font(.callout).foregroundStyle(.secondary).frame(width: m.w, height: m.gw).background(Color.fein.opacity(0.6)) }
                        else { HStack(spacing: Aufteilung.spalt) { ForEach(g.indices, id: \.self) { kachel(g[$0], (m.w - Aufteilung.spalt * Double(g.count - 1)) / Double(g.count), m.gw) } } }
                    }
                }
            }
        }
    }
    private func kachel(_ f: Gesicht, _ w: Double, _ h: Double) -> some View {
        Gesichtsbild(bild: bild, gesicht: f, kachel: w / h).frame(width: w, height: h).clipped()
            .overlay { GeometryReader { g in Color.clear.contentShape(.rect).onHover { an in
                if an { modell.ausschnitt = (bild, f, g.frame(in: .named("buehne"))) } else if modell.ausschnitt?.gesicht == f { modell.ausschnitt = nil }
            } } }
            .contextMenu { FotoMenue(modell: modell, serie: serie, bild: bild, ort: CGPoint(x: f.x + f.w / 2, y: f.y + f.h / 2)) }
    }
    /// Aufziehen vergrößert alle Fotos der Serie an derselben Stelle, Ziehen verschiebt sie gemeinsam
    private func aufziehen(_ b: Blick?) -> some Gesture {
        MagnifyGesture().onChanged { v in
            let a = anfang ?? b.flatMap { $0.faktor > 1 ? $0 : nil } ?? Blick(faktor: 1, ort: Blick.klemme(CGPoint(x: v.startAnchor.x, y: v.startAnchor.y)), bild: bild.id)
            anfang = a; modell.ausschnitt = nil
            modell.blick = Blick(faktor: max(1, min(Blick.hoechstens, a.faktor * v.magnification)), ort: a.ort, bild: bild.id)
        }.onEnded { _ in anfang = nil; if (modell.blick?.faktor ?? 1) < 1.1 { modell.ganzZeigen() } }
    }
    private func schieben(_ b: Blick?) -> some Gesture {
        DragGesture(minimumDistance: 5).onChanged { v in
            guard let a = anfang ?? b, a.faktor > 1 else { return }
            anfang = a
            modell.blick = Blick(faktor: a.faktor, ort: Blick.klemme(CGPoint(x: a.ort.x - v.translation.width / (m.w * (a.faktor - 1)), y: a.ort.y - v.translation.height / (hoehe * (a.faktor - 1)))), bild: bild.id)
        }.onEnded { _ in anfang = nil }
    }
    private var foto: some View {
        // Unter der Großansicht muss sich nichts mitbewegen
        let b = modell.gross ? nil : modell.blick(auf: bild), zoom = b?.faktor ?? 1, anker = b.map { UnitPoint(x: $0.ort.x, y: $0.ort.y) } ?? .center, gemeinsam = modell.einst.seite.ansicht.gemeinsam
        return Fotobild(bild: bild).frame(width: m.w, height: hoehe)
            .scaleEffect(zoom, anchor: anker).clipped()
            .overlay { Gesichterebene(serie: serie, bild: bild, lupe: zoom <= 1, zoom: zoom, anker: anker) }
            .contentShape(.rect)
            .simultaneousGesture(aufziehen(b), including: gemeinsam ? .all : .subviews)
            .gesture(schieben(b), including: gemeinsam && zoom > 1 ? .all : .subviews)
            .overlay(alignment: .topTrailing) { marke.padding(10) }
            .overlay(alignment: .topLeading) { HStack(spacing: 6) {
                if modell.istNeu(bild), !serie.fotos.allSatisfy(modell.istNeu) { Schild(text: L("Neu")) }
                if bild.id == serie.bestes, serie.mehrere, !bild.geschuetzt { Schild(text: L("Vorschlag")) }
                if bild.entfernt { Schild(text: behalten ? L("Kommt zurück") : L("Entfernt")) }
            }.padding(10) }
    }
    /// Eigene Elemente über dem Foto, damit auch VoiceOver sie erreicht
    private var fragen: some View {
        VStack(alignment: .leading, spacing: 8) {
            if modell.augenZu(bild) { frage(L("Augen zu? Prüfen"), "eye") { modell.augenPruefen(bild) }.help("Zeigt die Gesichter der anderen Fotos dieser Serie zur Auswahl, die besten zuerst") }
            if bild.liegtUm != 0, !bild.entfernt { frage(L("Liegt das Foto? Aufrichten"), "rotate.right") { modell.drehen(bild, bild.liegtUm) } }
            if let k = kopieText { Schild(text: k).allowsHitTesting(false) }
        }.padding(behalten ? 10 : 18).frame(width: m.w, height: hoehe, alignment: .bottomLeading)
    }
    private func frage(_ t: String, _ symbol: String, _ tun: @escaping () -> Void) -> some View {
        Button { modell.fokus = stelle; tun() } label: {
            Label(t, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 6).background(.black.opacity(0.66), in: .capsule).overlay { Capsule().strokeBorder(.white.opacity(0.55)) }.contentShape(.capsule)
        }.buttonStyle(.plain)
    }
    private var marke: some View {
        Image(systemName: bild.geschuetzt ? "lock.fill" : bild.entfernt && !behalten ? "plus" : "checkmark").font(.system(size: 13, weight: .bold))
            .foregroundStyle(bild.geschuetzt ? Color(red: 0.23, green: 0.11, blue: 0.01) : behalten ? (modell.istFrueher(serie) ? Color.aufFrueher : .aufJa) : bild.entfernt ? .white : .clear).frame(width: 30, height: 30)
            .background(bild.geschuetzt ? Color.fest : behalten ? jaFarbe : .black.opacity(0.28), in: .circle).overlay { if !bild.geschuetzt { Circle().strokeBorder(.white.opacity(0.92), lineWidth: 2) } }
    }
    private var kopieText: String? {
        if let k = bild.kopie, let o = modell.bild(k.von) { return L("\(k.kleiner ? L("Kleinere Kopie") : L("Doppelt, gleiche Größe")): \(bild.foto.groesse). Original: \(o.foto.groesse)") }
        let n = serie.fotos.filter { $0.kopie?.von == bild.id }.count
        return n == 0 ? nil : L("Größte Version: \(bild.foto.groesse). Dazu \(anzahl(n, "Kopie", "Kopien"))")
    }

    private var urteil: String { bild.geschuetzt ? L("Bleibt immer") : bild.entfernt ? (behalten ? L("Kommt zurück") : L("Entfernt")) : behalten ? L("Behalten") : L("Raus") }
    private var kopf: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !modell.blind { Text("\(bild.punkte)").font(.system(size: 23, weight: .bold)).monospacedDigit().help("Punkte von 0 bis 100") }
            Text(urteil).font(.system(size: 14, weight: .semibold)).foregroundStyle(bild.geschuetzt ? Color.festText : behalten ? jaFarbe : .secondary)
        }
    }
    private var werte: some View {
        HStack(alignment: .top, spacing: 15) {
            ForEach(Merkmal.allCases.filter { bild.werte[$0] != nil }, id: \.self) { k in
                let v = Int((bild.werte[k]! * 100).rounded()), top = beste[k] == v
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(v)").font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
                    Text(k.name).font(.system(size: 11)).opacity(top ? 1 : 0.75)
                }.foregroundStyle(top ? Color.bester : .primary).fixedSize()
            }
        }
    }
    private var knoepfe: some View {
        HStack(spacing: 2) {
            if serie.mehrere, !bild.geschuetzt, !bild.entfernt { Button("Nur dieses") { modell.fokus = stelle; modell.nurDieses(serie, bild) }.fixedSize() }
            Button("Nach rechts drehen", systemImage: "rotate.right") { modell.fokus = stelle; modell.drehen(bild, 90) }.labelStyle(.iconOnly).help("Nach rechts drehen")
            Button("Groß anzeigen", systemImage: "arrow.up.left.and.arrow.down.right") { modell.fokus = stelle; modell.grossAuf() }.labelStyle(.iconOnly).help("Groß anzeigen")
        }.buttonStyle(.accessoryBar).foregroundStyle(.secondary).opacity(drueber || modell.fokus == stelle ? 1 : 0.65)
    }
    private var textUnten: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { kopf; Spacer(minLength: 6); knoepfe }.frame(height: 28)
            if !modell.blind { werte }
            Text(bild.foto.beschreibung).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }.padding(.top, 13).padding(.horizontal, 2).frame(height: Aufteilung.textUnten, alignment: .top)
    }
    private var textSeitlich: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 16) { kopf; Spacer(minLength: 0); knoepfe }.frame(height: 28)
            if !modell.blind { HStack(spacing: 13) {
                ForEach(Merkmal.allCases.filter { bild.werte[$0] != nil }, id: \.self) { k in
                    let v = Int((bild.werte[k]! * 100).rounded()), top = beste[k] == v
                    HStack(spacing: 4) { Text("\(v)").fontWeight(.semibold).monospacedDigit(); Text(k.name).opacity(top ? 1 : 0.75) }.font(.system(size: 12)).foregroundStyle(top ? Color.bester : .primary).fixedSize()
                }
            } }
        }.padding(.top, 12).padding(.horizontal, 2).frame(height: Aufteilung.textSeite, alignment: .topLeading)
    }
}

struct Schild: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 6).background(.black.opacity(0.66), in: .rect(cornerRadius: 13)) }
}

struct Dock: View {
    let serie: Serie
    @Environment(Modell.self) private var modell
    private func stand(da: Int, weg: Int, bleiben: Int, fertig: Bool) -> String {
        var t = [serie.beginn?.formatted(date: .abbreviated, time: .shortened) ?? L("ohne Datum")]
        if serie.mehrere, da > 0 { t.append(L("\(bleiben) von \(da) behalten")) }
        if serie.mehrere, weg > 0 { t.append(L("\(weg) entfernt")) }
        if modell.istFrueher(serie) { t.append(L("früher entschieden")) } else if fertig { t.append(L("fertig")) }
        return t.joined(separator: ", ")
    }
    var body: some View {
        let s = modell.serien, i = s.firstIndex { $0.id == serie.id } ?? 0, da = serie.da.count, weg = serie.fotos.count - da, bleiben = serie.da.filter(modell.behalten).count, fertig = modell.istFertig(serie)
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Button("Vorherige Serie", systemImage: "chevron.left") { modell.blaettern(-1) }.disabled(i == 0)
                    Button("Nächste Serie", systemImage: "chevron.right") { modell.blaettern(1) }.disabled(i >= s.count - 1).help("Nächste Serie, ohne zu bestätigen")
                }.labelStyle(.iconOnly).buttonStyle(.accessoryBar).padding(.horizontal, 7).frame(height: 40).glassEffect()
                HStack(spacing: 14) {
                    if serie.mehrere, da > 0, bleiben == 0 {
                        Label("Aus dieser Serie bleibt kein Foto", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warnung).fontWeight(.semibold)
                    } else {
                        HStack(spacing: 7) {
                            Text("\(serie.mehrere ? L("Serie") : L("Einzelfoto")) \(i + 1) von \(s.count)").fontWeight(.semibold)
                            Text(stand(da: da, weg: weg, bleiben: bleiben, fertig: fertig)).foregroundStyle(.secondary)
                        }.lineLimit(1)
                    }
                    if serie.mehrere {
                        HStack(spacing: 2) {
                            if fertig, da > 0 { Button("Wieder öffnen") { modell.wiederOeffnen(serie) } }
                            if !modell.blind { Button("Vorschlag") { modell.vorschlagen(serie) }.help("Den Vorschlag wiederherstellen") }
                            Button("Alle behalten") { modell.alleBehalten(serie) }
                        }.buttonStyle(.accessoryBar).fixedSize()
                    }
                }.padding(.leading, 18).padding(.trailing, serie.mehrere ? 9 : 18).frame(height: 40).glassEffect()
                Button { modell.fertigWeiter() } label: { Text("Fertig, weiter").fontWeight(.semibold).padding(.horizontal, 8).frame(height: 28) }.buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(.ja).fixedSize()
            }
        }.font(.system(size: 13)).monospacedDigit().padding(.horizontal, 20)
    }
}

struct FertigSeite: View {
    @Environment(Modell.self) private var modell
    var body: some View {
        let s = modell.serien, raus = modell.raus.count, alle = modell.bilder.count, best = s.compactMap { $0.fotos.first(where: modell.behalten) }
        let bilder = best.count >= 3 ? [best[0], best[best.count / 2], best[best.count - 1]] : Array(best.prefix(1))
        let nichtsNeues = modell.hatFruehere && modell.durchgang.isEmpty, einzelne = modell.mitEinzelnen ? 0 : modell.alleSerien.filter { !$0.mehrere && modell.istNeu($0.fotos[0]) }.count
        VStack(spacing: 14) {
            if !bilder.isEmpty {
                ZStack {
                    ForEach(bilder.indices, id: \.self) { i in
                        let d = bilder.count == 1 ? 0.0 : Double(i - 1)
                        Fotobild(bild: bilder[i], seite: 800).clipShape(.rect(cornerRadius: 8)).padding(6).background(Color.karte, in: .rect(cornerRadius: 13)).shadow(color: .black.opacity(0.22), radius: 14, y: 7)
                            .frame(maxWidth: 230, maxHeight: 210).rotationEffect(.degrees(d * 9)).offset(x: d * 125, y: abs(d) * 14).zIndex(d == 0 ? 1 : 0)
                    }
                }.frame(height: 250).padding(.bottom, 12)
            }
            Text(s.isEmpty ? "Nichts zu vergleichen" : nichtsNeues ? "Nichts Neues zu vergleichen" : "Alles durchgesehen").font(.largeTitle.bold())
            Text(s.isEmpty ? "In „\(modell.album?.name ?? "")“ gibt es keine ähnlichen Fotos." : raus == 0 ? "Alle \(alle) Fotos bleiben \(modell.imBehaelter)."
                 : !modell.darfAendern ? "Aus diesem Album lässt sich nichts entfernen, du kannst hier nur vergleichen."
                 : modell.aktion == .kopieren ? "\(anzahl(alle - raus, "Foto bleibt", "Fotos bleiben")), \(raus) aussortiert. Du kannst jetzt die behaltenen auf deinen Mac kopieren, auf dem Gerät ändert sich nichts."
                 : "\(anzahl(raus, "Foto kommt", "Fotos kommen")) raus, \(alle - raus) bleiben \(modell.imBehaelter). \(modell.info.wo) ändert sich erst etwas, wenn du es anwendest.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            if einzelne > 0 { Text(einzelne == 1 ? "Ein neues Foto ist dazugekommen. Es hat keine ähnlichen und bleibt." : "\(einzelne) neue Fotos sind dazugekommen. Sie haben keine ähnlichen und bleiben.").foregroundStyle(.secondary).multilineTextAlignment(.center) }
            HStack(spacing: 10) {
                if !modell.zurueck.isEmpty, modell.darfAendern { Button("Zurückholen (\(modell.zurueck.count))") { modell.hinzufuegen() }.buttonStyle(.glassProminent).tint(.frueher) }
                if raus > 0, modell.darfAendern { Button("\(modell.anwendenName) (\(raus))") { modell.anwenden() }.buttonStyle(.glassProminent).tint(.ja) }
                if !s.isEmpty { Button("Serien ansehen") { modell.ort = .uebersicht }.buttonStyle(.glass) }
                Button("Anderes Album öffnen") { modell.ort = .quelle(modell.album?.quelle ?? .apple) }.buttonStyle(.glass)
            }.controlSize(.large).padding(.top, 8)
            if raus > 0, modell.darfAendern, let p = modell.platzText { Text(p).font(.callout).multilineTextAlignment(.center).frame(maxWidth: 460) }
            if raus > 0, modell.darfAendern { AktionHinweis().frame(maxWidth: 460).padding(.top, 4) }
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Sagt, was der Knopf tut, und wo sich das ändern lässt
struct AktionHinweis: View {
    @Environment(Modell.self) private var modell
    @Environment(\.openSettings) private var einstellungen
    var body: some View {
        VStack(spacing: 6) {
            Text([modell.aktionText, modell.info.vorher].filter { !$0.isEmpty }.joined(separator: " ")).multilineTextAlignment(.center)
            Button("In den Einstellungen ändern") { modell.reiter = .aussortieren; einstellungen() }.buttonStyle(.link)
        }.font(.callout).foregroundStyle(.secondary)
    }
}
