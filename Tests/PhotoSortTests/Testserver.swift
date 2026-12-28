import Foundation
import Network

/// Kleiner HTTP-Server auf 127.0.0.1, um Fotoserver nachzuspielen. Der Handler wird nacheinander aufgerufen.
final class Testserver: @unchecked Sendable {
    struct Anfrage {
        var methode: String, pfad: String               // Pfad ohne Abfrage, noch kodiert
        var abfrage: [String: String], kopf: [String: String], daten: Data      // Kopffelder klein geschrieben
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any] ?? [:] }
        var formular: [String: String] { Testserver.felder(String(decoding: daten, as: UTF8.self)) }
        var pfadKlar: String { pfad.removingPercentEncoding ?? pfad }
    }
    struct Antwort {
        var code = 200, typ = "application/json", daten = Data(), kopf: [String: String] = [:]
        static func json(_ o: Any, _ code: Int = 200) -> Antwort { Antwort(code: code, daten: try! JSONSerialization.data(withJSONObject: o, options: [.fragmentsAllowed])) }
        static func text(_ s: String, _ typ: String = "text/plain", _ code: Int = 200) -> Antwort { Antwort(code: code, typ: typ, daten: Data(s.utf8)) }
        static func bild(_ u: URL) -> Antwort { Antwort(typ: "image/jpeg", daten: (try? Data(contentsOf: u)) ?? Data()) }
    }
    private let listener: NWListener, reihe = DispatchQueue(label: "testserver")
    private let lock = NSLock(); private var log: [Anfrage] = []
    var anfragen: [Anfrage] { lock.lock(); defer { lock.unlock() }; return log }
    let adresse: String

    init(_ handler: @escaping (Anfrage) -> Antwort) throws {
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        let bereit = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { bereit.signal() } }
        let kasten = Halter()
        listener.newConnectionHandler = { v in kasten.neu?(v) }
        listener.start(queue: DispatchQueue(label: "testserver.netz"))
        _ = bereit.wait(timeout: .now() + 5)
        adresse = "http://127.0.0.1:\(listener.port!.rawValue)"
        kasten.neu = { [weak self] v in v.start(queue: DispatchQueue(label: "testserver.v")); self?.lies(v, Data(), handler) }
    }
    deinit { listener.cancel() }
    private final class Halter: @unchecked Sendable { var neu: ((NWConnection) -> Void)? }

    private func lies(_ v: NWConnection, _ bisher: Data, _ handler: @escaping (Anfrage) -> Antwort) {
        if let (a, rest) = Self.zerlege(bisher) {
            lock.lock(); log.append(a); lock.unlock()
            let r = reihe.sync { handler(a) }
            var k = "HTTP/1.1 \(r.code) X\r\nContent-Type: \(r.typ)\r\nContent-Length: \(r.daten.count)\r\n"
            for (n, w) in r.kopf { k += "\(n): \(w)\r\n" }
            v.send(content: Data((k + "\r\n").utf8) + (a.methode == "HEAD" ? Data() : r.daten), completion: .contentProcessed { _ in self.lies(v, rest, handler) })
            return
        }
        v.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { d, _, ende, e in
            guard let d, !d.isEmpty else { if ende || e != nil { v.cancel() }; return }
            self.lies(v, bisher + d, handler)
        }
    }
    static func felder(_ s: String) -> [String: String] {
        Dictionary(s.split(separator: "&").map { p in let t = p.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }; return (t[0], t.count > 1 ? t[1] : "") }, uniquingKeysWith: { _, b in b })
    }
    private static func zerlege(_ d: Data) -> (Anfrage, Data)? {
        guard let e = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let z = String(decoding: d[d.startIndex..<e.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"), t = z[0].split(separator: " ")
        var k: [String: String] = [:]
        for l in z.dropFirst() { if let i = l.firstIndex(of: ":") { k[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let n = Int(k["content-length"] ?? "") ?? 0, rest = d[e.upperBound...]
        guard rest.count >= n, t.count > 1 else { return nil }
        let p = t[1].split(separator: "?", maxSplits: 1).map(String.init)
        return (Anfrage(methode: String(t[0]), pfad: p[0], abfrage: p.count > 1 ? felder(p[1]) : [:], kopf: k, daten: Data(rest.prefix(n))), Data(rest.dropFirst(n)))
    }
}
