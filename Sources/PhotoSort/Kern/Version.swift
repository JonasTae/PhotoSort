import Foundation

/// Fragt GitHub nach der neuesten Version. Nur auf Wunsch, und übertragen wird dabei nichts über dich oder deine Fotos.
enum Version {
    static var hier: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static let seite = URL(string: "https://github.com/JonasTae/PhotoSort/releases/latest")!
    private static let abfrage = URL(string: "https://api.github.com/repos/JonasTae/PhotoSort/releases/latest")!

    private static func teile(_ s: String) -> [Int]? {
        let t = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return t.isEmpty || t.contains { $0 == nil || $0! < 0 } ? nil : t.map { $0! }
    }
    /// 1.10 ist neuer als 1.9, und 1.0 ist dasselbe wie 1.0.0. Unbekanntes ist nie neuer.
    static func neuer(_ a: String, als b: String) -> Bool {
        guard let x = teile(a), let y = teile(b) else { return false }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }
    /// Aus der Antwort von GitHub, ohne das „v“ davor
    static func lies(_ d: Data) throws -> String {
        struct Antwort: Decodable { var tag_name: String }
        guard let t = try? JSONDecoder().decode(Antwort.self, from: d).tag_name else { throw Fehler("GitHub hat unerwartet geantwortet.") }
        let v = t.hasPrefix("v") ? String(t.dropFirst()) : t
        guard teile(v) != nil else { throw Fehler("GitHub hat unerwartet geantwortet.") }
        return v
    }
    static func hole() async throws -> String {
        let k = URLSessionConfiguration.ephemeral; k.timeoutIntervalForRequest = 15; k.timeoutIntervalForResource = 30
        let s = URLSession(configuration: k); defer { s.finishTasksAndInvalidate() }
        var r = URLRequest(url: abfrage)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept"); r.setValue("PhotoSort", forHTTPHeaderField: "User-Agent")
        let (d, a) = try await s.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { throw Fehler("GitHub hat unerwartet geantwortet.") }
        return try lies(d)
    }
}
