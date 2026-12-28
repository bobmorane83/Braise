import Foundation
import IOKit

struct AppUsage {
    let name: String, path: String, value: Double
    var split: (down: Double, up: Double)?   // volumes consommés, fiche Données
    func text(_ m: Metric) -> String {
        if let s = split { return "↓ \(formatBytes(s.down))  ↑ \(formatBytes(s.up))" }
        switch m {
        case .ram: return formatBytes(value)
        case .net, .band, .io: return formatValue(m, value)
        default: return decimal(value * 100) + tr(" %", "%")
        }
    }
}

/// Répartition par application. Une instance par usage : panneau ouvert, et bulle au survol.
final class AppSampler {
    private var last: [Metric: (time: TimeInterval, counters: [pid_t: Double])] = [:]
    private var paths: [pid_t: String] = [:]
    private let tick: Double = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom)
    }()

    func reset() { last = [:]; paths = [:] }

    /// nil = il manque encore une première mesure pour calculer un débit.
    func top(_ m: Metric, count: Int = 5) -> [AppUsage]? {
        var perPid: [pid_t: Double]
        if m == .ram {
            perPid = usage { Double($0.ri_phys_footprint) }
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            let counters: [pid_t: Double]
            switch m {
            case .cpu: counters = usage { Double($0.ri_user_time &+ $0.ri_system_time) * self.tick / 1e9 }
            case .gpu: counters = gpuSeconds()
            case .io: counters = usage { Double($0.ri_diskio_bytesread &+ $0.ri_diskio_byteswritten) }
            default: counters = netBytes()
            }
            let prev = last[m]
            last[m] = (now, counters)
            guard let p = prev, now > p.time else { return nil }
            perPid = [:]
            for (pid, v) in counters {
                if let old = p.counters[pid], v > old { perPid[pid] = (v - old) / (now - p.time) }
            }
            if m == .cpu {   // en part de la machine entière, comme le total
                let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
                perPid = perPid.mapValues { $0 / cores }
            }
        }
        var groups: [String: Double] = [:]
        for (pid, v) in perPid where v > 0 {
            if let path = owner(pid) { groups[path, default: 0] += v }
        }
        return groups.sorted { $0.value > $1.value }.prefix(count).map {
            AppUsage(name: Self.title($0.key), path: $0.key, value: $0.value)
        }
    }

    static func title(_ path: String) -> String {
        let file = (path as NSString).lastPathComponent
        return file.hasSuffix(".app") ? String(file.dropLast(4)) : file
    }
    private func owner(_ pid: pid_t) -> String? {
        if let p = paths[pid] { return p }
        paths[pid] = Self.appPath(pid)
        return paths[pid]
    }
    /// Rattache un processus auxiliaire à l'app la plus englobante de son chemin.
    static func appPath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        var path = String(cString: buf)
        if let r = path.range(of: ".app/") { path = String(path[..<r.lowerBound]) + ".app" }
        return path
    }

    private func usage(_ f: (rusage_info_v4) -> Double) -> [pid_t: Double] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var out: [pid_t: Double] = [:]
        for pid in pids.prefix(Int(max(0, n))) where pid > 0 {
            var r = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &r) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            if ok == 0 { out[pid] = f(r) }
        }
        return out
    }

    private func gpuSeconds() -> [pid_t: Double] {
        var out: [pid_t: Double] = [:]
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS
        else { return out }
        defer { IOObjectRelease(it) }
        while case let gpu = IOIteratorNext(it), gpu != 0 {
            defer { IOObjectRelease(gpu) }
            var kids: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &kids) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(kids) }
            while case let c = IOIteratorNext(kids), c != 0 {
                defer { IOObjectRelease(c) }
                // Format : "pid 123, NomDuProcessus"
                guard let who = IORegistryEntryCreateCFProperty(c, "IOUserClientCreator" as CFString, nil, 0)?
                        .takeRetainedValue() as? String,
                      let pid = pid_t(who.dropFirst(4).prefix { $0.isNumber }),
                      let use = IORegistryEntryCreateCFProperty(c, "AppUsage" as CFString, nil, 0)?
                        .takeRetainedValue() as? [[String: Any]] else { continue }
                for u in use { out[pid, default: 0] += ((u["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) / 1e9 }
            }
        }
        return out
    }

    private func netBytes() -> [pid_t: Double] {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        p.arguments = ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var out: [pid_t: Double] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 3, let id = f[0].split(separator: ".").last, let pid = pid_t(id),
                  let i = Double(f[1]), let o = Double(f[2]) else { continue }
            out[pid, default: 0] += i + o
        }
        return out
    }
}
