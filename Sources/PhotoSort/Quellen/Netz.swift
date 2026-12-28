import Foundation

/// Einfache, wartende HTTP-Anfragen für die Server-Quellen. Cookies gelten nur innerhalb eines Objekts.
final class Netz: @unchecked Sendable {
    struct Status: LocalizedError {
        var code: Int, text: String, daten: Data, http: HTTPURLResponse?
        var errorDescription: String? { text.isEmpty ? L("Der Server meldet einen Fehler (\(code)).") : L("Der Server meldet einen Fehler (\(code)). \(text)") }
    }
    struct Antwort { var daten: Data; var http: HTTPURLResponse; var typ: String { http.value(forHTTPHeaderField: "Content-Type") ?? "" } }

    let name: String, basis: String
    private let kopf = Kasten<[String: String]>([:])
    private let sitzung: URLSession

    /// `basis` ohne Schrägstrich am Ende. Pfade beginnen mit "/" und sind schon passend kodiert.
    init(_ name: String, _ basis: String, kopf: [String: String] = [:], zeit: Double = 60) {
        self.name = name; self.basis = basis; self.kopf.aendere { $0 = kopf }
        let k = URLSessionConfiguration.ephemeral
        k.httpMaximumConnectionsPerHost = 8; k.timeoutIntervalForRequest = zeit; k.waitsForConnectivity = false
        sitzung = URLSession(configuration: k, delegate: Weiterleitung(), delegateQueue: nil)
    }
    deinit { sitzung.finishTasksAndInvalidate() }

    func setze(_ feld: String, _ wert: String?) { kopf.aendere { $0[feld] = wert } }

    /// Wirft `Status` bei allem außer 2xx, sonst `Fehler`, wenn der Server nicht erreichbar ist.
    @discardableResult func hole(_ methode: String, _ pfad: String, kopf extra: [String: String] = [:], daten: Data? = nil, typ: String? = nil, zeit: Double? = nil) throws -> Antwort {
        guard let u = URL(string: pfad.hasPrefix("http") ? pfad : basis + pfad), u.host != nil else { throw Fehler("Die Adresse von \(name) stimmt nicht.") }
        var a = URLRequest(url: u); if let zeit { a.timeoutInterval = zeit }
        a.httpMethod = methode; a.httpBody = daten
        // Zugangsdaten nur an den eigenen Server schicken
        if u.host == URL(string: basis)?.host { for (k, v) in kopf.wert { a.setValue(v, forHTTPHeaderField: k) } }
        if let typ { a.setValue(typ, forHTTPHeaderField: "Content-Type") }
        for (k, v) in extra { a.setValue(v, forHTTPHeaderField: k) }
        let warten = DispatchSemaphore(value: 0), erg = Kasten<(Data?, URLResponse?, Error?)>((nil, nil, nil))
        sitzung.dataTask(with: a) { d, r, e in erg.aendere { $0 = (d, r, e) }; warten.signal() }.resume()
        warten.wait()
        let (d, r, e) = erg.wert
        if let e { throw Fehler("\(name) ist gerade nicht erreichbar. \(e.localizedDescription)") }
        guard let h = r as? HTTPURLResponse, let d else { throw Fehler("\(name) antwortet nicht.") }
        guard (200..<300).contains(h.statusCode) else {
            let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            throw Status(code: h.statusCode, text: (o?["message"] ?? o?["error"] ?? o?["detail"]) as? String ?? "", daten: d, http: h)
        }
        return Antwort(daten: d, http: h)
    }
    /// nil bei leerer Antwort
    func json(_ methode: String, _ pfad: String, _ daten: Any? = nil, kopf: [String: String] = [:]) throws -> Any? {
        let a = try hole(methode, pfad, kopf: kopf.merging(["Accept": "application/json"]) { x, _ in x }, daten: daten.map { try JSONSerialization.data(withJSONObject: $0) }, typ: daten == nil ? nil : "application/json")
        if a.daten.isEmpty { return nil }
        guard let o = try? JSONSerialization.jsonObject(with: a.daten) else { throw Fehler("Unter dieser Adresse antwortet kein \(name).") }
        return o
    }
    func formular(_ methode: String, _ pfad: String, _ felder: [(String, String)]) throws -> Antwort {
        try hole(methode, pfad, daten: Data(felder.map { "\(Self.kodiert($0.0))=\(Self.kodiert($0.1))" }.joined(separator: "&").utf8), typ: "application/x-www-form-urlencoded")
    }
    /// Für Pfadteile, Abfragen und Formulare
    static func kodiert(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s }
    static func basic(_ nutzer: String, _ passwort: String) -> String { "Basic " + Data("\(nutzer):\(passwort)".utf8).base64EncodedString() }
    /// Dateiendung für ein Vorschaubild
    static func endung(_ typ: String) -> String { typ.contains("webp") ? "webp" : typ.contains("png") ? "png" : typ.contains("heic") ? "heic" : "jpg" }

    /// Beim Weiterleiten auf einen anderen Server bleiben die Zugangsdaten hier
    private final class Weiterleitung: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest, completionHandler f: @escaping (URLRequest?) -> Void) {
            guard let alt = task.originalRequest?.url, let neu = n.url, alt.host != neu.host || alt.port != neu.port || (alt.scheme == "https" && neu.scheme != "https") else { return f(n) }
            f(URLRequest(url: neu))
        }
    }
}
