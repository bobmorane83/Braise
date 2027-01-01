import CoreWLAN
import Foundation
import IOKit

enum Metric: String, CaseIterable {
    case cpu, gpu, ram, net, band, wifi, disk, io, battery, temp, fan, power, backup

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return tr("Mémoire", "Memory")
        case .net: return tr("Données", "Data")
        case .band: return tr("Bande passante", "Bandwidth")
        case .wifi: return "Wi-Fi"
        case .disk: return tr("Stockage", "Storage")
        case .io: return tr("Lecture/écriture", "Read/write")
        case .battery: return tr("Batterie", "Battery")
        case .temp: return tr("Température", "Temperature")
        case .fan: return tr("Ventilateurs", "Fans")
        case .power: return tr("Consommation", "Power")
        case .backup: return "Time Machine"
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
        case .io: return tr("E/S", "I/O")
        case .battery: return "BAT"
        case .temp: return "TEMP"
        case .fan: return tr("VENT", "FAN")
        case .power: return "WATT"
        case .backup: return "TM"
        }
    }
    /// Valeur la plus large possible : sert à réserver une place fixe dans la barre.
    var widest: String {
        switch self {
        case .net, .io: return tr("999 Mo/s", "999 MB/s")
        case .band: return tr("↓ 999 Mo/s\n↑ 999 Mo/s", "↓ 999 MB/s\n↑ 999 MB/s")
        case .temp: return "100 °C"
        case .fan: return tr("9999 tr/min", "9999 rpm")
        case .power: return tr("199,9 W", "199.9 W")
        case .backup: return "59 min"
        default: return tr("100 %", "100%")
        }
    }
    /// Même rôle en mode compact : débits abrégés, et consommation courante d'un portable (au-delà, le texte rétrécit).
    var widestCompact: String { self == .power ? tr("99,9 W", "99.9 W") : Self.abridged(widest) }
    /// « 12 Mo/s » → « 12 M ».
    static func abridged(_ s: String) -> String {
        s.replacingOccurrences(of: " ([KMGT])[oB]/s", with: " $1", options: .regularExpression).replacingOccurrences(of: "/s", with: "")
    }
    /// Icônes proposées à la place du libellé (symboles de macOS) ; la première sert au mode Automatique.
    var icons: [(symbol: String, name: String)] {
        switch self {
        case .cpu: return [("cpu", tr("Puce", "Chip")), ("speedometer", tr("Compteur", "Gauge")), ("waveform.path.ecg", tr("Pouls", "Pulse"))]
        case .gpu: return [("display", tr("Écran", "Display")), ("cube", "Cube"), ("paintbrush", tr("Pinceau", "Brush"))]
        case .ram: return [("memorychip", tr("Barrette", "Module")), ("square.stack.3d.up", tr("Couches", "Layers")), ("brain", tr("Cerveau", "Brain"))]
        case .net: return [("network", tr("Réseau", "Network")), ("globe", "Globe"), ("antenna.radiowaves.left.and.right", tr("Antenne", "Antenna"))]
        case .band: return [("arrow.up.arrow.down", tr("Flèches", "Arrows")), ("network", tr("Réseau", "Network")), ("speedometer", tr("Compteur", "Gauge"))]
        case .wifi: return [("wifi", tr("Ondes", "Waves"))]   // dessinée par Braise : les arcs suivent la réception
        case .disk: return [("internaldrive", tr("Disque", "Disk")), ("externaldrive", tr("Boîtier", "Enclosure")), ("cylinder", tr("Cylindre", "Cylinder"))]
        case .io: return [("arrow.left.arrow.right", tr("Échange", "Exchange")), ("square.and.pencil", tr("Crayon", "Pencil")), ("doc.on.doc", "Documents")]
        case .battery: return [("battery.100", tr("Pile", "Battery")), ("powerplug", tr("Prise", "Plug")), ("heart", tr("Cœur", "Heart"))]
        case .temp: return [("thermometer", tr("Thermomètre", "Thermometer")), ("flame", tr("Flamme", "Flame")), ("sun.max", tr("Soleil", "Sun"))]
        case .fan: return [("fanblades", tr("Hélice", "Fan")), ("wind", tr("Vent", "Wind")), ("tornado", tr("Tornade", "Tornado"))]
        case .power: return [("bolt", tr("Éclair", "Bolt")), ("powerplug", tr("Prise", "Plug")), ("leaf", tr("Feuille", "Leaf"))]
        case .backup: return [("clock.arrow.circlepath", tr("Horloge", "Clock")), ("externaldrive.badge.timemachine", tr("Disque", "Disk")), ("lifepreserver", tr("Bouée", "Life ring"))]
        }
    }
    /// macOS permet d'attribuer cette mesure à des applis.
    var hasApps: Bool { [.cpu, .gpu, .ram, .net, .band, .io].contains(self) }
    /// La bande passante occupe déjà deux lignes : pas de place pour un libellé au-dessus.
    var canStack: Bool { self != .band }
    /// Ce que la bulle précise à côté de la valeur.
    var bubbleHint: String {
        switch self {
        case .wifi: return tr("point d'accès", "access point")
        case .disk: return tr("espace libre", "free space")
        case .battery: return tr("état et autonomie", "status and time left")
        case .temp: return tr("pression thermique", "thermal pressure")
        case .fan: return tr("part du maximum", "share of maximum")
        case .power: return tr("source d'énergie", "power source")
        case .backup: return tr("disque ou étape", "disk or step")
        default: return tr("appli la plus gourmande", "top app")
        }
    }
    /// Unité du seuil de l'option Alerte.
    var alert: AlertScale {
        switch self {
        case .net, .band, .io: return AlertScale(factor: 1e-6, digits: nil, range: 0...10_000, step: 1, low: 1, high: self == .io ? 100 : 10, unit: tr("Mo/s", "MB/s"))
        // Le reste en Go parle plus qu'un pourcentage, qui dépend de la taille du disque.
        case .disk: return AlertScale(factor: 1e-9, digits: nil, range: 0...100_000, step: 10, low: 50, high: 500, unit: tr("Go", "GB"))
        case .wifi: return AlertScale(factor: 1, digits: 0, range: -100...0, step: 1, low: -75, high: -50, unit: "dBm")
        case .temp: return AlertScale(factor: 1, digits: 0, range: 0...150, step: 1, low: 20, high: 80, unit: "°C")
        case .fan: return AlertScale(factor: 1, digits: 0, range: 0...10_000, step: 100, low: 1000, high: 4000, unit: tr("tr/min", "rpm"))
        case .power: return AlertScale(factor: 1, digits: 1, range: 0...500, step: 1, low: 5, high: 20, unit: "W")
        // Temps écoulé depuis la dernière sauvegarde.
        case .backup: return AlertScale(factor: 1 / 86_400, digits: 1, range: 0...3650, step: 1, low: 1, high: 10, unit: tr("j", "d"))
        default: return AlertScale(factor: 100, digits: 0, range: 0...100, step: 1, low: 20, high: 80, unit: "%")
        }
    }
    /// Une valeur basse est mauvais signe : les couleurs s'inversent.
    var lowIsHot: Bool { self == .battery || self == .wifi }
}

/// Seuil dans l'unité affichée. `factor` : de la mesure brute à cette unité ; `digits` : arrondi de l'affichage, pour comparer ce qu'on lit.
struct AlertScale {
    let factor: Double, digits: Int?, range: ClosedRange<Double>, step: Double, low: Double, high: Double, unit: String
    func clamp(_ v: Double) -> Double { min(range.upperBound, max(range.lowerBound, v)) }
    func value(_ raw: Double) -> Double {
        guard let digits else { return raw * factor }
        let k = pow(10, Double(digits))
        return (raw * factor * k).rounded() / k
    }
    func text(_ v: Double) -> String {
        var n = decimal(v, 3)
        while n.hasSuffix("0") { n.removeLast() }
        if n.hasSuffix(",") || n.hasSuffix(".") { n.removeLast() }
        return n + (unit == "%" ? tr(" %", "%") : " " + unit)
    }
    /// « 25 », « 25 % », « 1,5 » ; avec une autre unité d'octets, convertit : « 500 Ko/s » vaut 0,5 Mo/s, « 1 To » vaut 1000 Go. nil si ce n'est pas un nombre.
    func parse(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if let c = t.first, "-−".contains(c) { t = t.dropFirst().trimmingCharacters(in: .whitespaces) } else if range.upperBound > 0 { return positive(t) }
        // Échelle négative (dBm) : « 70 » veut dire -70.
        return range.upperBound > 0 ? nil : Double(t.prefix { $0.isASCII && $0.isNumber || $0 == "." }).map { clamp(-$0) }
    }
    private func positive(_ t: String) -> Double? {
        let digits = t.prefix { $0.isASCII && $0.isNumber || $0 == "." }, rest = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).uppercased()
        guard let v = Double(digits) else { return nil }
        let sizes = Array("KMGT")
        guard self.digits == nil, let own = unit.first.flatMap(sizes.firstIndex), let typed = rest.first.flatMap(sizes.firstIndex) else { return clamp(v) }
        return clamp(v * pow(1000, Double(typed - own)))
    }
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
    /// Mesure que l'option Alerte compare, si ce n'est pas `raw` : le plus rapide des deux sens (bande passante), l'espace libre (stockage), le signal en dBm (Wi-Fi), l'âge de la dernière sauvegarde (Time Machine).
    var watched: Double?
    /// Batterie : en charge.
    var charging = false
    /// Bande passante : qualité de la liaison, si l'option est active.
    var link: Link?
    /// Time Machine : sauvegarde en cours et disques.
    var backup: Backup?
    func display(_ m: Metric) -> String { text ?? formatValue(m, raw) }
    /// Ligne de la bulle pour une info sans appli : une précision, puis la valeur de la barre.
    func tip(_ m: Metric) -> (name: String, value: String) {
        let name: String
        switch m {
        case .disk: name = formatBytes(watched ?? 0) + tr(" libres", " free")
        case .battery:   // « Sur batterie · 3 h 12 »
            let left = details.first { [tr("Autonomie", "Time left"), tr("Pleine dans", "Full in")].contains($0.name) }
            name = ([details.first?.value] + [left?.value]).compactMap { $0 }.joined(separator: " · ")
        case .temp: name = details.last.map { tr("Pression ", "Pressure: ") + $0.value.lowercased() } ?? ""
        case .fan: name = raw < 1 ? tr("À l'arrêt", "Stopped") : percent(level) + tr(" du maximum", " of maximum")
        case .power: name = details.count > 1 ? tr("Sur secteur", "Plugged in") : tr("Mac entier", "Whole Mac")
        case .backup:
            guard let b = backup, !b.disks.isEmpty else { name = details.first?.value ?? ""; break }
            name = b.isRunning || b.request != nil ? b.step : b.latest?.name ?? tr("Jamais sauvegardé", "Never backed up")
        default: name = ""
        }
        return (name, display(m))
    }
}

func decimal(_ v: Double, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: tr(",", "."))
}
func percent(_ v: Double) -> String { decimal(v * 100, 0) + tr(" %", "%") }

func formatBytes(_ b: Double) -> String {
    let units = Language.current == .en ? ["B", "KB", "MB", "GB", "TB"] : ["o", "Ko", "Mo", "Go", "To"]
    var v = max(0, b), i = 0
    while v >= 999.5 && i < units.count - 1 { v /= 1000; i += 1 }
    return decimal(v, v < 9.95 && i > 1 ? 1 : 0) + " " + units[i]
}

func formatValue(_ m: Metric, _ raw: Double) -> String {
    switch m {
    case .net, .band, .io: return formatBytes(raw) + "/s"
    case .temp: return decimal(raw, 0) + " °C"
    case .fan: return decimal(raw, 0) + tr(" tr/min", " rpm")
    case .power: return decimal(raw) + " W"
    case .backup: return Backup.age(raw)
    default: return percent(raw)
    }
}

func duration(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m >= 1440 { return tr("\(m / 1440) j \(m % 1440 / 60) h", "\(m / 1440) d \(m % 1440 / 60) h") }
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
    let timeMachine = TimeMachine()
    var linkMode = LinkMode.off   // à modifier depuis la file de mesure
    private let store: UserDefaults
    private var usage: Usage, savedAt: TimeInterval = 0
    private let boot: String

    init(store: UserDefaults) {
        self.store = store
        var id = [CChar](repeating: 0, count: 64), n = 64
        sysctlbyname("kern.bootsessionuuid", &id, &n, nil, 0)
        boot = String(cString: id)
        usage = Usage(store.dictionary(forKey: "usage")) ?? Usage(since: Self.booted)
    }
    static var booted: Date {
        var t = timeval(), size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &t, &size, nil, 0)
        return Date(timeIntervalSince1970: Double(t.tv_sec))
    }
    // Comme `sample`, à appeler depuis la file de mesure.
    var usageStart: Date { usage.since }
    func resetUsage() { usage.reset(); saveUsage() }
    func saveUsage() {
        store.set(usage.saved, forKey: "usage")
        savedAt = ProcessInfo.processInfo.systemUptime
    }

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
                // La fiche montre ce qui a été consommé ; le débit du moment est déjà sur la tuile.
                out[m]?.details = [(tr("Reçu", "Received"), formatBytes(Double(usage.down))), (tr("Envoyé", "Sent"), formatBytes(Double(usage.up))),
                                   (tr("Total", "Total"), formatBytes(Double(usage.down) + Double(usage.up))), (tr("Depuis", "Since"), usage.start)]
                    + (network?.details.filter { $0.name.hasPrefix("IP") } ?? [])
                out[m]?.text = nil
                out[m]?.split = nil
                out[m]?.watched = nil   // ici, le total des deux sens
            case .band:
                out[m] = network
                if let l = probe.sample(linkMode), let n = network {
                    // Six lignes au plus : les totaux restent visibles dans « Données ».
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
            case .backup: out[m] = timeMachine.sample()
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
        let v = min(1, u + s)
        return Reading(level: v, raw: v, details: [
            (tr("Applis", "Apps"), percent(u)), (tr("Système", "System"), percent(s)),
            (tr("Charge 1 min", "Load, 1 min"), decimal(load[0], 2)), (tr("Charge 15 min", "Load, 15 min"), decimal(load[2], 2)),
            (tr("Cœurs", "Cores"), "\(ProcessInfo.processInfo.activeProcessorCount)"),
            (tr("Allumé depuis", "Uptime"), duration(Date().timeIntervalSince(Self.booted)))])
    }

    /// Réception : -100 dBm = 0 %, -50 dBm = 100 %. Absente seulement si ce Mac n'a pas de Wi-Fi.
    static func reception(_ dBm: Double) -> Double { min(1, max(0.01, (dBm + 100) / 50)) }
    /// Arcs allumés, aux mêmes seuils que la qualité de liaison (-65, -75, puis -85 dBm) ; nil = non connecté.
    static func arcs(_ level: Double) -> Int? { level <= 0 ? nil : level >= 0.7 ? 3 : level >= 0.5 ? 2 : level >= 0.3 ? 1 : 0 }

    private func wifi() -> Reading? {
        guard let w = CWWiFiClient.shared().interface() else { return nil }
        guard w.powerOn(), w.rssiValue() < 0 else {
            signals = []
            return Reading(level: 0, raw: 0, details: [(tr("État", "Status"), w.powerOn() ? tr("Non connecté", "Not connected") : tr("Désactivé", "Off"))], text: "–", watched: -100)   // sans signal : sous tout seuil
        }
        signals = (signals + [Double(w.rssiValue())]).suffix(3)   // lissé : les arcs ne clignotent pas
        let mean = signals.reduce(0, +) / Double(signals.count), v = Self.reception(mean)
        var d: [Detail] = [(tr("Réception", "Reception"), Quality.signal(mean).title), ("Signal", decimal(mean, 0) + " dBm")]
        if w.noiseMeasurement() < 0 { d.append((tr("Bruit", "Noise"), "\(w.noiseMeasurement()) dBm")) }
        d.append((tr("Débit radio", "Link speed"), decimal(w.transmitRate(), 0) + " Mbit/s"))
        if let c = w.wlanChannel() {
            let band = [CWChannelBand.band2GHz: tr(" (2,4 GHz)", " (2.4 GHz)"), .band5GHz: " (5 GHz)", .band6GHz: " (6 GHz)"][c.channelBand] ?? ""
            d.append((tr("Canal", "Channel"), "\(c.channelNumber)\(band)"))
        }
        return Reading(level: v, raw: v, details: d, watched: mean)
    }

    private func ram() -> Reading? {
        var s = vm_statistics64()
        guard hostInfo(&s, { host_statistics64($0, HOST_VM_INFO64, $1, &$2) }) else { return nil }
        let page = Double(vm_kernel_page_size), total = Double(ProcessInfo.processInfo.physicalMemory)
        // Même définition que « Mémoire utilisée » : apps + câblée + compressée.
        let apps = max(0, Double(s.internal_page_count) - Double(s.purgeable_count)) * page
        let wired = Double(s.wire_count) * page, packed = Double(s.compressor_page_count) * page
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        let v = min(1, (apps + wired + packed) / total)
        let gib = { (b: Double) in decimal(b / 1_073_741_824) + tr(" Go", " GB") }   // la mémoire se compte en base 2
        return Reading(level: v, raw: v, details: [
            (tr("Applis", "Apps"), gib(apps)), (tr("Réservée", "Wired"), gib(wired)), (tr("Compressée", "Compressed"), gib(packed)),
            (tr("Échange disque", "Swap"), gib(Double(swap.xsu_used))), (tr("Utilisée", "Used"), gib(apps + wired + packed)), (tr("Totale", "Total"), gib(total))])
    }

    private func gpu() -> Reading? {
        var best: Reading?
        eachService("IOAccelerator") { e in
            guard let p = property(e, "PerformanceStatistics") as? [String: Any],
                  let u = (p["Device Utilization %"] ?? p["GPU Activity(%)"]) as? NSNumber else { return }
            let v = min(1, u.doubleValue / 100)
            if let b = best, b.raw >= v { return }
            var d: [Detail] = []
            if let name = property(e, "model") as? String { d.append((tr("Modèle", "Model"), name)) }
            if let c = property(e, "gpu-core-count") as? NSNumber { d.append((tr("Cœurs", "Cores"), c.stringValue)) }
            if let x = p["Renderer Utilization %"] as? NSNumber { d.append((tr("Rendu", "Renderer"), tr("\(x) %", "\(x)%"))) }
            if let x = p["Tiler Utilization %"] as? NSNumber { d.append((tr("Géométrie", "Tiler"), tr("\(x) %", "\(x)%"))) }
            if let x = p["In use system memory"] as? NSNumber { d.append((tr("Mémoire", "Memory"), formatBytes(x.doubleValue))) }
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
        var down: UInt64 = 0, up: UInt64 = 0, counters: Usage.Counters = [:]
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
                        counters[String(cString: name)] = [h2.ifm_data.ifi_ibytes, h2.ifm_data.ifi_obytes]
                    }
                }
                off += Int(h.ifm_msglen)
            }
        }
        let (d, u) = netRate.feed(down, up)
        usage.feed(counters, boot: boot)
        if ProcessInfo.processInfo.systemUptime - savedAt > 30 { saveUsage() }
        return Reading(level: logLevel(d + u, top: 1e8), raw: d + u, details: [
            (tr("Réception", "Download"), formatBytes(d) + "/s"), (tr("Envoi", "Upload"), formatBytes(u) + "/s"),
            (tr("Reçu (total)", "Received (total)"), formatBytes(Double(usage.down))), (tr("Envoyé (total)", "Sent (total)"), formatBytes(Double(usage.up)))] + addresses(),
            text: "↓ \(formatBytes(d))/s\n↑ \(formatBytes(u))/s",
            split: (logLevel(d, top: 1e8), logLevel(u, top: 1e8)), watched: max(d, u))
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
            (tr("Utilisé", "Used"), formatBytes(used)), (tr("Libre", "Free"), formatBytes(s.free)), (tr("Capacité", "Capacity"), formatBytes(s.total))], watched: s.free)   // lus par la barre du panneau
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
            (tr("Lecture", "Read"), formatBytes(r) + "/s"), (tr("Écriture", "Write"), formatBytes(w) + "/s"),
            (tr("Lu (total)", "Read (total)"), formatBytes(Double(read))), (tr("Écrit (total)", "Written (total)"), formatBytes(Double(written)))])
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
            var d: [Detail] = [(tr("État", "Status"), charging ? tr("En charge", "Charging") : plugged ? tr("Sur secteur", "Plugged in") : tr("Sur batterie", "On battery"))]
            if let t = num("TimeRemaining"), t > 0, t < 6000, charging || !plugged {
                d.append((charging ? tr("Pleine dans", "Full in") : tr("Autonomie", "Time left"), duration(t * 60)))
            }
            // Sur un Mac Intel, MaxCapacity est en mAh ; ailleurs, c'est toujours 100.
            if let full = num("NominalChargeCapacity") ?? num("AppleRawMaxCapacity") ?? (cap > 100 ? cap : nil), let design = num("DesignCapacity"), design > 0 {
                d.append((tr("Santé", "Health"), percent(min(1, full / design))))
            }
            if let c = num("CycleCount") { d.append(("Cycles", decimal(c, 0))) }
            if let a = (property(e, "Amperage") as? NSNumber)?.int64Value, let v = num("Voltage") {
                d.append((a >= 0 ? tr("Charge", "Charge rate") : tr("Décharge", "Discharge rate"), decimal(abs(Double(a)) * v / 1e6) + " W"))
            }
            if let t = num("Temperature") { d.append((tr("Température", "Temperature"), decimal(t / 100) + " °C")) }
            out = Reading(level: min(1, cur / cap), raw: min(1, cur / cap), details: d, charging: charging)
        }
        return out
    }
}
