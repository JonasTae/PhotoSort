// swift-tools-version: 6.2
import PackageDescription

// Das Zusammensetzen rechnet Pixel für Pixel und wäre ohne Optimierung auch beim Testen viel zu langsam
let schnell: [SwiftSetting] = [.swiftLanguageMode(.v5), .unsafeFlags(["-Ounchecked"])]
let package = Package(
    name: "PhotoSort",
    defaultLocalization: "de",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "Kombinieren", swiftSettings: schnell),                                   // setzt offene Augen aus einem anderen Foto der Serie ein
        .executableTarget(name: "PhotoSort", dependencies: ["Kombinieren"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "Testgesichter", path: "Tests/Testgesichter", swiftSettings: schnell),    // gerechnete Gesichter, keine echten Personen
        .testTarget(name: "PhotoSortTests", dependencies: ["PhotoSort", "Kombinieren", "Testgesichter"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "KombinierenTests", dependencies: ["Kombinieren", "Testgesichter"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
