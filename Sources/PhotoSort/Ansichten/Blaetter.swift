import SwiftUI

struct AufrichtenBlatt: View {
    @Environment(Modell.self) private var modell
    @Environment(\.dismiss) private var zu
    @State private var ab: Set<String> = []
    var body: some View {
        let l = modell.liegende, an = l.filter { !ab.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Liegende Fotos aufrichten").font(.title2.bold())
            Text("Hier liegen die Gesichter vermutlich auf der Seite. So sähen die Fotos aufgerichtet aus. Klicke an, was schon richtig war, zum Beispiel ein liegendes Kind.").foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 14) {
                    ForEach(l) { p in
                        let ja = !ab.contains(p.id)
                        Button { if ja { ab.insert(p.id) } else { ab.remove(p.id) } } label: {
                            Fotobild(bild: p, seite: 480).rotationEffect(.degrees(Double(p.liegtUm))).frame(width: 134, height: 134).opacity(ja ? 1 : 0.35)
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ja ? Color.ja : .clear, lineWidth: 3) }.background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12)).contentShape(.rect)
                        }.buttonStyle(.plain).help(p.foto.name).accessibilityLabel(p.foto.name).accessibilityAddTraits(ja ? .isSelected : [])
                    }
                }.padding(6)
            }.frame(minHeight: 160, maxHeight: 440)
            HStack { Spacer(); Button("Abbrechen", role: .cancel) { zu() }.keyboardShortcut(.cancelAction); Button("\(anzahl(an.count, "Foto", "Fotos")) aufrichten") { modell.aufrichten(an.map(\.id)) }.keyboardShortcut(.defaultAction).disabled(an.isEmpty) }
        }.padding(22).frame(width: 720)
    }
}
