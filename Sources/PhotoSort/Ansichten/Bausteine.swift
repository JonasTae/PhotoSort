import SwiftUI

// Farben: neutrales Grau, damit nichts die Farben der Fotos verfälscht.
// Grün = behalten, Blau = bester Wert der Serie, Hellorange = geschützt.
extension Color {
    private static func je(_ hell: UInt32, _ dunkel: UInt32) -> Color {
        func f(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? f(dunkel) : f(hell) })
    }
    /// Rand um ein Gesicht: rot (0) über gelb (um 0,55) bis grün (ab 0,85), etwas gedämpft
    static func gesicht(_ wert: Double) -> Color {
        let v = max(0, min(0.85, wert))
        return Color(hue: v < 0.55 ? 0.005 + 0.135 * v / 0.55 : 0.14 + 0.24 * (v - 0.55) / 0.3, saturation: 0.72, brightness: 0.92)
    }
    static let buehne = je(0xF2F2F0, 0x161616)
    static let karte = je(0xFFFFFF, 0x232323)
    static let fein = je(0xE4E4E1, 0x2E2E2D)
    static let ja = je(0x12804A, 0x4CCF89)
    static let aufJa = je(0xFFFFFF, 0x04291A)
    static let frueher = je(0x7A3FC4, 0xB794F6)          // in einem früheren Durchgang entschieden
    static let aufFrueher = je(0xFFFFFF, 0x1E0B3A)
    static let bester = je(0x1B5CCC, 0x8AB6FF)
    static let fest = Color(red: 1, green: 0.698, blue: 0.42)
    static let festText = je(0x8F4500, 0xFFB26B)
    static let warnung = je(0xBB3126, 0xFF8D83)
}

/// Lädt Vorschaubilder verkleinert im Hintergrund und merkt sie sich
final class Bildlader: @unchecked Sendable {
    static let hier = Bildlader()
    private let merker = NSCache<NSString, CGImage>()
    private let reihe: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 6; q.qualityOfService = .userInitiated; return q }()
    init() { merker.totalCostLimit = 700 << 20 }

    static func name(_ b: Bild, _ seite: Int) -> String { "\(b.datei.path)|\(b.stand.timeIntervalSince1970)|\(seite)" }
    func sofort(_ n: String) -> CGImage? { merker.object(forKey: n as NSString) }
    func lade(_ n: String, _ f: @escaping @Sendable () -> CGImage?) async -> CGImage? {
        if let b = sofort(n) { return b }
        return await withCheckedContinuation { k in
            reihe.addOperation {
                let b = self.sofort(n) ?? autoreleasepool { f() }
                if let b { self.merker.setObject(b, forKey: n as NSString, cost: b.bytesPerRow * b.height) }
                k.resume(returning: b)
            }
        }
    }
    func lade(_ b: Bild, _ seite: Int) async -> CGImage? { let u = b.datei; return await lade(Self.name(b, seite)) { Bilddatei.klein(u, seite) } }
}

/// Ein Foto, immer vollständig. Schon geladene erscheinen sofort, ohne zu flackern.
struct Fotobild: View {
    let bild: Bild
    var seite = 1600
    @State private var geladen: (name: String, bild: CGImage?)?
    var body: some View {
        let name = Bildlader.name(bild, seite)
        Group {
            if let c = geladen?.name == name ? geladen?.bild : Bildlader.hier.sofort(name) {
                Image(decorative: c, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else if geladen?.name == name {
                ZStack { Color.fein; Label("Foto nicht lesbar", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary) }.aspectRatio(bild.verhaeltnis, contentMode: .fit)
            } else { Color.fein.aspectRatio(bild.verhaeltnis, contentMode: .fit) }
        }
        .task(id: name) { let b = await Bildlader.hier.lade(bild, seite); if !Task.isCancelled { geladen = (name, b) } }
    }
}

/// Ausschnitt um ein Gesicht mit Rand, passend zum Seitenverhältnis der Kachel
struct Gesichtsbild: View {
    let bild: Bild, gesicht: Gesicht, kachel: Double
    @State private var ganz: (name: String, bild: CGImage?)?
    static func ausschnitt(_ b: Bild, _ f: Gesicht, _ kachel: Double) -> CGRect {
        let W = Double(max(1, b.breite)), H = Double(max(1, b.hoehe)), s = max(f.w * W, f.h * H) * 1.5
        var w = (kachel >= 1 ? s * kachel : s) / W, h = (kachel >= 1 ? s : s / kachel) / H
        w = min(1, w); h = min(1, h)      // reicht das Foto nicht aus, bleibt die Kachel seitlich leer statt das Gesicht zu beschneiden
        return CGRect(x: max(0, min(1 - w, f.x + f.w / 2 - w / 2)), y: max(0, min(1 - h, f.y + f.h / 2 - h / 2)), width: w, height: h)
    }
    var body: some View {
        let name = Bildlader.name(bild, 1600), c = ganz?.name == name ? ganz?.bild : Bildlader.hier.sofort(name)
        ZStack {
            Color.fein
            if let c {
                let r = Self.ausschnitt(bild, gesicht, kachel)
                if let k = c.cropping(to: CGRect(x: r.minX * Double(c.width), y: r.minY * Double(c.height), width: r.width * Double(c.width), height: r.height * Double(c.height)).integral) {
                    Image(decorative: k, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                }
            }
        }
        .task(id: name) { let b = await Bildlader.hier.lade(bild, 1600); if !Task.isCancelled { ganz = (name, b) } }
    }
}

/// Titelbild eines Albums, direkt aus der Quelle
struct Titelbild: View {
    let album: AlbumInfo
    @Environment(Modell.self) private var modell
    @State private var bild: CGImage?
    private var name: String { "titel|\(album.id)|\(album.titelbild ?? "")" }
    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary.opacity(0.6))
            if let b = bild ?? Bildlader.hier.sofort(name) { Color.clear.overlay { Image(decorative: b, scale: 1).resizable().interpolation(.high).scaledToFill() }.clipped() }
            else { Image(systemName: Zeitraum(album.id) != nil ? "calendar" : album.quelle.info.ordner ? "folder" : "photo.on.rectangle").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary) }
        }
        .task(id: name) {
            guard album.titelbild != nil, modell.zustand[album.quelle] == .verbunden, let q = modell.quelle(album.quelle) else { return }
            let a = album; bild = await Bildlader.hier.lade(name) { try? q.titelbild(a) }
        }
    }
}

struct Taste: View {
    let text: String
    var body: some View {
        if text == "–" { Text(text).foregroundStyle(.secondary) } else {
            Text(text).font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 6).frame(minWidth: 21, minHeight: 20)
                .background(.quaternary, in: .rect(cornerRadius: 5))
        }
    }
}

struct Tastenliste: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tastenkürzel").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(Tastatur.liste, id: \.1) { t in
                    GridRow { HStack(spacing: 3) { ForEach(t.0, id: \.self) { Taste(text: $0) } }.gridColumnAlignment(.trailing); Text(t.1) }
                }
            }
        }.padding(20)
    }
}

/// Zeigt Zeitangaben überall gleich
extension Bild { var zeitText: String { datum?.formatted(date: .long, time: .shortened) ?? L("ohne Datum") } }
extension Foto {
    var groesse: String { if let b = breite, let h = hoehe { return "\(b) × \(h)" }; return L("Auflösung unbekannt") }
    var beschreibung: String { [name, groesse, bytes.map { Int64($0).formatted(.byteCount(style: .file)) }].compactMap { $0 }.joined(separator: ", ") }
}
func wannText(_ ms: Double?) -> String {
    guard let ms else { return L("Früher") }
    let d = Date(timeIntervalSince1970: ms / 1000), k = Calendar.current, uhr = d.formatted(date: .omitted, time: .shortened)
    if k.isDateInToday(d) { return L("Heute, \(uhr)") }
    if k.isDateInYesterday(d) { return L("Gestern, \(uhr)") }
    if let n = k.dateComponents([.day], from: d, to: .now).day, n < 6 { return "\(d.formatted(.dateTime.weekday(.wide))), \(uhr)" }
    return d.formatted(date: .abbreviated, time: .omitted)
}
