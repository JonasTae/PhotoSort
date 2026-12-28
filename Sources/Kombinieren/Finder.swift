import CoreGraphics
import Foundation
import Vision

/// Findet Gesichter gründlicher als ein einzelner Blick aufs ganze Foto: Vier überlappende Viertel werden vergrößert noch einmal durchsucht.
/// Was nur dort auftaucht, zählt erst, wenn noch etwas anderes dafür spricht.
public enum Gesichtsfinder {
    private static let ganz = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Alle Gesichter im Verhältnis zur Bildgröße, Ursprung unten links wie bei Vision
    public static func suche(_ b: CGImage) throws -> [VNFaceObservation] {
        let h = VNImageRequestHandler(cgImage: b), r = VNDetectFaceRectanglesRequest()
        try h.perform([r])
        let da = r.results ?? []; var neu: [CGRect] = []
        for f in try viertel(b) where !da.contains(where: { deckt($0.boundingBox, f) > 0.5 }) && !neu.contains(where: { deckt($0, f) > 0.5 }) { neu.append(f) }
        if neu.isEmpty { return da }
        let haltung = VNDetectHumanBodyPoseRequest(), mensch = VNDetectHumanRectanglesRequest(); mensch.upperBodyOnly = true
        try? h.perform([haltung, mensch])
        let koepfe = (haltung.results ?? []).flatMap { o in [VNHumanBodyPoseObservation.JointName.nose, .leftEye, .rightEye].compactMap { try? o.recognizedPoint($0) }.filter { $0.confidence > 0.2 }.map(\.location) }
        let menschen = (mensch.results ?? []).map { $0.boundingBox.insetBy(dx: -0.02, dy: -0.02) }
        return da + neu.filter { f in
            koepfe.contains { f.insetBy(dx: -f.width * 0.2, dy: -f.height * 0.2).contains($0) } || menschen.contains { $0.contains(CGPoint(x: f.midX, y: f.midY)) } || ausDerNaehe(b, f) != nil
        }.map { VNFaceObservation(boundingBox: $0) }
    }

    private static func viertel(_ b: CGImage) throws -> [CGRect] {
        let g = 4.0 / 7, W = Double(b.width), H = Double(b.height), rand = 0.004; var alle: [CGRect] = []
        for x in [0, 1 - g] { for y in [0, 1 - g] {
            let a = CGRect(x: x, y: y, width: g, height: g)
            guard let c = b.cropping(to: CGRect(x: a.minX * W, y: (1 - a.maxY) * H, width: g * W, height: g * H).integral) else { continue }
            let r = VNDetectFaceRectanglesRequest(); try VNImageRequestHandler(cgImage: skaliert(c, min(3, 2048 / Double(max(c.width, c.height))))).perform([r])
            // Am Schnitt angeschnittene Gesichter sind im Nachbarviertel ganz zu sehen
            alle += (r.results ?? []).map { ins($0.boundingBox, a) }.filter { ($0.minX > a.minX + rand || x == 0) && ($0.maxX < a.maxX - rand || x > 0) && ($0.minY > a.minY + rand || y == 0) && ($0.maxY < a.maxY - rand || y > 0) }
        } }
        return alle
    }

    /// Ein vergrößerter Ausschnitt um das Gesicht, in dem es noch einmal erkannt wurde
    public struct Nah { public let bild: CGImage, gesicht: VNFaceObservation }
    public static func ausDerNaehe(_ b: CGImage, _ f: CGRect) -> Nah? {
        let W = Double(b.width), H = Double(b.height), r = CGRect(x: f.minX * W, y: (1 - f.maxY) * H, width: f.width * W, height: f.height * H)
        let a = r.insetBy(dx: -r.width * 0.9, dy: -r.height * 0.9).intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard r.width > 8, a.width > 16, a.height > 16, let c = b.cropping(to: a) else { return nil }
        let bild = skaliert(c, max(0.05, min(4, 320 / r.width))), q = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: bild).perform([q])
        let n = CGRect(x: a.minX / W, y: 1 - a.maxY / H, width: a.width / W, height: a.height / H)
        func gleich(_ o: VNFaceObservation) -> Double { let x = ins(o.boundingBox, n), s = x.intersection(f); return s.isNull ? 0 : s.width * s.height / (x.width * x.height + f.width * f.height - s.width * s.height) }
        return (q.results ?? []).max { gleich($0) < gleich($1) }.flatMap { gleich($0) > 0.4 ? Nah(bild: bild, gesicht: $0) : nil }
    }
    private static func ins(_ r: CGRect, _ a: CGRect) -> CGRect { CGRect(x: a.minX + r.minX * a.width, y: a.minY + r.minY * a.height, width: r.width * a.width, height: r.height * a.height) }
    private static func deckt(_ a: CGRect, _ b: CGRect) -> Double { let s = a.intersection(b); return s.isNull ? 0 : s.width * s.height / min(a.width * a.height, b.width * b.height) }
}

/// Wie offen sind die Augen? 0 zu, 1 offen. `hoehen`: Öffnung je Auge im Verhältnis zur Breite.
/// `zu`: was Core Image dazu sagt, nil, wenn es das Gesicht nicht kennt oder die Augen verschieden sieht.
/// Schmale und lachende Augen sind nicht zu: Dafür müssen sie sehr schmal sein, oder beide Verfahren sehen sie so.
public func augenOffen(_ hoehen: [Double], zu: Bool?) -> Double? {
    guard let k = hoehen.min() else { return nil }
    let r = (hoehen.reduce(0, +) / Double(hoehen.count) + k) / 2, e = max(0, min(1, (r - 0.12) / 0.18))
    return zu == true && r < 0.24 ? min(e, 0.25) : zu == false && r >= 0.135 ? max(e, 0.4) : e
}
