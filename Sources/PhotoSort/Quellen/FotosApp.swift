import AppKit
import CoreImage
import Photos

/// Alben aus der Fotos-App über PhotoKit. Aussortiert wird nur aus dem Album, außer jemand wählt ausdrücklich den Papierkorb.
final class FotosApp: Quelle, @unchecked Sendable {
    static let steckbrief = Steckbrief(name: L("Fotos-App"), symbol: "photo.on.rectangle.angled", unter: L("Mediathek und iCloud-Fotos"),
        text: L("Zeigt die Alben aus der Fotos-App auf diesem Mac, auch wenn die Bilder in iCloud liegen."), aktion: .album, wo: L("In der Fotos-App"), bleibt: L("In deiner Mediathek"),
        drehen: L("Die Fotos-App übernimmt die Drehung auf allen deinen Geräten. Dort bringt „Zurück zum Original“ das Original wieder. macOS fragt vielleicht noch einmal nach. Live Photos lassen sich nur in der Fotos-App selbst drehen."),
        neu: L("Es kommt als neues Foto in deine Mediathek und in dieses Album."),
        weitere: [.papierkorb: L("Gelöschte Fotos verschwinden aus deiner ganzen Mediathek und mit iCloud-Fotos auch von deinen anderen Geräten. In der Fotos-App liegen sie noch bis zu 30 Tage unter „Zuletzt gelöscht“. Nur dort kannst du sie wiederherstellen. macOS fragt danach noch einmal selbst nach.")])

    static let zeitbrief: Steckbrief = {
        var s = steckbrief; s.aktion = .papierkorb; s.neu = L("Es kommt als neues Foto in deine Mediathek."); return s
    }()

    let id = QuellenID.apple
    let parallel = 6
    private static let vorne = "apple_"
    static func kurz(_ id: String) -> String { id.replacingOccurrences(of: "/", with: "_") }
    static func lang(_ id: String) -> String { id.replacingOccurrences(of: "_", with: "/") }

    static func erlaubnis() -> Zustand {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: .verbunden
        case .limited: .eingeschraenkt
        case .notDetermined: .offen
        default: .abgelehnt
        }
    }
    static func erlauben() async -> Zustand { _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite); return erlaubnis() }

    private func album(_ id: String) throws -> PHAssetCollection {
        guard Self.erlaubnis() == .verbunden else { throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen.") }
        guard let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [Self.lang(String(id.dropFirst(Self.vorne.count)))], options: nil).firstObject
        else { throw Fehler("Das Album gibt es in der Fotos-App nicht mehr.") }
        return a
    }
    private func bilder(_ a: PHAssetCollection) -> PHFetchResult<PHAsset> {
        let o = PHFetchOptions(); o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        return PHAsset.fetchAssets(in: a, options: o)
    }
    /// Alle Fotos der Mediathek aus dieser Zeit, ohne ausgeblendete
    private func bilder(_ z: Zeitraum) throws -> PHFetchResult<PHAsset> {
        guard Self.erlaubnis() == .verbunden else { throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen.") }
        let o = PHFetchOptions(), g = z.grenzen()
        o.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate < %@", PHAssetMediaType.image.rawValue, g.von as NSDate, (g.bis ?? .distantFuture) as NSDate)
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: o)
    }
    func zaehle(_ z: Zeitraum) -> Int? { (try? bilder(z))?.count }
    private func foto(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [Self.lang(id)], options: nil).firstObject }

    func alben() throws -> [AlbumInfo] {
        guard Self.erlaubnis() == .verbunden else { throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen.") }
        let iso = ISO8601DateFormatter()
        var liste: [AlbumInfo] = [], schonDa = Set<String>()
        func dazu(_ r: PHFetchResult<PHAssetCollection>, intelligent: Bool) {
            r.enumerateObjects { a, _, _ in
                guard schonDa.insert(a.localIdentifier).inserted else { return }
                let b = self.bilder(a)
                if intelligent, b.count == 0 { return }
                let titel = PHAsset.fetchKeyAssets(in: a, options: nil)?.firstObject ?? b.firstObject
                liste.append(AlbumInfo(id: Self.vorne + Self.kurz(a.localIdentifier), quelle: .apple, name: a.localizedTitle ?? L("Ohne Namen"), anzahl: b.count,
                                       titelbild: titel.map { Self.kurz($0.localIdentifier) }, geaendert: a.endDate.map(iso.string),
                                       geteilt: a.assetCollectionSubtype == .albumCloudShared, aenderbar: a.canPerform(.removeContent) && a.canPerform(.addContent)))
            }
        }
        dazu(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil), intelligent: false)
        // Selbst angelegte intelligente Alben. Die festen von Apple bleiben weg.
        dazu(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumGeneric, options: nil), intelligent: true)
        return liste
    }

    func fotos(_ album: AlbumInfo, alt: [String: Foto], melde: Melde) throws -> [Foto] {
        let iso = ISO8601DateFormatter(), b = try Zeitraum(album.id).map(bilder) ?? bilder(self.album(album.id))
        return try (0..<b.count).map { i in
            if i % 50 == 49 { try melde(L("Fotos werden aufgelistet"), i + 1, b.count) }
            return autoreleasepool {
                angabe(b.object(at: i), iso)
            }
        }
    }
    private func angabe(_ p: PHAsset, _ iso: ISO8601DateFormatter) -> Foto {
        let dateien = PHAssetResource.assetResources(for: p), haupt = dateien.first { $0.type == .photo } ?? dateien.first
        var bytes: Int?
        #if compiler(>=6.4)                          // Die Größe nennt PhotoKit erst ab macOS 27, ältere Xcode-Versionen kennen sie nicht
        if #available(macOS 27, *) { bytes = haupt?.dataSize.flatMap { $0 > 0 ? $0 : nil } }
        #endif
        return Foto(id: Self.kurz(p.localIdentifier), name: haupt?.originalFilename ?? "",
                    zeit: p.creationDate.map(iso.string) ?? "", breite: p.pixelWidth, hoehe: p.pixelHeight, bytes: bytes, favorit: p.isFavorite ? true : nil, stand: p.modificationDate.map(iso.string))
    }
    func favoriten(_ fotos: [Foto]) throws -> Set<String> {
        guard Self.erlaubnis() == .verbunden else { throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen.") }
        var r = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: fotos.map { Self.lang($0.id) }, options: nil).enumerateObjects { b, _, _ in if b.isFavorite { r.insert(Self.kurz(b.localIdentifier)) } }
        return r
    }
    /// Aus dem Album genommen heißt hier: weiter in der Mediathek. Findet sich gar nichts, wird beim nächsten Mal wieder gesucht.
    func angaben(_ s: Sicherung) throws -> [Foto]? {
        let iso = ISO8601DateFormatter(), r = PHAsset.fetchAssets(withLocalIdentifiers: s.entfernt.map(Self.lang), options: nil)
        let f = (0..<r.count).map { i in autoreleasepool { angabe(r.object(at: i), iso) } }
        return f.isEmpty ? nil : f
    }

    /// Holt ein Bild in höchstens `seite` Pixeln. Liegt es nur in iCloud, wird es nachgeladen (wenn `netz`).
    private func bild(_ id: String, seite: Int, netz: Bool) throws -> CGImage {
        guard let b = foto(id) else { throw Fehler("Das Foto gibt es in der Fotos-App nicht mehr.") }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat; o.resizeMode = .exact; o.version = .current; o.isNetworkAccessAllowed = netz
        let warten = DispatchSemaphore(value: 0), bewegung = Kasten(Date()), ergebnis = Kasten<(NSImage?, [AnyHashable: Any])>((nil, [:]))
        o.progressHandler = { _, _, _, _ in bewegung.aendere { $0 = Date() } }
        let f = min(1, Double(seite) / Double(max(b.pixelWidth, b.pixelHeight, 1)))
        let g = CGSize(width: max(1, (Double(b.pixelWidth) * f).rounded()), height: max(1, (Double(b.pixelHeight) * f).rounded()))
        let nr = PHImageManager.default().requestImage(for: b, targetSize: g, contentMode: .aspectFit, options: o) { i, info in
            ergebnis.aendere { $0 = (i, info ?? [:]) }; warten.signal()
        }
        while warten.wait(timeout: .now() + 5) == .timedOut {
            if Date().timeIntervalSince(bewegung.wert) > 60 { PHImageManager.default().cancelImageRequest(nr); throw Fehler("iCloud antwortet nicht.") }
        }
        let (e, info) = ergebnis.wert
        if let c = e?.cgImage(forProposedRect: nil, context: nil, hints: nil) { return c }
        if (info[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue == true || info[PHImageErrorKey] != nil { throw Fehler("Das Foto liegt nur in iCloud und konnte nicht geladen werden.") }
        throw Fehler("Die Fotos-App liefert dieses Bild nicht.")
    }

    func titelbild(_ album: AlbumInfo) throws -> CGImage {
        guard let t = album.titelbild else { throw Fehler("Kein Titelbild.") }
        return try (try? bild(t, seite: 480, netz: false)) ?? bild(t, seite: 480, netz: true)
    }
    func vorschau(_ foto: Foto, _ album: String) throws -> (Data, endung: String) { (try Bilddatei.jpeg(bild(foto.id, seite: 1600, netz: true)), "jpg") }

    func hinweis(_ fehler: [(name: String, text: String)]) -> String {
        L("\(anzahl(fehler.count, "Foto konnte", "Fotos konnten")) nicht aus iCloud geladen werden und \(fehler.count == 1 ? L("fehlt") : L("fehlen")) hier. Prüfe die Internetverbindung und wähle dann „Album neu laden“.")
    }

    private func ids(_ a: PHAssetCollection) -> Set<String> {
        var r = Set<String>(); PHAsset.fetchAssets(in: a, options: nil).enumerateObjects { b, _, _ in r.insert(b.localIdentifier) }; return r
    }
    private func aendere(_ album: String, _ fotos: [String], dazu: Bool) throws -> Set<String> {
        let a = try self.album(album), da = ids(a)
        guard a.canPerform(dazu ? .addContent : .removeContent) else { throw Fehler("Dieses Album lässt sich nicht ändern.") }
        var betroffen: [PHAsset] = [], schon = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: fotos.map(Self.lang), options: nil).enumerateObjects { b, _, _ in
            if da.contains(b.localIdentifier) != dazu { betroffen.append(b) } else { schon.insert(Self.kurz(b.localIdentifier)) }
        }
        if !betroffen.isEmpty {
            do {
                try PHPhotoLibrary.shared().performChangesAndWait {
                    let r = PHAssetCollectionChangeRequest(for: a)
                    if dazu { r?.addAssets(betroffen as NSArray) } else { r?.removeAssets(betroffen as NSArray) }
                }
            } catch { throw Fehler("Die Fotos-App hat die Änderung abgelehnt: \(error.localizedDescription)") }
        }
        // Nur melden, was wirklich angekommen ist
        let danach = ids(try self.album(album))
        return schon.union(betroffen.map(\.localIdentifier).filter { danach.contains($0) == dazu }.map(Self.kurz))
    }
    func entfernen(_ album: String, _ fotos: [Foto]) throws -> [Ergebnis] {
        let ok = try aendere(album, fotos.map(\.id), dazu: false)
        return fotos.map { Ergebnis(id: $0.id, fehler: ok.contains($0.id) ? nil : L("gibt es nicht mehr oder ist noch im Album")) }
    }
    func aussortieren(_ album: String, _ fotos: [Foto], _ art: Aktion) throws -> [Ergebnis] {
        if art == .album { return try entfernen(album, fotos) }
        guard art == .papierkorb else { throw Fehler("„\(art.name)“ geht in der Fotos-App nicht.") }
        // Nur was noch in diesem Album ist und sich löschen lässt. Ein Zeitraum hat kein Album.
        let da = try Zeitraum(album) == nil ? ids(self.album(album)) : nil
        var weg: [PHAsset] = [], fehler: [String: String] = [:]
        for f in fotos {
            guard let b = foto(f.id), da?.contains(b.localIdentifier) != false else { fehler[f.id] = da == nil ? L("gibt es nicht mehr") : L("ist nicht mehr im Album"); continue }
            if b.canPerform(.delete) { weg.append(b) } else { fehler[f.id] = L("lässt sich nicht löschen") }
        }
        if !weg.isEmpty {
            do { try PHPhotoLibrary.shared().performChangesAndWait { PHAssetChangeRequest.deleteAssets(weg as NSArray) } }
            catch let e as PHPhotosError where e.code == .userCancelled { throw Fehler("Du hast bei der Nachfrage von macOS abgebrochen. Es wurde nichts gelöscht.") }
            catch { throw Fehler("Die Fotos-App hat das Löschen abgelehnt: \(error.localizedDescription)") }
            for b in weg where foto(Self.kurz(b.localIdentifier)) != nil { fehler[Self.kurz(b.localIdentifier)] = L("ist noch in der Mediathek") }
        }
        return fotos.map { Ergebnis(id: $0.id, fehler: fehler[$0.id]) }
    }
    func zurueckholen(_ s: Sicherung) throws -> Int { try aendere(s.album_id, s.entfernt, dazu: true).count }

    // MARK: Neue Fotos

    func original(_ f: Foto, _ album: String, in ordner: URL) throws -> URL {
        guard let b = foto(f.id) else { throw Fehler("Das Foto gibt es in der Fotos-App nicht mehr.") }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat; o.version = .current; o.isNetworkAccessAllowed = true
        let warten = DispatchSemaphore(value: 0), bewegung = Kasten(Date()), daten = Kasten<Data?>(nil)
        o.progressHandler = { _, _, _, _ in bewegung.aendere { $0 = Date() } }
        let nr = PHImageManager.default().requestImageDataAndOrientation(for: b, options: o) { d, _, _, _ in daten.aendere { $0 = d }; warten.signal() }
        while warten.wait(timeout: .now() + 5) == .timedOut {
            if Date().timeIntervalSince(bewegung.wert) > 60 { PHImageManager.default().cancelImageRequest(nr); throw Fehler("iCloud antwortet nicht.") }
        }
        guard let d = daten.wert else { throw Fehler("Das Original konnte nicht geladen werden. Vielleicht liegt es nur in iCloud.") }
        let u = ordner.appendingPathComponent(f.id + ".bild"); try d.write(to: u); return u
    }
    func hinzufuegen(_ album: String, _ datei: URL, zu f: Foto) throws -> String {
        let a = try Zeitraum(album) == nil ? self.album(album) : nil, vorlage = foto(f.id), neu = Kasten<String?>(nil)
        guard a?.canPerform(.addContent) != false else { throw Fehler("Dieses Album lässt sich nicht ändern.") }
        do {
            try PHPhotoLibrary.shared().performChangesAndWait {
                let r = PHAssetCreationRequest.forAsset(), o = PHAssetResourceCreationOptions()
                o.originalFilename = datei.lastPathComponent
                r.addResource(with: .photo, fileURL: datei, options: o)
                r.creationDate = vorlage?.creationDate; r.location = vorlage?.location
                if let p = r.placeholderForCreatedAsset { neu.aendere { $0 = p.localIdentifier }; if let a { PHAssetCollectionChangeRequest(for: a)?.addAssets([p] as NSArray) } }
            }
        } catch { throw Fehler("Die Fotos-App hat das neue Foto abgelehnt: \(error.localizedDescription)") }
        guard let id = neu.wert else { throw Fehler("Die Fotos-App hat das neue Foto nicht angenommen.") }
        return Self.kurz(id)
    }

    // MARK: Drehen. Die Fotos-App behält das Original, „Zurück zum Original“ geht dort jederzeit.

    private func gedreht(_ id: String, _ grad: Int) throws -> (PHAsset, PHContentEditingOutput) {
        guard let b = foto(id) else { throw Fehler("gibt es in der Fotos-App nicht mehr") }
        guard b.canPerform(.content) else { throw Fehler("lässt sich in der Fotos-App nicht ändern") }
        guard !b.mediaSubtypes.contains(.photoLive) else { throw Fehler("ist ein Live Photo, das dreht nur die Fotos-App selbst") }
        let o = PHContentEditingInputRequestOptions()
        o.isNetworkAccessAllowed = true
        o.canHandleAdjustmentData = { _ in false }      // auf der fertigen Fassung aufbauen, frühere Bearbeitungen bleiben sichtbar
        let warten = DispatchSemaphore(value: 0), bewegung = Kasten(Date()), eingabe = Kasten<PHContentEditingInput?>(nil)
        o.progressHandler = { _, _ in bewegung.aendere { $0 = Date() } }
        let nr = b.requestContentEditingInput(with: o) { e, _ in eingabe.aendere { $0 = e }; warten.signal() }
        while warten.wait(timeout: .now() + 5) == .timedOut {
            if Date().timeIntervalSince(bewegung.wert) > 90 { b.cancelContentEditingInputRequest(nr); throw Fehler("iCloud antwortet nicht") }
        }
        guard let e = eingabe.wert, let url = e.fullSizeImageURL, let lage = CGImagePropertyOrientation(rawValue: UInt32(max(1, e.fullSizeImageOrientation))),
              let bild = CIImage(contentsOf: url) else { throw Fehler("liegt nur in iCloud und konnte nicht geladen werden") }
        let aus = PHContentEditingOutput(contentEditingInput: e)
        aus.adjustmentData = PHAdjustmentData(formatIdentifier: "org.photosort.drehen", formatVersion: "1", data: Data("\(grad)".utf8))
        try CIContext().writeJPEGRepresentation(of: bild.oriented(lage).oriented(Bilddatei.richtung(grad)), to: aus.renderedContentURL(for: .jpeg),
                                                colorSpace: bild.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95])
        return (b, aus)
    }
    func drehen(_ album: String, _ fotos: [(Foto, grad: Int)], melde: Melde) throws -> [Ergebnis] {
        guard Self.erlaubnis() == .verbunden else { throw Fehler("PhotoSort darf nicht auf deine Fotos zugreifen.") }
        var fertig: [(PHAsset, PHContentEditingOutput)] = [], r: [Ergebnis] = []
        for (i, (f, grad)) in fotos.enumerated() {
            autoreleasepool { do { fertig.append(try gedreht(f.id, grad)) } catch { r.append(Ergebnis(id: f.id, fehler: meldung(error))) } }
            try? melde(L("Originale werden gedreht"), i + 1, fotos.count)
        }
        // Alle auf einmal, damit macOS höchstens einmal nachfragt
        if !fertig.isEmpty {
            do { try PHPhotoLibrary.shared().performChangesAndWait { for (b, aus) in fertig { PHAssetChangeRequest(for: b).contentEditingOutput = aus } } }
            catch { throw Fehler("Die Fotos-App hat das Drehen abgelehnt: \(error.localizedDescription)") }
        }
        return r + fertig.map { Ergebnis(id: Self.kurz($0.0.localIdentifier)) }
    }
}
