import Foundation
import Security

/// Wo Passwörter und API-Schlüssel liegen. Austauschbar, damit Tests nie an den echten Schlüsselbund gehen.
protocol Schluesselspeicher: Sendable {
    func lies(_ konto: String) throws -> String?          // nil: gibt es nicht
    func schreibe(_ konto: String, _ wert: String) throws
    func loesche(_ konto: String) throws
}

/// Der Schlüsselbund des Mac, ein Eintrag je Bildquelle
struct Schluesselbund: Schluesselspeicher {
    var dienst = Bundle.main.bundleIdentifier ?? "PhotoSort"

    private func suche(_ konto: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: dienst, kSecAttrAccount: konto] }
    private func pruefe(_ s: OSStatus) throws {
        if s != errSecSuccess { throw Fehler("Der Schlüsselbund antwortet nicht: \(SecCopyErrorMessageString(s, nil) as String? ?? L("Fehler \(s)"))") }
    }
    func lies(_ konto: String) throws -> String? {
        var q = suche(konto), r: CFTypeRef?
        q[kSecReturnData] = true
        let s = SecItemCopyMatching(q as CFDictionary, &r)
        if s == errSecItemNotFound { return nil }
        try pruefe(s)
        return (r as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }
    func schreibe(_ konto: String, _ wert: String) throws {
        let d: [CFString: Any] = [kSecValueData: Data(wert.utf8), kSecAttrLabel: "PhotoSort (\(QuellenID(rawValue: konto)?.info.name ?? konto))"]
        let s = SecItemUpdate(suche(konto) as CFDictionary, d as CFDictionary)
        if s == errSecItemNotFound { try pruefe(SecItemAdd(suche(konto).merging(d) { $1 } as CFDictionary, nil)) } else { try pruefe(s) }
    }
    func loesche(_ konto: String) throws {
        let s = SecItemDelete(suche(konto) as CFDictionary)
        if s != errSecItemNotFound { try pruefe(s) }
    }
}
