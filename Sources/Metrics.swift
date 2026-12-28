import CoreWLAN
import Foundation
import IOKit

enum Metric: String, CaseIterable {
    case cpu, gpu, ram, net, band, wifi, disk, io, battery, temp, fan, power

    var title: String {
        switch self {
        case .cpu: return "Processeur"
        case .gpu: return "Graphismes"
        case .ram: return "Mémoire"
        case .net: return "Réseau"
        case .band: return "Bande passante"
        case .wifi: return "Wi-Fi"
        case .disk: return "Stockage"
        case .io: return "Lecture/écriture"
        case .battery: return "Batterie"
        case .temp: return "Température"
        case .fan: return "Ventilateurs"
        case .power: return "Consommation"
        }
    }
    var short: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return "RAM"
        case .net: return "NET"
        case .band: return "NET"
        case .wifi: return "WI-FI"
        case .disk: return "SSD"
        case .io: return "E/S"
        case .battery: return "BAT"
        case .temp: return "TEMP"
        case .fan: return "VENT"
        case .power: return "WATT"
        }
    }
    /// Valeur la plus large possible : sert à réserver une place fixe dans la barre.
    var widest: String {
        switch self {
        case .net, .io: return "999 Mo/s"
        case .band: return "↓ 999 Mo/s\n↑ 999 Mo/s"
        case .temp: return "100 °C"
        case .fan: return "9999 tr/min"
        case .power: return "199,9 W"
        default: return "100 %"
        }
    }
    /// Icônes proposées à la place du libellé (symboles de macOS) ; la première sert au mode Automatique.
    var icons: [(symbol: String, name: String)] {
        switch self {
        case .cpu: return [("cpu", "Puce"), ("speedometer", "Compteur"), ("waveform.path.ecg", "Pouls")]
        case .gpu: return [("display", "Écran"), ("cube", "Cube"), ("paintbrush", "Pinceau")]
        case .ram: return [("memorychip", "Barrette"), ("square.stack.3d.up", "Couches"), ("brain", "Cerveau")]
        case .net: return [("network", "Réseau"), ("globe", "Globe"), ("antenna.radiowaves.left.and.right", "Antenne")]
        case .band: return [("arrow.up.arrow.down", "Flèches"), ("network", "Réseau"), ("speedometer", "Compteur")]
        case .wifi: return [("wifi", "Ondes")]   // dessinée par Braise : les arcs suivent la réception
        case .disk: return [("internaldrive", "Disque"), ("externaldrive", "Boîtier"), ("cylinder", "Cylindre")]
        case .io: return [("arrow.left.arrow.right", "Échange"), ("square.and.pencil", "Crayon"), ("doc.on.doc", "Documents")]
        case .battery: return [("battery.100", "Pile"), ("powerplug", "Prise"), ("heart", "Cœur")]
        case .temp: return [("thermometer", "Thermomètre"), ("flame", "Flamme"), ("sun.max", "Soleil")]
        case .fan: return [("fanblades", "Hélice"), ("wind", "Vent"), ("tornado", "Tornade")]
        case .power: return [("bolt", "Éclair"), ("powerplug", "Prise"), ("leaf", "Feuille")]
        }
    }
    /// macOS permet d'attribuer cette mesure à des applis.
    var hasApps: Bool { [.cpu, .gpu, .ram, .net, .band, .io].contains(self) }
    /// La bande passante occupe déjà deux lignes : pas de place pour un libellé au-dessus.
    var canStack: Bool { self != .band }
    /// Une valeur basse est mauvaise signe : les couleurs s'inversent.
    var lowIsHot: Bool { self == .battery || self == .wifi }
}

typealias Detail = (name: String, value: String)

/// `level` (0...1) sert au dessin, `raw` à l'affichage (fraction, octets/s, °C, tr/min ou W).
struct Reading {
    var level: Double
    var raw: Double
    var details: [Detail] = []
    /// Remplace l'affichage de `raw` : deux lignes pour la bande passante.
    var text: String?
    /// Bande passante : niveaux descendant et montant, dessinés séparément.
    var split: (down: Double, up: Double)?
    /// Bande passante : qualité de la liaison, si l'option est active.
    var link: Link?
    func display(_ m: Metric) -> String { text ?? formatValue(m, raw) }
}

func decimal(_ v: Double, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",")
}
func percent(_ v: Double) -> String { decimal(v * 100, 0) + " %" }

func formatBytes(_ b: Double) -> String {
    let units = ["o", "Ko", "Mo", "Go", "To"]
    var v = max(0, b), i = 0
    while v >= 999.5 && i < units.count - 1 { v /= 1000; i += 1 }
    return decimal(v, v < 9.95 && i > 1 ? 1 : 0) + " " + units[i]
}

func formatValue(_ m: Metric, _ raw: Double) -> String {
    switch m {
    case .net, .band, .io: return formatBytes(raw) + "/s"
    case .temp: return decimal(raw, 0) + " °C"
    case .fan: return decimal(raw, 0) + " tr/min"
    case .power: return decimal(raw) + " W"
    default: return percent(raw)
    }
}

func duration(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m >= 1440 { return "\(m / 1440) j \(m % 1440 / 60) h" }
    return m >= 60 ? "\(m / 60) h \(String(format: "%02d", m % 60))" : "\(m) min"
}

/// Débit entre deux relevés d'une paire de compteurs cumulés.
private struct Rate {
    private var last: (a: UInt64, b: UInt64, time: TimeInterval)?
    mutating func feed(_ a: UInt64, _ b: UInt64) -> (Double, Double) {
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (a, b, now) }
        guard let l = last, now > l.time, a >= l.a, b >= l.b else { return (0, 0) }
        return (Double(a - l.a) / (now - l.time), Double(b - l.b) / (now - l.time))
    }
}

func eachService(_ cls: String, _ f: (io_registry_entry_t) -> Void) {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(it) }
    while case let e = IOIteratorNext(it), e != 0 { f(e); IOObjectRelease(e) }
}
func property(_ e: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(e, key as CFString, nil, 0)?.takeRetainedValue()
}

/// Mesures globales. À appeler depuis une seule file. Une mesure absente de ce Mac est omise.
final class SystemSampler {
    private var signals: [Double] = []
    private var lastCPU: (user: Double, sys: Double, total: Double)?
    private var netRate = Rate(), ioRate = Rate()
    private var space: (read: TimeInterval, total: Double, free: Double)?
    private let sensors = Sensors()
    private let probe = LinkProbe()
    var linkMode = LinkMode.off   // à modifier depuis la file de mesure

    func sample(_ wanted: Set<Metric> = Set(Metric.allCases)) -> [Metric: Reading] {
        var out: [Metric: Reading] = [:]
        // Un seul relevé réseau par passage : le débit se calcule d'un relevé au suivant.
        let network = wanted.contains(.net) || wanted.contains(.band) ? net() : nil
        for m in wanted {
            switch m {
            case .cpu: out[m] = cpu()
            case .gpu: out[m] = gpu()
            case .ram: out[m] = ram()
            case .net:
                out[m] = network
                out[m]?.text = nil
                out[m]?.split = nil
            case .band:
                out[m] = network
                if let l = probe.sample(linkMode), let n = network {
                    // Six lignes au plus : les totaux restent visibles dans « Réseau ».
                    out[m]?.link = l
                    out[m]?.details = Array((n.details.prefix(2) + l.details + n.details.filter { $0.name.hasPrefix("IP") }).prefix(6))
                }
            case .wifi: out[m] = wifi()
            case .disk: out[m] = disk()
            case .io: out[m] = io()
            case .battery: out[m] = battery()
            case .temp: out[m] = sensors.temperature()
            case .fan: out[m] = sensors.fans()
            case .power: out[m] = sensors.power()
            }
        }
        return out
    }

    private func hostInfo<T>(_ info: inout T, _ call: (host_t, host_info_t, inout mach_msg_type_number_t) -> kern_return_t) -> Bool {
        var count = mach_msg_type_number_t(MemoryLayout<T>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let n = Int(count)
        return withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: n) { call(host, $0, &count) }
        } == KERN_SUCCESS
    }

    private func cpu() -> Reading? {
        var info = host_cpu_load_info()
        guard hostInfo(&info, { host_statistics($0, HOST_CPU_LOAD_INFO, $1, &$2) }) else { return nil }
        let t = info.cpu_ticks   // user, system, idle, nice
        let user = Double(t.0) + Double(t.3), sys = Double(t.1), total = user + sys + Double(t.2)
        defer { lastCPU = (user, sys, total) }
        var u = 0.0, s = 0.0
        if let l = lastCPU, total > l.total, user >= l.user, sys >= l.sys {
            u = (user - l.user) / (total - l.total)
            s = (sys - l.sys) / (total - l.total)
        }
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        var boot = timeval(), size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        let v = min(1, u + s)
        return Reading(level: v, raw: v, details: [
            ("Applis", percent(u)), ("Système", percent(s)),
            ("Charge 1 min", decimal(load[0], 2)), ("Charge 15 min", decimal(load[2], 2)),
            ("Cœurs", "\(ProcessInfo.processInfo.activeProcessorCount)"),
            ("Allumé depuis", duration(Date().timeIntervalSince1970 - Double(boot.tv_sec)))])
    }

    /// Réception : -100 dBm = 0 %, -50 dBm = 100 %. Absente seulement si ce Mac n'a pas de Wi-Fi.
    static func reception(_ dBm: Double) -> Double { min(1, max(0.01, (dBm + 100) / 50)) }
    /// Arcs allumés, aux mêmes seuils que la qualité de liaison (-65, -75, puis -85 dBm) ; nil = non connecté.
    static func arcs(_ level: Double) -> Int? { level <= 0 ? nil : level >= 0.7 ? 3 : level >= 0.5 ? 2 : level >= 0.3 ? 1 : 0 }

    private func wifi() -> Reading? {
        guard let w = CWWiFiClient.shared().interface() else { return nil }
        guard w.powerOn(), w.rssiValue() < 0 else {
            signals = []
            return Reading(level: 0, raw: 0, details: [("État", w.powerOn() ? "Non connecté" : "Désactivé")], text: "–")
        }
        signals = (signals + [Double(w.rssiValue())]).suffix(3)   // lissé : les arcs ne clignotent pas
        let mean = signals.reduce(0, +) / Double(signals.count), v = Self.reception(mean)
        var d: [Detail] = [("Réception", Quality.signal(mean).title), ("Signal", decimal(mean, 0) + " dBm")]
        if w.noiseMeasurement() < 0 { d.append(("Bruit", "\(w.noiseMeasurement()) dBm")) }
        d.append(("Débit radio", decimal(w.transmitRate(), 0) + " Mbit/s"))
        if let c = w.wlanChannel() {
            let band = [CWChannelBand.band2GHz: " (2,4 GHz)", .band5GHz: " (5 GHz)", .band6GHz: " (6 GHz)"][c.channelBand] ?? ""
            d.append(("Canal", "\(c.channelNumber)\(band)"))
        }
        return Reading(level: v, raw: v, details: d)
    }

    private func ram() -> Reading? {
        var s = vm_statistics64()
        guard hostInfo(&s, { host_statistics64($0, HOST_VM_INFO64, $1, &$2) }) else { return nil }
        let page = Double(getpagesize()), total = Double(ProcessInfo.processInfo.physicalMemory)
        // Même définition que « Mémoire utilisée » : apps + câblée + compressée.
        let apps = max(0, Double(s.internal_page_count) - Double(s.purgeable_count)) * page
        let wired = Double(s.wire_count) * page, packed = Double(s.compressor_page_count) * page
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        let v = min(1, (apps + wired + packed) / total)
        let gib = { (b: Double) in decimal(b / 1_073_741_824) + " Go" }   // la mémoire se compte en base 2
        return Reading(level: v, raw: v, details: [
            ("Applis", gib(apps)), ("Réservée", gib(wired)), ("Compressée", gib(packed)),
            ("Échange disque", gib(Double(swap.xsu_used))), ("Utilisée", gib(apps + wired + packed)), ("Totale", gib(total))])
    }

    private func gpu() -> Reading? {
        var best: Reading?
        eachService("IOAccelerator") { e in
            guard let p = property(e, "PerformanceStatistics") as? [String: Any],
                  let u = (p["Device Utilization %"] ?? p["GPU Activity(%)"]) as? NSNumber else { return }
            let v = min(1, u.doubleValue / 100)
            if let b = best, b.raw >= v { return }
            var d: [Detail] = []
            if let name = property(e, "model") as? String { d.append(("Modèle", name)) }
            if let c = property(e, "gpu-core-count") as? NSNumber { d.append(("Cœurs", c.stringValue)) }
            if let x = p["Renderer Utilization %"] as? NSNumber { d.append(("Rendu", "\(x) %")) }
            if let x = p["Tiler Utilization %"] as? NSNumber { d.append(("Géométrie", "\(x) %")) }
            if let x = p["In use system memory"] as? NSNumber { d.append(("Mémoire", formatBytes(x.doubleValue))) }
            best = Reading(level: v, raw: v, details: d)
        }
        return best
    }

    /// Échelle logarithmique : 1 Ko/s = vide, `top` = plein.
    private func logLevel(_ v: Double, top: Double) -> Double { v > 1000 ? min(1, log10(v / 1000) / log10(top / 1000)) : 0 }

    private func net() -> Reading? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return nil }
        var down: UInt64 = 0, up: UInt64 = 0
        buf.withUnsafeBytes { p in
            var off = 0
            while off + MemoryLayout<if_msghdr>.size <= len {
                let h = p.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                guard h.ifm_msglen > 0 else { break }
                if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = p.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    // Interfaces physiques seulement : un VPN y repasse déjà.
                    if if_indextoname(UInt32(h2.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        down &+= h2.ifm_data.ifi_ibytes
                        up &+= h2.ifm_data.ifi_obytes
                    }
                }
                off += Int(h.ifm_msglen)
            }
        }
        let (d, u) = netRate.feed(down, up)
        return Reading(level: logLevel(d + u, top: 1e8), raw: d + u, details: [
            ("Réception", formatBytes(d) + "/s"), ("Envoi", formatBytes(u) + "/s"),
            ("Reçu (total)", formatBytes(Double(down))), ("Envoyé (total)", formatBytes(Double(up)))] + addresses(),
            text: "↓ \(formatBytes(d))/s\n↑ \(formatBytes(u))/s",
            split: (logLevel(d, top: 1e8), logLevel(u, top: 1e8)))
    }

    private func addresses() -> [Detail] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [Detail] = []
        var p = list
        while let a = p?.pointee {
            p = a.ifa_next
            guard let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: a.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if name.hasPrefix("en"), getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(("IP \(name)", String(cString: host)))
            }
        }
        return Array(out.prefix(2))
    }

    private func disk() -> Reading? {
        let now = ProcessInfo.processInfo.systemUptime
        if space == nil || now - space!.read > 30 {
            let v = try? URL(fileURLWithPath: NSHomeDirectory())
                .resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            guard let t = v?.volumeTotalCapacity, t > 0, let f = v?.volumeAvailableCapacityForImportantUsage else { return nil }
            space = (now, Double(t), Double(f))
        }
        let s = space!, used = max(0, s.total - s.free)
        return Reading(level: used / s.total, raw: used / s.total, details: [
            ("Utilisé", formatBytes(used)), ("Libre", formatBytes(s.free)), ("Capacité", formatBytes(s.total))])   // lus par la barre du panneau
    }

    private func io() -> Reading? {
        var read: UInt64 = 0, written: UInt64 = 0
        eachService("IOBlockStorageDriver") { e in
            guard let s = property(e, "Statistics") as? [String: Any] else { return }
            read &+= (s["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written &+= (s["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        let (r, w) = ioRate.feed(read, written)
        return Reading(level: logLevel(r + w, top: 3e9), raw: r + w, details: [
            ("Lecture", formatBytes(r) + "/s"), ("Écriture", formatBytes(w) + "/s"),
            ("Lu (total)", formatBytes(Double(read))), ("Écrit (total)", formatBytes(Double(written)))])
    }

    private func battery() -> Reading? {
        var out: Reading?
        eachService("AppleSmartBattery") { e in
            let nested = property(e, "BatteryData") as? [String: Any]   // selon la version de macOS
            func num(_ k: String) -> Double? { ((property(e, k) ?? nested?[k]) as? NSNumber)?.doubleValue }
            guard property(e, "BatteryInstalled") as? Bool != false,
                  let cur = num("CurrentCapacity"), let cap = num("MaxCapacity"), cap > 0 else { return }
            let plugged = property(e, "ExternalConnected") as? Bool ?? false
            let charging = property(e, "IsCharging") as? Bool ?? false
            var d: [Detail] = [("État", charging ? "En charge" : plugged ? "Sur secteur" : "Sur batterie")]
            if let t = num("TimeRemaining"), t > 0, t < 6000, charging || !plugged {
                d.append((charging ? "Pleine dans" : "Autonomie", duration(t * 60)))
            }
            if let full = num("NominalChargeCapacity") ?? num("AppleRawMaxCapacity"), let design = num("DesignCapacity"), design > 0 {
                d.append(("Santé", percent(min(1, full / design))))
            }
            if let c = num("CycleCount") { d.append(("Cycles", decimal(c, 0))) }
            if let a = (property(e, "Amperage") as? NSNumber)?.int64Value, let v = num("Voltage") {
                d.append((a >= 0 ? "Charge" : "Décharge", decimal(abs(Double(a)) * v / 1e6) + " W"))
            }
            if let t = num("Temperature") { d.append(("Température", decimal(t / 100) + " °C")) }
            out = Reading(level: min(1, cur / cap), raw: min(1, cur / cap), details: d)
        }
        return out
    }
}
