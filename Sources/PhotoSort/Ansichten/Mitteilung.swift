import AppKit
import UserNotifications

/// Fortschritt am Dock-Symbol und Mitteilungen. Beides gibt es nur in der fertigen App, nicht in Tests.
@MainActor enum Mitteilung {
    private static let app = Bundle.main.bundlePath.hasSuffix(".app")
    private static let balken = Balken()

    static func fortschritt(_ anteil: Double?) {
        guard app else { return }
        let neu = anteil.map { (max(0, min(1, $0)) * 100).rounded() / 100 }
        guard neu != balken.anteil else { return }                  // nur zeichnen, wenn sich etwas zeigt
        balken.anteil = neu
        let d = NSApplication.shared.dockTile
        d.contentView = neu == nil ? nil : balken
        d.display()
    }

    /// Nur wenn es länger gedauert hat und man gerade woanders ist. macOS fragt beim ersten Mal um Erlaubnis.
    static func fertig(_ titel: String, _ text: String, seit: Date, an: Bool) {
        guard app, an, Date().timeIntervalSince(seit) > 8, !NSApplication.shared.isActive else { return }
        NSApplication.shared.requestUserAttention(.informationalRequest)
        Task {
            let z = UNUserNotificationCenter.current()
            guard (try? await z.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let i = UNMutableNotificationContent(); i.title = titel; i.body = text; i.sound = .default
            try? await z.add(UNNotificationRequest(identifier: "fertig", content: i, trigger: nil))
        }
    }

    private final class Balken: NSView {
        var anteil: Double?
        override func draw(_ r: NSRect) {
            NSApplication.shared.applicationIconImage.draw(in: bounds)
            guard let a = anteil else { return }
            let h = bounds.height * 0.085, bahn = NSRect(x: bounds.width * 0.14, y: bounds.height * 0.13, width: bounds.width * 0.72, height: h)
            NSColor.black.withAlphaComponent(0.6).setFill(); NSBezierPath(roundedRect: bahn.insetBy(dx: -2, dy: -2), xRadius: h / 2 + 2, yRadius: h / 2 + 2).fill()
            NSColor.white.withAlphaComponent(0.3).setFill(); NSBezierPath(roundedRect: bahn, xRadius: h / 2, yRadius: h / 2).fill()
            NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: bahn.minX, y: bahn.minY, width: max(h, bahn.width * a), height: h), xRadius: h / 2, yRadius: h / 2).fill()
        }
    }
}
