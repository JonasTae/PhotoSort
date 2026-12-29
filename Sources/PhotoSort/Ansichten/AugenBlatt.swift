import Kombinieren
import SwiftUI

/// Andere Gesichter für ein Foto oder für ein einzelnes Gesicht darauf: alle Fassungen nach Rang, wie es aussähe, und woher das Gesicht käme
struct AugenBlatt: View {
    let pruefung: Augenpruefung
    @Environment(Modell.self) private var modell
    @Environment(\.dismiss) private var zu
    @State private var person: Int?
    var body: some View {
        @Bindable var a = pruefung
        let neu = modell.info.neu, sichern = a.geht && neu != nil && modell.darfAendern
        VStack(alignment: .leading, spacing: 12) {
            Text(a.titel).font(.title2.bold())
            Text(a.text).fixedSize(horizontal: false, vertical: true)
            // Links das ganze Foto, rechts groß das Gesicht, um das es gerade geht. Beide schalten zusammen um, ohne Bewegung, damit man den Unterschied sieht.
            ZStack {
                if let b = a.gezeigt {
                    HStack(spacing: 14) {
                        ganzes(b, an.map(a.fokus)).frame(maxWidth: .infinity)
                        if let p = an, let c = b.cropping(to: a.fokus(p)) { Image(decorative: c, scale: 1).resizable().interpolation(.high).scaledToFit().clipShape(.rect(cornerRadius: 10)).accessibilityLabel(a.wer(p) + (a.vorher ? L(" vorher") : L(" nachher"))) }
                    }
                } else { Fotobild(bild: a.bild).aspectRatio(a.bild.verhaeltnis, contentMode: .fit).clipShape(.rect(cornerRadius: 10)).opacity(a.rechnet ? 0.5 : 1) }
                if a.rechnet { ProgressView() }
            }.frame(maxWidth: .infinity).frame(height: a.tauschbar.count > 1 ? 330 : 380)
            if a.geht {
                HStack(spacing: 24) {
                    Picker("Ansicht", selection: $a.vorher) { Text("Vorher").tag(true); Text("Nachher").tag(false) }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Mit der Leertaste umschalten")
                    // Steht für die Person, um die es gerade geht
                    if let p = an, let t = a.teil(p) {
                        Picker("Einsetzen", selection: Binding { t } set: { a.nimm(p, teil: $0) }) { Text("Ganzes Gesicht").tag(Teil.gesicht); Text("Nur Augen").tag(Teil.augen) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(a.rechnet).help("Nur Augen lässt Mund und Kinn, wie sie auf diesem Foto sind")
                    }
                }.frame(maxWidth: .infinity)
            }
            if let m = a.montage, let p = an {
                if a.tauschbar.count > 1 { ScrollView(.horizontal) { personen(m, p) }.scrollBounceBehavior(.basedOnSize) }
                ScrollView(.horizontal) { reihe(p, m) }.scrollBounceBehavior(.basedOnSize).id(p.id)
            }
            if a.geht { Text(neu.map { "\($0) Die Originale bleiben unverändert." } ?? "Bei \(modell.info.name) kann PhotoSort das neue Foto noch nicht sichern.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(a.geht ? "Abbrechen" : "Schließen", role: .cancel) { zu() }.keyboardShortcut(.cancelAction)
                if a.geht { Button("Als neues Foto sichern") { modell.augenSichern(a) }.keyboardShortcut(.defaultAction).disabled(!sichern || a.rechnet) }
            }.padding(.top, 4)
        }.padding(22).frame(width: 960).onDisappear { a.abbrechen() }
    }
    /// Um wen es gerade geht: zuerst die Person mit geschlossenen Augen, sonst die ganz links
    private var an: Person? { let t = pruefung.tauschbar; return t.first { $0.id == person } ?? t.first(where: \.zu) ?? t.first }
    /// Das ganze Foto. Ein feiner Rahmen zeigt, was rechts groß zu sehen ist.
    private func ganzes(_ b: CGImage, _ fokus: CGRect?) -> some View {
        Image(decorative: b, scale: 1).resizable().interpolation(.high).scaledToFit()
            .overlay { GeometryReader { g in if let f = fokus {
                let k = g.size.width / Double(b.width)
                RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.7), lineWidth: 1.5).shadow(color: .black.opacity(0.5), radius: 1.5).frame(width: f.width * k, height: f.height * k).position(x: f.midX * k, y: f.midY * k)
            } } }
            .overlay(alignment: .topLeading) { if pruefung.geht { Schild(text: pruefung.vorher ? L("Vorher") : L("Nachher")).padding(10) } }
            .clipShape(.rect(cornerRadius: 10))
    }
    /// Bei mehreren Personen erst die Person, dann ihr Gesicht
    private func personen(_ m: Montage, _ an: Person) -> some View {
        HStack(spacing: 8) { ForEach(pruefung.tauschbar) { p in
            let k = p.kandidaten.first { $0.foto == p.gewaehlt }
            Button { person = p.id } label: {
                ausschnitt(k.map { m.bilder[$0.foto] } ?? m.bilder[0], k?.gesicht ?? p.gesicht, 46).clipShape(.circle).overlay { Circle().inset(by: -3).stroke(p.id == an.id ? Color.accentColor : .clear, lineWidth: 3) }.contentShape(.circle)
            }.buttonStyle(.plain).help(pruefung.wer(p)).accessibilityLabel(pruefung.wer(p) + (k == nil ? "" : L(", getauscht"))).accessibilityAddTraits(p.id == an.id ? .isSelected : [])
        } }.padding(4)
    }
    /// Alle Fassungen eines Gesichts, die besten zuerst. Jede lässt sich wählen.
    private func reihe(_ p: Person, _ m: Montage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            kachel(m.bilder[0], p.gesicht, p.gewaehlt == nil, L("Bleibt so"), pruefung.ausdruck(0, p.gesicht, p.offen)) { pruefung.nimm(p, nil) }
            ForEach(Array(p.kandidaten.enumerated()), id: \.element.id) { i, k in
                kachel(m.bilder[k.foto], k.gesicht, p.gewaehlt == k.foto, "\(i + 1). \(pruefung.namen[k.foto])", pruefung.hinweis(k)) { pruefung.nimm(p, k.foto) }.help(k.warum ?? "")
            }
        }.padding(4)
    }
    @ViewBuilder private func ausschnitt(_ b: CGImage, _ r: CGRect, _ g: Double) -> some View {
        if let c = b.cropping(to: r.insetBy(dx: -r.width * 0.18, dy: -r.height * 0.18)) { Image(decorative: c, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: g, height: g) }
    }
    private func kachel(_ b: CGImage, _ r: CGRect, _ an: Bool, _ name: String, _ text: String, _ tun: @escaping () -> Void) -> some View {
        Button(action: tun) {
            VStack(alignment: .leading, spacing: 3) {
                ausschnitt(b, r, 96).clipShape(.rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 10).inset(by: -3).stroke(an ? Color.ja : .clear, lineWidth: 3) }
                Text(name).font(.callout).fontWeight(an ? .semibold : .regular).lineLimit(1).padding(.top, 3)
                Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.frame(width: 100, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel("\(name), \(text)").accessibilityAddTraits(an ? .isSelected : [])
    }
}
