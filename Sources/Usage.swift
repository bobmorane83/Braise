import Foundation

/// Données consommées depuis la dernière remise à zéro. Les compteurs de macOS repartent de zéro
/// au démarrage du Mac : on additionne donc les écarts d'un relevé à l'autre.
struct Usage {
    typealias Counters = [String: [UInt64]]   // interface → [reçu, envoyé]
    private(set) var down: UInt64 = 0, up: UInt64 = 0
    private(set) var since: Date
    private var boot = "", seen: Counters = [:]

    /// Au tout premier lancement, `seen` est vide : le compte part du démarrage du Mac.
    init(since: Date) { self.since = since }
    init?(_ d: [String: Any]?) {
        guard let d, let n = d["down"] as? NSNumber, let u = d["up"] as? NSNumber, let s = d["since"] as? Date,
              let b = d["boot"] as? String, let c = d["seen"] as? [String: [NSNumber]] else { return nil }
        (down, up, since, boot) = (n.uint64Value, u.uint64Value, s, b)
        seen = c.mapValues { $0.map(\.uint64Value) }.filter { $0.value.count == 2 }
    }
    var saved: [String: Any] {
        ["down": NSNumber(value: down), "up": NSNumber(value: up), "since": since, "boot": boot, "seen": seen.mapValues { $0.map(NSNumber.init) }]
    }

    mutating func feed(_ now: Counters, boot id: String) {
        if id != boot { seen = [:]; boot = id }   // Mac redémarré : tout ce qui est compté est nouveau
        for (name, c) in now {
            let old = seen[name] ?? [0, 0]
            down &+= Self.delta(old[0], c[0])
            up &+= Self.delta(old[1], c[1])
        }
        seen = now   // une interface débranchée revient avec un compteur neuf
    }
    mutating func reset(at date: Date = Date()) { (down, up, since) = (0, 0, date) }

    private static func delta(_ old: UInt64, _ new: UInt64) -> UInt64 {
        if new >= old { return new - old }
        let turn: UInt64 = 1 << 32   // certains compteurs repassent à zéro à 4 Go
        return old < turn && old > turn - (1 << 30) ? turn - old + new : new
    }

    /// « 28 déc. à 14:05 », ou avec l'année si ce n'est plus la même.
    var start: String { Self.format(since) }
    static func format(_ since: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: tr("fr_FR", "en_US"))
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(since, equalTo: Date(), toGranularity: .year) ? "dMMMjmm" : "dMMMy")
        return f.string(from: since)
    }
}
