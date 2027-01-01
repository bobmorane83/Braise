import Foundation
import IOKit

/// Températures (capteurs HID sur Apple Silicon, SMC sur Intel), ventilateurs et puissance (SMC).
/// Ces interfaces ne sont pas documentées par Apple : tout échec rend simplement la mesure indisponible.
final class Sensors {
    private var smc: io_connect_t = 0
    private typealias Obj = Unmanaged<AnyObject>
    private typealias Create = @convention(c) (CFAllocator?) -> Obj?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Prop = @convention(c) (AnyObject, CFString) -> Obj?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Obj?
    private typealias Float = @convention(c) (AnyObject, Int32) -> Double
    private var client: AnyObject?
    private var probes: [(name: String, service: AnyObject)] = []
    private var event: Event?, float: Float?

    init() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        if s != 0 {
            IOServiceOpen(s, mach_task_self_, 0, &smc)
            IOObjectRelease(s)
        }
        guard let lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return }
        func load<T>(_ n: String, _: T.Type) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: T.self) } }
        guard let create = load("IOHIDEventSystemClientCreate", Create.self),
              let match = load("IOHIDEventSystemClientSetMatching", Match.self),
              let services = load("IOHIDEventSystemClientCopyServices", Services.self),
              let prop = load("IOHIDServiceClientCopyProperty", Prop.self),
              let c = create(nil)?.takeRetainedValue() else { return }
        event = load("IOHIDServiceClientCopyEvent", Event.self)
        float = load("IOHIDEventGetFloatValue", Float.self)
        client = c
        match(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        for s in (services(c)?.takeRetainedValue() as? [AnyObject]) ?? [] {
            if let n = prop(s, "Product" as CFString)?.takeRetainedValue() as? String { probes.append((n, s)) }
        }
    }
    deinit { if smc != 0 { IOServiceClose(smc) } }

    func temperature() -> Reading? {
        var chip: [Double] = [], ssd: [Double] = [], batt: [Double] = []
        if let event, let float {
            for p in probes {
                guard let e = event(p.service, 15, 0, 0)?.takeRetainedValue() else { continue }
                let t = float(e, 15 << 16), n = p.name.lowercased()
                guard t > 5, t < 130 else { continue }
                if n.contains("nand") { ssd.append(t) }
                else if n.contains("battery") { batt.append(t) }
                else if n.contains("tdie") || n.contains("acc mtr") || n.contains("soc mtr") || n.contains("gpu mtr") { chip.append(t) }
            }
        }
        // Mac Intel : ces capteurs-là passent par le SMC, et leurs noms changent d'un modèle à l'autre.
        if chip.isEmpty {
            func smc(_ keys: [String]) -> [Double] { keys.compactMap(read).filter { $0 > 5 && $0 < 130 } }
            chip = smc(["TC0P", "TC0D", "TC0E", "TC0F", "TC0H", "TCAD", "TCXC"] + (0...9).map { "TC\($0)C" })
            if batt.isEmpty { batt = smc(["TB0T", "TB1T", "TB2T"]) }
        }
        guard let hot = chip.max() else { return nil }
        let mean = { (a: [Double]) in a.reduce(0, +) / Double(a.count) }
        var d: [Detail] = [(tr("Puce, point chaud", "Chip, hottest"), decimal(hot) + " °C"), (tr("Puce, moyenne", "Chip, average"), decimal(mean(chip)) + " °C")]
        if !ssd.isEmpty { d.append((tr("Stockage", "Storage"), decimal(mean(ssd)) + " °C")) }
        if !batt.isEmpty { d.append((tr("Batterie", "Battery"), decimal(mean(batt)) + " °C")) }
        let state: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: state = tr("Normale", "Normal")
        case .fair: state = tr("Légère", "Light")
        case .serious: state = tr("Élevée", "High")
        default: state = tr("Critique", "Critical")
        }
        d.append((tr("Pression thermique", "Thermal pressure"), state))
        return Reading(level: min(1, max(0, (hot - 30) / 70)), raw: hot, details: d)
    }

    func fans() -> Reading? {
        guard let n = read("FNum"), n >= 1, n < 10 else { return nil }
        var d: [Detail] = [], speed = 0.0, level = 0.0
        for i in 0..<Int(n) {
            guard let v = read("F\(i)Ac") else { continue }
            speed = max(speed, v)
            d.append((tr("Ventilateur \(i + 1)", "Fan \(i + 1)"), formatValue(.fan, v)))
            if let top = read("F\(i)Mx"), top > 0 {
                level = max(level, v / top)
                d.append(("Maximum \(i + 1)", formatValue(.fan, top)))
            }
        }
        return d.isEmpty ? nil : Reading(level: min(1, level), raw: speed, details: d)
    }

    func power() -> Reading? {
        guard let w = read("PSTR"), w > 0, w < 2000 else { return nil }
        var d: [Detail] = [(tr("Mac entier", "Whole Mac"), decimal(w) + " W")]
        if let a = read("PDTR"), a > 0.1 { d.append((tr("Fournie par le secteur", "From the mains"), decimal(a) + " W")) }
        return Reading(level: min(1, w / 60), raw: w, details: d)
    }

    // MARK: SMC — structure de 80 octets échangée avec le pilote

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 80), size = 80
        guard smc != 0, IOConnectCallStructMethod(smc, 2, input, 80, &out, &size) == KERN_SUCCESS, out[40] == 0 else { return nil }
        return out
    }

    private func read(_ key: String) -> Double? {
        var req = [UInt8](repeating: 0, count: 80)
        req.replaceSubrange(0..<4, with: key.utf8.reversed())
        req[42] = 9   // description de la clé
        guard let info = call(req) else { return nil }
        req.replaceSubrange(28..<32, with: info[28..<32])
        req[42] = 5   // lecture
        guard let r = call(req) else { return nil }
        return Self.decode(String(decoding: info[32..<36].reversed(), as: UTF8.self), Array(r[48..<52]))
    }
    /// Valeur du SMC selon son type. Les Mac Intel emploient surtout des nombres à virgule fixe : « sp78 » a 7 bits entiers et 8 décimaux, « fpe2 » 14 et 2.
    static func decode(_ type: String, _ b: [UInt8]) -> Double? {
        let be = UInt16(b[0]) << 8 | UInt16(b[1])
        switch type {
        case "flt ":
            let bits = b.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
            let v = Double(Swift.Float(bitPattern: bits))
            return v.isFinite ? v : nil
        case "ui8 ": return Double(b[0])
        case "ui16": return Double(be)
        default:
            guard let bits = type.last?.hexDigitValue, type.count == 4 else { return nil }
            if type.hasPrefix("sp") { return Double(Int16(bitPattern: be)) / Double(1 << bits) }
            return type.hasPrefix("fp") ? Double(be) / Double(1 << bits) : nil
        }
    }
}
