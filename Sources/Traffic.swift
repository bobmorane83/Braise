import Foundation

/// Données consommées par chaque appli depuis la dernière remise à zéro.
/// `nettop` reste ouvert en continu : un relevé ponctuel ne voit pas les connexions déjà refermées.
final class AppTraffic {
    private let store: UserDefaults
    private let queue = DispatchQueue(label: "braise.traffic", qos: .utility)   // protège tout ce qui suit
    private var totals: [String: [UInt64]] = [:]   // chemin de l'app → [reçu, envoyé]
    private var since: Date
    private var seen: [String: (volume: [UInt64], round: Int)] = [:], owners: [String: String] = [:]   // clé : « nom.pid »
    private var burst: [String: Double] = [:], bursts: [(volumes: [String: Double], seconds: Double)] = [], burstAt: TimeInterval = 0   // débits récents
    private var shared: [UInt64]?   // plus haut compteur vu chez launchd et bootpd
    private var round = 0, rest: [UInt8] = [], savedAt: TimeInterval = 0
    private var pid: pid_t = 0, reader: DispatchSourceRead?, watcher: DispatchSourceProcess?, stopped = false

    init(store: UserDefaults) {
        self.store = store
        let d = store.dictionary(forKey: "usage.apps")
        since = d?["since"] as? Date ?? Date()
        totals = (d?["totals"] as? [String: [NSNumber]] ?? [:]).mapValues { $0.map(\.uint64Value) }.filter { $0.value.count == 2 }
    }

    func start() { queue.async { self.launch() } }
    /// Par un tube, `nettop` retient ses relevés : il lui faut un terminal. C'est son terminal de contrôle,
    /// pour que macOS l'arrête (SIGHUP) si Braise disparaît sans prévenir ; sinon il tournerait à vide.
    private func launch() {
        guard !stopped else { return }
        var master: Int32 = -1, slave: Int32 = -1, name = [CChar](repeating: 0, count: 128)
        guard openpty(&master, &slave, &name, nil, nil) == 0 else { return retry() }
        var how: posix_spawnattr_t?
        posix_spawnattr_init(&how)
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        // Le shell ouvre le terminal une fois dans sa propre session, ce qui l'y rattache, puis cède la place à nettop.
        // Interfaces physiques seulement, comme le total : un VPN y repasse déjà.
        let tty = String(cString: name)
        let order = "exec /usr/bin/nettop -P -L 0 -s 2 -x -n -t wifi -t wired -J bytes_in,bytes_out <\(tty) >\(tty) 2>/dev/null"
        var argv = ["sh", "-c", order].map { strdup($0) } + [nil], child: pid_t = 0
        let failed = posix_spawn(&child, "/bin/sh", nil, &how, &argv, environ)
        argv.forEach { free($0) }
        posix_spawnattr_destroy(&how)
        guard failed == 0 else { close(master); close(slave); return retry() }
        (seen, shared, round, rest, pid, bursts) = ([:], nil, 0, [], child, [])
        let source = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        source.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 65536)
            let n = read(master, &buf, buf.count)
            if n > 0 { self?.receive(buf[..<n]) }
        }
        source.setCancelHandler { close(master); close(slave) }
        let end = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: queue)
        end.setEventHandler { [weak self] in
            var status: Int32 = 0
            waitpid(child, &status, 0)
            end.cancel()
            source.cancel()
            self?.pid = 0
            self?.retry()
        }
        source.resume()
        end.resume()
        (reader, watcher) = (source, end)
    }
    private func retry() { queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.launch() } }
    func stop() {
        queue.sync {
            stopped = true
            if pid > 0 { kill(pid, SIGTERM) }
            save()
        }
    }

    /// En octets : une lecture peut s'arrêter au milieu d'une lettre accentuée. Seules les lignes entières deviennent du texte.
    private func receive(_ bytes: some Sequence<UInt8>) {
        rest += bytes
        guard let end = rest.lastIndex(of: 10) else { return }
        let lines = rest[..<end].split(separator: 10)
        rest = Array(rest[(end + 1)...])
        for l in lines { feed(String(decoding: l.filter { $0 != 13 }, as: UTF8.self)) }
        if ProcessInfo.processInfo.systemUptime - savedAt > 30 { forgetEnded(); save() }
    }
    /// Oublie les processus terminés, une fois que nettop ne les cite plus : les oublier plus tôt les ferait compter deux fois.
    private func forgetEnded() {
        for (who, s) in seen where s.round < round - 1 {
            guard let dot = who.lastIndex(of: "."), let p = pid_t(who[dot...].dropFirst()), kill(p, 0) != 0, errno == ESRCH else { continue }
            seen[who] = nil
            owners[who] = nil
        }
    }
    /// « Nom.pid,reçu,envoyé, » ; une ligne d'en-tête ouvre chaque relevé.
    private func feed(_ line: String) {
        let f = line.components(separatedBy: ",")
        guard f.count >= 4 else { return }
        if f[1] == "bytes_in" { round += 1; closeBurst(); return }
        guard let i = UInt64(f[f.count - 3]), let o = UInt64(f[f.count - 2]) else { return }
        let who = f[..<(f.count - 3)].joined(separator: ","), old = seen[who]?.volume
        seen[who] = ([i, o], round)
        let d: UInt64, u: UInt64
        if ["launchd", "bootpd"].contains(who[..<(who.lastIndex(of: ".") ?? who.endIndex)]) {
            // launchd prête son port à bootpd, qui s'arrête et renaît : chacun reprend le compteur du précédent.
            // Seul ce qui dépasse le plus haut déjà vu est nouveau.
            guard i > 0 || o > 0 else { return }
            let high = shared ?? [i, o]
            (d, u) = (i - min(i, high[0]), o - min(o, high[1]))
            shared = [max(i, high[0]), max(o, high[1])]
        } else {
            // Le premier relevé contient le passé des connexions déjà ouvertes : il sert de point de départ.
            guard round > 1 else { return }
            d = i >= old?[0] ?? 0 ? i - (old?[0] ?? 0) : i
            u = o >= old?[1] ?? 0 ? o - (old?[1] ?? 0) : o
        }
        guard d + u > 0 else { return }
        let path = owner(who), t = totals[path] ?? [0, 0]
        totals[path] = [t[0] &+ d, t[1] &+ u]
        burst[path, default: 0] += Double(d) + Double(u)
    }
    private func closeBurst() {
        let now = ProcessInfo.processInfo.systemUptime
        if round > 2 { bursts = (bursts + [(burst, now - burstAt)]).suffix(3) }   // moyenne sur 6 secondes environ
        (burst, burstAt) = ([:], now)
    }
    /// Débits du moment ; nil = pas encore de relevé complet.
    func rates(count: Int) -> [AppUsage]? {
        queue.sync {
            let time = bursts.reduce(0) { $0 + $1.seconds }
            guard time > 0 else { return nil }
            var sum: [String: Double] = [:]
            for b in bursts { sum.merge(b.volumes, uniquingKeysWith: +) }
            return sum.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(count).map { AppUsage(name: AppSampler.title($0.key), path: $0.key, value: $0.value / time) }
        }
    }
    private func owner(_ who: String) -> String {
        if let p = owners[who] { return p }
        let dot = who.lastIndex(of: ".") ?? who.endIndex
        // Processus déjà terminé : il ne reste que son nom.
        let path = who[dot...].dropFirst().description.isEmpty ? who : pid_t(who[dot...].dropFirst()).flatMap(AppSampler.appPath) ?? String(who[..<dot])
        owners[who] = path
        return path
    }

    private func save() {
        savedAt = ProcessInfo.processInfo.systemUptime
        store.set(["since": since, "totals": totals.mapValues { $0.map(NSNumber.init) }] as [String: Any], forKey: "usage.apps")
    }
    func reset() {
        queue.async {
            (self.totals, self.since) = ([:], Date())
            self.save()
        }
    }
    /// Les plus gros volumes, et le début du compte.
    func top(count: Int = 5) -> (apps: [AppUsage], since: Date) {
        queue.sync {
            let best = totals.sorted { ($0.value[0] &+ $0.value[1], $0.key) > ($1.value[0] &+ $1.value[1], $1.key) }.prefix(count)
            return (best.map { AppUsage(name: AppSampler.title($0.key), path: $0.key, value: Double($0.value[0]) + Double($0.value[1]),
                                        split: (Double($0.value[0]), Double($0.value[1]))) }, since)
        }
    }
    /// Pour l'autotest : traite des octets tout faits, oublie les processus terminés, et dit combien sont suivis.
    func test(_ bytes: [UInt8]) { queue.sync { receive(bytes) } }
    func test(_ text: String) { test(Array(text.utf8)) }
    func testForget() -> Int { queue.sync { forgetEnded(); return seen.count } }
}
