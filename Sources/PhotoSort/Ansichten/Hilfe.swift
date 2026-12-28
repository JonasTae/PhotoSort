import SwiftUI

/// Zeigt die mitgelieferte Anleitung aus docs/, damit es nur einen Hilfetext gibt
struct HilfeAnsicht: View {
    struct Kapitel: Identifiable, Hashable { var id: String; var absaetze: [Absatz] }
    struct Absatz: Hashable { enum Art { case text, punkt }; var art: Art; var text: String }

    private static let ohne: Set = ["Installieren", "Für Entwickler", "Installing", "For developers"]
    static let kapitel: [Kapitel] = {
        guard let u = Bundle.main.url(forResource: "manual", withExtension: "md"), let s = try? String(contentsOf: u, encoding: .utf8) else { return [] }
        return lies(s)
    }()
    /// Kann genau das, was in der Anleitung vorkommt: Überschriften, Absätze und Listen
    static func lies(_ s: String) -> [Kapitel] {
        var r = [Kapitel(id: L("Überblick"), absaetze: [])], frei = true, code = false
        for zeile in s.components(separatedBy: "\n") {
            let z = zeile.trimmingCharacters(in: .whitespaces)
            if z.hasPrefix("```") { code.toggle(); frei = true; continue }
            if code || z.hasPrefix("# ") || z.hasPrefix("[") { continue }       // oben steht der Link zur anderen Sprache
            if z.isEmpty { frei = true; continue }
            if z.hasPrefix("## ") { r.append(Kapitel(id: String(z.dropFirst(3)), absaetze: [])); frei = true; continue }
            if z.hasPrefix("- ") { r[r.count - 1].absaetze.append(Absatz(art: .punkt, text: String(z.dropFirst(2)))) }
            else if frei { r[r.count - 1].absaetze.append(Absatz(art: .text, text: z)) }
            else { r[r.count - 1].absaetze[r[r.count - 1].absaetze.count - 1].text += " " + z }
            frei = false
        }
        return r.filter { !ohne.contains($0.id) && !$0.absaetze.isEmpty }
    }

    @State private var wahl: String? = kapitel.first?.id
    var body: some View {
        NavigationSplitView {
            List(Self.kapitel, selection: $wahl) { Text($0.id).tag($0.id) }.navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
        } detail: {
            if let k = Self.kapitel.first(where: { $0.id == wahl }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        Text(k.id).font(.title.bold()).padding(.bottom, 4)
                        ForEach(k.absaetze, id: \.self) { a in
                            HStack(alignment: .firstTextBaseline, spacing: 9) { if a.art == .punkt { Text("•").foregroundStyle(.secondary) }; Text((try? AttributedString(markdown: a.text)) ?? AttributedString(a.text)) }
                        }
                    }.lineSpacing(3).textSelection(.enabled).frame(maxWidth: 580, alignment: .leading).padding(28).frame(maxWidth: .infinity)
                }.id(k.id)
            } else { ContentUnavailableView("Die Hilfe fehlt", systemImage: "questionmark.circle", description: Text("Sie wird beim Bauen der App mitgeliefert.")) }
        }
    }
}
