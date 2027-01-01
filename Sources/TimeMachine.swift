import Foundation

/// Un disque de sauvegarde, tel que Time Machine le connaît.
struct BackupDisk {
    var id = "", name = "", isNetwork = false, isConnected = false, isEncrypted = false
    var dates: [Date] = []   // de la plus ancienne sauvegarde à la plus récente
    var free: Double?, used: Double?
    var failed = false   // dernière tentative en échec, disque branché
    var last: Date? { dates.last }
}

/// Ce que montre l'icône Time Machine de macOS : sauvegarde en cours, dernière sauvegarde, et chaque disque.
struct Backup {
    var disks: [BackupDisk] = [], automatic = true, every: TimeInterval = 3600
    var phase: String?, isStopping = false, target: String?   // `phase` : nil = aucune sauvegarde en cours
    var progress: Double?, remaining: Double?, copied: Double?
    var request: BackupRequest.State?   // sauvegarde demandée depuis Braise, pas encore commencée

    /// `prefs` : réglages de Time Machine ; `info` : `tmutil destinationinfo -X` ; `status` : `tmutil status -X`.
    init(prefs: [String: Any], info: [String: Any], status: [String: Any]) {
        let known = prefs["Destinations"] as? [[String: Any]] ?? []
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        for d in info["Destinations"] as? [[String: Any]] ?? [] {
            var b = BackupDisk()
            b.id = d["ID"] as? String ?? ""
            b.name = d["Name"] as? String ?? tr("Disque sans nom", "Unnamed disk")
            b.isNetwork = d["Kind"] as? String == "Network"
            b.isConnected = d["MountPoint"] != nil
            if let p = known.first(where: { $0["DestinationID"] as? String == b.id }) {
                b.dates = (p["SnapshotDates"] as? [Date] ?? []).sorted()
                (b.free, b.used) = (number(p["BytesAvailable"]), number(p["BytesUsed"]))
                b.isEncrypted = p["LastKnownEncryptionState"] as? String == "Encrypted"
                b.failed = b.isConnected && (number(p["RESULT"]) ?? 0) != 0
            }
            disks.append(b)
        }
        disks.sort { ($0.last ?? .distantPast, $1.name) > ($1.last ?? .distantPast, $0.name) }   // le plus à jour d'abord
        automatic = number(prefs["AutoBackup"]) != 0
        every = number(prefs["AutoBackupInterval"]).flatMap { $0 > 0 ? $0 : nil } ?? 3600
        guard number(status["Running"]) == 1 else { return }
        let step = status["Progress"] as? [String: Any] ?? [:]
        func value(_ k: String) -> Double? { (number(step[k]) ?? number(status[k])).flatMap { $0 >= 0 ? $0 : nil } }
        phase = status["BackupPhase"] as? String ?? ""
        isStopping = number(status["Stopping"]) == 1
        target = disks.first { $0.id == status["DestinationID"] as? String }?.name
        // Même avancement que l'icône de macOS : la copie n'occupe qu'une part de la barre (90 %), après la préparation.
        let share = value("FractionOfProgressBar").map { min(1, $0) } ?? 1
        progress = value("Percent").map { 1 - share + share * min(1, $0) } ?? value("FractionDone").map { share * min(1, $0) }
        (remaining, copied) = (value("TimeRemaining"), value("bytes"))   // « totalBytes » est la taille de tout le Mac, pas ce qu'il faut copier
    }

    var isRunning: Bool { phase != nil }
    /// Un disque réseau se connecte tout seul ; un disque local doit être branché.
    var canStart: Bool { !isRunning && request != .starting && disks.contains { $0.isConnected || $0.isNetwork } }
    /// Disque de la sauvegarde la plus récente.
    var latest: BackupDisk? { disks.first { $0.last != nil } }

    /// Étapes annoncées par `tmutil` ; une étape inconnue reste une « sauvegarde ».
    var step: String {
        guard let phase else {
            switch request {
            case .starting?: return tr("Démarrage de la sauvegarde", "Starting the backup")
            case .refused?: return tr("La sauvegarde n'a pas démarré", "The backup did not start")
            case nil: return tr("Aucune sauvegarde en cours", "No backup in progress")
            }
        }
        if isStopping || phase == "Stopping" { return tr("Arrêt de la sauvegarde", "Stopping the backup") }
        if phase.contains("Thinning") || phase.contains("Deleting") { return tr("Nettoyage des anciennes sauvegardes", "Cleaning up old backups") }
        if phase.contains("HealthCheck") || phase.contains("Verif") { return tr("Vérification de la sauvegarde", "Verifying the backup") }
        if phase.contains("Changes") { return tr("Recherche des changements", "Looking for changes") }
        switch phase {
        case "Starting", "FindingBackupVol", "MountingBackupVol", "MountingDiskImage", "PreparingSourceVolumes": return tr("Préparation de la sauvegarde", "Preparing the backup")
        case "Finishing": return tr("Finalisation de la sauvegarde", "Finishing the backup")
        default: return tr("Sauvegarde en cours", "Backing up")
        }
    }

    static func date(_ d: Date, time: Bool = true) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Language.current == .en ? "en_US" : "fr_FR")
        (f.dateStyle, f.timeStyle, f.doesRelativeDateFormatting) = (.medium, time ? .short : .none, true)
        return f.string(from: d)
    }
    /// « 12 min », « 5 h », « 13 j » : assez court pour la barre.
    static func age(_ seconds: Double) -> String {
        let m = max(0, seconds) / 60
        if m < 60 { return "\(Int(m)) min" }
        return m < 48 * 60 ? "\(Int(m / 60)) h" : "\(Int(min(m / 1440, 99_999))) " + tr("j", "d")
    }

    /// Au-delà de dix jours sans sauvegarde, macOS prévient : c'est le haut de l'échelle.
    static let late: TimeInterval = 10 * 86_400
    func reading(now: Date = Date()) -> Reading {
        let age = latest?.last.map { max(0, now.timeIntervalSince($0)) }
        var d: [Detail] = []
        if disks.isEmpty {
            d.append((tr("État", "Status"), tr("Aucun disque de sauvegarde choisi", "No backup disk selected")))
        } else {
            d.append((tr("État", "Status"), step + (progress.map { isRunning ? " · " + decimal($0 * 100) + tr(" %", "%") : "" } ?? "")))
            if isRunning {
                if let target { d.append((tr("Vers", "To"), target)) }
                if let copied, copied > 0 { d.append((tr("Copié", "Copied"), formatBytes(copied))) }
                if let remaining, remaining > 0 { d.append((tr("Temps restant", "Time remaining"), remaining < 60 ? tr("moins d'une minute", "less than a minute") : duration(remaining))) }
            }
            if !isRunning {   // pendant une sauvegarde, la place va aux disques, qui donnent déjà ces dates
                d.append((tr("Dernière sauvegarde", "Latest backup"), latest.map { Self.date($0.last!) + " · " + $0.name } ?? tr("Aucune pour l'instant", "None yet")))
                d.append((tr("Automatique", "Automatic"), !automatic ? tr("Désactivée", "Off") : every <= 3600 ? tr("Toutes les heures", "Every hour") : every < 86_400 * 2 ? tr("Tous les jours", "Every day") : tr("Toutes les semaines", "Every week")))
            }
        }
        var r = Reading(level: disks.isEmpty ? 0 : min(1, (age ?? Self.late) / Self.late), raw: age ?? 0, details: d)
        r.text = isRunning ? progress.map(percent) ?? "…" : age.map(Self.age) ?? "–"
        r.watched = disks.isEmpty ? 0 : age ?? .greatestFiniteMagnitude   // jamais sauvegardé : au-dessus de tout seuil
        r.backup = self
        return r
    }
}

extension BackupDisk {
    /// Seconde ligne d'un disque : branché ou non, place libre, nombre de sauvegardes.
    var summary: String {
        var parts = [isConnected ? tr("Connecté", "Connected") : isNetwork ? tr("Réseau, non connecté", "Network, not connected") : tr("Non branché", "Not plugged in")]
        if failed { parts = [tr("Dernière tentative en échec", "Last attempt failed")] }
        if let free { parts.append(formatBytes(free) + tr(" libres", " free") + (used.map { tr(" sur ", " of ") + formatBytes(free + $0) } ?? "")) }
        if let first = dates.first {
            parts.append(dates.count == 1 ? tr("1 sauvegarde", "1 backup") : tr("\(dates.count) sauvegardes depuis le ", "\(dates.count) backups since ") + Backup.date(first, time: false))
        }
        if isEncrypted { parts.append(tr("chiffré", "encrypted")) }
        return parts.joined(separator: " · ")
    }
}

/// Suivi d'un « Sauvegarder maintenant » : macOS met quelques secondes à commencer, et peut ne pas le faire.
struct BackupRequest {
    enum State { case starting, refused }
    private(set) var state: State?
    private var at: TimeInterval = 0, latest: Date?
    static let patience: TimeInterval = 30, notice: TimeInterval = 60

    mutating func ask(_ b: Backup?, now: TimeInterval) { (state, at, latest) = (.starting, now, b?.latest?.last) }
    mutating func refuse(now: TimeInterval) { (state, at) = (.refused, now) }
    /// À chaque relevé : la sauvegarde a commencé, est déjà finie, ou n'est jamais venue.
    mutating func follow(_ b: Backup, now: TimeInterval) {
        if b.isRunning { state = nil }
        else if state == .starting, b.latest?.last != latest { state = nil }
        else if state == .starting, now - at > Self.patience { refuse(now: now) }
        else if state == .refused, now - at > Self.notice { state = nil }
    }
}

/// Interroge Time Machine à part : un disque réseau qui tarde ne doit pas retenir les autres mesures.
final class TimeMachine {
    private let queue = DispatchQueue(label: "braise.timemachine", qos: .utility), lock = NSLock()
    private var known: Backup?, busy = false, readAt: TimeInterval = -1000, disksAt: TimeInterval = -1000
    private var info: [String: Any] = [:]   // file `queue`
    private var request = BackupRequest()
    /// Demande la sauvegarde à macOS, sur le disque qu'il choisit s'il y en a plusieurs ; faux s'il refuse. Remplacé par les tests, qui n'en lancent pas.
    var launch: () -> Bool = { TimeMachine.run(["startbackup", "--rotation"])?.status == 0 }

    /// Comme « Sauvegarder maintenant » dans le menu de macOS. `done` : macOS a répondu, sur une autre file.
    func start(_ done: @escaping () -> Void) {
        let go = lock.withLock { () -> Bool in
            guard request.state != .starting, known?.isRunning != true else { return false }
            request.ask(known, now: ProcessInfo.processInfo.systemUptime)
            return true
        }
        guard go else { return }
        queue.async {
            let ok = self.launch()
            self.lock.withLock {
                if !ok { self.request.refuse(now: ProcessInfo.processInfo.systemUptime) }
                self.readAt = -1000   // relevé dès le prochain passage
            }
            done()
        }
    }

    /// Dernier état connu ; en demande un nouveau s'il a vieilli : 15 s au repos, 3 s pendant une sauvegarde.
    func sample() -> Reading {
        let now = ProcessInfo.processInfo.systemUptime
        let (state, go) = lock.withLock { () -> (Backup?, Bool) in
            let go = !busy && now - readAt >= (known?.isRunning == true || request.state == .starting ? 2.5 : 14.5)
            if go { busy = true; readAt = now }
            var b = known
            if let k = known { request.follow(k, now: now); b?.request = request.state }
            return (b, go)
        }
        if go { queue.async { let b = self.read(); self.lock.withLock { self.known = b; self.busy = false } } }
        return state?.reading() ?? Reading(level: 0, raw: 0, details: [(tr("État", "Status"), tr("Lecture en cours…", "Reading…"))], text: "–", watched: 0)
    }
    func read() -> Backup {
        let now = ProcessInfo.processInfo.systemUptime, status = Self.ask("status", "-X"), wasRunning = lock.withLock { known?.isRunning == true }, running = (status["Running"] as? NSNumber)?.boolValue == true
        // Un disque peut être branché à tout moment, mais la liste change rarement.
        if info.isEmpty || now - disksAt > 55 || running != wasRunning { (info, disksAt) = (Self.ask("destinationinfo", "-X"), now) }
        return Backup(prefs: Self.preferences(), info: info, status: status)
    }
    private static func preferences() -> [String: Any] {
        let app = "com.apple.TimeMachine" as CFString
        CFPreferencesSynchronize(app, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
        return CFPreferencesCopyMultiple(nil, app, kCFPreferencesAnyUser, kCFPreferencesCurrentHost) as? [String: Any] ?? [:]
    }
    private static func ask(_ args: String...) -> [String: Any] {
        run(args).flatMap { try? PropertyListSerialization.propertyList(from: $0.output, format: nil) } as? [String: Any] ?? [:]
    }
    private static func run(_ args: [String]) -> (output: Data, status: Int32)? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: limit)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        limit.cancel()
        return (data, p.terminationStatus)
    }
}
