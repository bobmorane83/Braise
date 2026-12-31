import CoreWLAN
import Foundation
import SystemConfiguration

enum LinkMode: String, CaseIterable {
    case off, wifi, internet
    var title: String {
        switch self {
        case .off: return tr("Aucune", "None")
        case .wifi: return tr("Signal Wi-Fi", "Wi-Fi signal")
        case .internet: return "Internet"
        }
    }
}

enum Quality: Int {
    case unknown, good, fair, poor
    var title: String { [tr("En mesure", "Measuring"), tr("Bonne", "Good"), tr("Moyenne", "Fair"), tr("Mauvaise", "Poor")][rawValue] }

    static func signal(_ dBm: Double) -> Quality { dBm >= -65 ? .good : dBm >= -75 ? .fair : .poor }
    /// `replies` : latences en ms des derniers essais, nil = perdu.
    static func internet(_ replies: [Double?]) -> Quality {
        guard !replies.isEmpty else { return .unknown }
        let ok = replies.compactMap { $0 }.sorted(), lost = replies.count - ok.count
        if ok.isEmpty || lost >= 3 || (replies.count >= 2 && replies.suffix(2).allSatisfy { $0 == nil }) { return .poor }
        let median = ok[ok.count / 2]
        return median > 250 ? .poor : median > 100 || lost > 0 ? .fair : .good
    }
}

struct Link { var quality: Quality; var details: [Detail] }

/// Qualité de la liaison. Le mode Wi-Fi ne lit que la radio ; le mode Internet envoie un ping à 1.1.1.1 toutes les 15 s, ou 5 s en cas de doute.
final class LinkProbe {
    static let host = "1.1.1.1"
    private let queue = DispatchQueue(label: "braise.ping", qos: .utility)
    private let lock = NSLock()
    private var replies: [Double?] = []
    private var busy = false, lastPing: TimeInterval = -100
    private var signals: [Double] = []

    func sample(_ mode: LinkMode) -> Link? {
        guard mode != .off else {
            lock.withLock { replies = []; lastPing = -100 }
            return nil
        }
        let radio = local()
        guard mode == .internet else { return radio }
        pingIfDue()
        let r = lock.withLock { replies }, ok = r.compactMap { $0 }.sorted()
        let q = Quality.internet(r)
        return Link(quality: q, details: [(tr("Liaison", "Link"), q.title), radio.details.dropFirst().first ?? (tr("Réseau", "Network"), "–"),
                                          (tr("Latence", "Latency"), ok.isEmpty ? "–" : decimal(ok[ok.count / 2], 0) + " ms"),
                                          (tr("Pertes", "Lost"), r.isEmpty ? "–" : tr("\(r.count - ok.count) sur \(r.count)", "\(r.count - ok.count) of \(r.count)"))])
    }

    private func local() -> Link {
        let state = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        guard let primary = state?["PrimaryInterface"] as? String else {
            signals = []
            return Link(quality: .poor, details: [(tr("Liaison", "Link"), Quality.poor.title), (tr("Réseau", "Network"), tr("Hors ligne", "Offline"))])
        }
        // Derrière un VPN, l'interface principale est virtuelle : c'est la radio qui compte.
        if let w = CWWiFiClient.shared().interface(), w.rssiValue() < 0, primary == w.interfaceName || !primary.hasPrefix("en") {
            signals = (signals + [Double(w.rssiValue())]).suffix(3)
            let mean = signals.reduce(0, +) / Double(signals.count), q = Quality.signal(mean)
            return Link(quality: q, details: [(tr("Liaison", "Link"), q.title), (tr("Signal Wi-Fi", "Wi-Fi signal"), decimal(mean, 0) + " dBm"),
                                              (tr("Débit radio", "Link speed"), decimal(w.transmitRate(), 0) + " Mbit/s")])
        }
        signals = []
        return Link(quality: .good, details: [(tr("Liaison", "Link"), Quality.good.title), (tr("Réseau", "Network"), tr("Filaire (\(primary))", "Wired (\(primary))"))])
    }

    /// Secondes entre deux essais : espacés quand tout va bien, rapprochés au départ et dès qu'une réponse manque.
    static func pause(_ replies: [Double?]) -> TimeInterval {
        let last = replies.suffix(3)
        return last.count == 3 && last.allSatisfy { $0 != nil } ? 15 : 5
    }
    private func pingIfDue() {
        let now = ProcessInfo.processInfo.systemUptime
        let go = lock.withLock { () -> Bool in
            guard !busy, now - lastPing >= Self.pause(replies) else { return false }
            busy = true; lastPing = now
            return true
        }
        guard go else { return }
        queue.async {
            let ms = Self.ping()
            self.lock.withLock { self.replies = (self.replies + [ms]).suffix(10); self.busy = false }
        }
    }

    private static func ping() -> Double? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/sbin/ping")
        p.arguments = ["-n", "-c", "1", "-t", "2", host]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard let r = out.range(of: "time=") else { return nil }
        return Double(out[r.upperBound...].prefix { $0.isNumber || $0 == "." })
    }
}
