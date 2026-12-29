import AppKit
import SwiftUI

/// Liegt über einem Foto: Fährt die Maus darüber, sind die Gesichter umrandet, das unter der Maus kräftig.
/// Auf Wunsch (Einstellungen, Bewertung) tragen die Gesichter immer einen feinen Rand von Grün bis Rot.
/// Ein Rechtsklick öffnet das Menü für genau diese Stelle.
struct Gesichterebene: View {
    let serie: Serie, bild: Bild
    var lupe = true                              // das Gesicht unter der Maus zusätzlich groß neben dem Foto
    var zoom = 1.0, anker = UnitPoint.center
    @Environment(Modell.self) private var modell
    @State private var an: Gesicht?
    @State private var drueber = false

    /// Wo das Foto in der Fläche liegt: ganz zu sehen, dann um den Anker vergrößert
    static func lage(_ g: CGSize, _ verhaeltnis: Double, _ zoom: Double, _ anker: UnitPoint) -> CGRect {
        let b = min(g.width, g.height * verhaeltnis), h = b / verhaeltnis, ax = anker.x * g.width, ay = anker.y * g.height
        return CGRect(x: ax + ((g.width - b) / 2 - ax) * zoom, y: ay + ((g.height - h) / 2 - ay) * zoom, width: b * zoom, height: h * zoom)
    }
    var body: some View { GeometryReader { geo in ebene(geo) } }

    private func zeige(_ g: Gesicht?, _ rahmen: CGRect = .zero) {
        guard g != an else { return }
        an = g
        if lupe { modell.ausschnitt = g.map { (bild, $0, rahmen) } }
    }
    private func ebene(_ geo: GeometryProxy) -> some View {
        let l = Self.lage(geo.size, bild.verhaeltnis, zoom, anker)
        func ort(_ p: CGPoint) -> CGPoint? { l.contains(p) ? CGPoint(x: (p.x - l.minX) / l.width, y: (p.y - l.minY) / l.height) : nil }
        return ZStack {
            if modell.gesichterMoeglich, drueber || farbig {
                // Ohne Maus nur die Hauptpersonen, damit Leute im Hintergrund das Bild nicht unruhig machen
                let alle = drueber ? bild.alleGesichter : bild.hauptgesichter
                ForEach(alle.indices, id: \.self) { i in rahmen(alle[i], l) }
            }
        }
        .frame(width: geo.size.width, height: geo.size.height).contentShape(.rect)
        .onContinuousHover { h in
            switch h {
            case .active(let p): drueber = true; zeige(modell.gesichterMoeglich ? ort(p).flatMap(bild.gesicht) : nil, geo.frame(in: .named("buehne")))
            case .ended: drueber = false; zeige(nil)
            }
        }
        .background { Rechtsklick(aktiv: { lupe ? !modell.gross : true }) { p in
            zeige(nil)
            return NSHostingMenu(rootView: FotoMenue(modell: modell, serie: serie, bild: bild, ort: ort(p)))
        } }
    }
    /// Die Farben sind Bewertungen, beim blinden Entscheiden bleiben sie weg
    private var farbig: Bool { modell.einst.seite.ansicht.gesichterfarben && !modell.blind }
    private func rahmen(_ f: Gesicht, _ l: CGRect) -> some View {
        let hier = f == an, w = f.w * l.width, h = f.h * l.height
        // Von Hand gezeigte Gesichter sind nicht gemessen, es sei denn, PhotoSort hat dasselbe auch selbst gefunden
        let farbe = farbig ? (Serien.gesichtswert(f) ?? bild.gesichter.first { $0.trifft(f) }.flatMap(Serien.gesichtswert)).map(Color.gesicht) : nil
        return RoundedRectangle(cornerRadius: min(w, h) * 0.16).strokeBorder((farbe ?? .white).opacity(hier ? 1 : farbe == nil ? 0.6 : 0.75), lineWidth: hier ? 3 : farbe == nil ? 1.5 : 2).shadow(color: .black.opacity(farbe == nil || hier ? 0.7 : 0.35), radius: 1.5)
            .frame(width: w, height: h).position(x: l.minX + (f.x + f.w / 2) * l.width, y: l.minY + (f.y + f.h / 2) * l.height)
    }
}

/// Fängt den Rechtsklick (auch ⌃-Klick) über seiner Fläche ab, weil SwiftUI bei Kontextmenüs die Stelle nicht verrät.
/// Die Fläche selbst liegt hinter dem Foto und nimmt keine anderen Klicks an.
struct Rechtsklick: NSViewRepresentable {
    let aktiv: () -> Bool, menue: (CGPoint) -> NSMenu
    func makeNSView(context: Context) -> Flaeche { Flaeche() }
    func updateNSView(_ v: Flaeche, context: Context) { v.aktiv = aktiv; v.menue = menue }
    static func dismantleNSView(_ v: Flaeche, coordinator: ()) { v.loslassen() }

    @MainActor final class Flaeche: NSView {
        var aktiv: () -> Bool = { true }, menue: (CGPoint) -> NSMenu = { _ in NSMenu() }
        private var waechter: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); loslassen()
            guard window != nil else { return }
            waechter = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, let p = self.stelle(e) else { return e }
                    // Erst zurückkehren, dann öffnen: Das Menü hält sonst die Ereignisse an
                    DispatchQueue.main.async { self.menue(p).popUp(positioning: nil, at: p, in: self) }
                    return nil
                }
            }
        }
        func loslassen() { if let w = waechter { NSEvent.removeMonitor(w); waechter = nil } }
        /// Die Klickstelle in dieser Fläche, wenn der Klick ihr gilt
        func stelle(_ e: NSEvent) -> CGPoint? {
            guard e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control), let f = window, e.window === f, f.attachedSheet == nil, aktiv() else { return nil }
            let p = convert(e.locationInWindow, from: nil)
            return bounds.intersection(visibleRect).contains(p) ? p : nil
        }
    }
}
