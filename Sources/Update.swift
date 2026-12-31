import AppKit
import CryptoKit
import Security
import UserNotifications

/// Que faire des nouvelles versions.
enum UpdateMode: String, CaseIterable {
    case manual, notify, install
    var title: String {
        switch self {
        case .manual: return tr("Recherche manuelle", "Check manually")
        case .notify: return tr("Recherche automatique, me prévenir", "Check automatically, notify me")
        case .install: return tr("Recherche et installation automatiques", "Check and install automatically")
        }
    }
}

/// Une version publiée sur GitHub. Tout ce qui ne ressemble pas exactement à une version de Braise est refusé.
struct Release: Equatable {
    static let repo = "bobmorane83/Braise"
    let version: String, body: String, page: URL, image: URL, size: Int, sha256: String

    init?(_ data: Data) {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = d["tag_name"] as? String, Self.numbers(tag) != nil,
              d["draft"] as? Bool != true, d["prerelease"] as? Bool != true,
              let asset = (d["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "Braise-\(tag).dmg" }),
              let link = asset["browser_download_url"] as? String, link == "https://github.com/\(Self.repo)/releases/download/\(tag)/Braise-\(tag).dmg", let image = URL(string: link),
              let page = URL(string: "https://github.com/\(Self.repo)/releases/tag/\(tag)"),
              let size = asset["size"] as? Int, (1...100_000_000).contains(size),
              let digest = asset["digest"] as? String, digest.hasPrefix("sha256:") else { return nil }
        let sum = digest.dropFirst(7).lowercased()
        guard sum.count == 64, sum.allSatisfy(\.isHexDigit) else { return nil }
        (version, body, self.page, self.image, self.size, sha256) = (tag, d["body"] as? String ?? "", page, image, size, sum)
    }

    /// « 1.7.1 » → [1, 7, 1] ; nil si ce n'est pas un numéro de version.
    static func numbers(_ v: String) -> [Int]? {
        let p = v.split(separator: ".", omittingEmptySubsequences: false)
        let n = p.compactMap { $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        return n.count == p.count && (1...4).contains(n.count) ? n : nil
    }
    /// 1.10 vient après 1.9, et 1.7 vaut 1.7.0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        guard var x = numbers(a), var y = numbers(b) else { return false }
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }

    /// Notes dans la langue de l'interface (français, puis anglais après « --- »), sans la marche à suivre : Braise s'installe seule.
    static func notes(_ body: String) -> String {
        let parts = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n---\n")
        var steps = false, out: [String] = []
        for l in (Language.current == .en ? parts.last! : parts[0]).components(separatedBy: "\n") {
            if l.hasPrefix("**Install") { steps = true; continue }
            if steps, l.first?.isNumber == true || l.isEmpty { continue }
            steps = false
            out.append(l)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Gras, code, liens et listes suffisent aux notes de Braise.
    static func styledNotes(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString(), size: CGFloat = 13
        for var line in text.components(separatedBy: "\n") {
            let p = NSMutableParagraphStyle(), title = line.hasPrefix("#")
            p.paragraphSpacing = 4
            if title { line = String(line.drop { $0 == "#" }.drop { $0 == " " }) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "•\t" + line.dropFirst(2)
                p.headIndent = 14
                p.tabStops = [NSTextTab(textAlignment: .left, location: 14)]
            }
            let rich = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
            for r in rich.runs {
                let kind = r.inlinePresentationIntent ?? []
                var a: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor, .paragraphStyle: p,
                    .font: kind.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular) : NSFont.systemFont(ofSize: size, weight: title || kind.contains(.stronglyEmphasized) ? .semibold : .regular)]
                if let l = r.link, l.scheme == "https" { a[.link] = l }
                out.append(NSAttributedString(string: String(rich[r.range].characters), attributes: a))
            }
            out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: p]))
        }
        return out
    }
}

enum UpdateError: Error {
    case network, unreadable, place, corrupt, refused, image, replace
    var text: String {
        switch self {
        case .network: return tr("GitHub ne répond pas. Vérifie ta connexion, puis réessaie.", "GitHub is not responding. Check your connection, then try again.")
        case .unreadable: return tr("La réponse de GitHub n'est pas celle attendue. Réessaie plus tard.", "GitHub's answer is not the expected one. Try again later.")
        case .place: return tr("Braise ne peut pas se remplacer là où elle est. Glisse-la dans Applications, rouvre-la, puis réessaie.", "Braise cannot replace itself where it is. Drag it to Applications, open it again, then retry.")
        case .corrupt: return tr("Le fichier téléchargé ne correspond pas à celui publié. Rien n'a été installé.", "The downloaded file does not match the published one. Nothing was installed.")
        case .refused: return tr("L'app téléchargée n'est pas la version attendue de Braise, ou ne convient pas à ce Mac. Rien n'a été installé.", "The downloaded app is not the expected version of Braise, or does not suit this Mac. Nothing was installed.")
        case .image: return tr("L'image disque téléchargée ne s'ouvre pas. Rien n'a été installé.", "The downloaded disk image does not open. Nothing was installed.")
        case .replace: return tr("macOS a refusé de remplacer Braise. La version actuelle est intacte.", "macOS refused to replace Braise. The current version is untouched.")
        }
    }
}

/// Cherche, annonce et installe les nouvelles versions. Membres à utiliser depuis le fil principal.
final class Updater: NSObject, UNUserNotificationCenterDelegate {
    enum State: Equatable { case idle, checking, current, available, installing, failed(UpdateError) }
    static let day: TimeInterval = 86_400
    private let store: UserDefaults
    let version: String, target: URL
    private(set) var state = State.idle { didSet { onChange?() } }
    private(set) var release: Release?   // version plus récente que celle-ci, si l'on en connaît une
    private var timer: Timer?
    var onChange: (() -> Void)?, onOpen: (() -> Void)?
    var isBusy: () -> Bool = { false }   // une fenêtre de Braise est ouverte : pas d'installation surprise
    // Remplacés dans l'autotest, qui ne touche ni au réseau, ni aux notifications, ni à l'app.
    lazy var fetch: (@escaping (Data?) -> Void) -> Void = { done in Self.latest(done) }
    lazy var announce: (_ title: String, _ text: String) -> Void = { [unowned self] in self.post($0, $1) }
    lazy var perform: (Release, @escaping (UpdateError?) -> Void) -> Void = { [unowned self] in self.download($0, $1) }
    lazy var relaunch: () -> Void = { [unowned self] in self.restart() }

    init(store: UserDefaults, version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0", target: URL = Bundle.main.bundleURL) {
        (self.store, self.version, self.target) = (store, version, target)
    }

    var mode: UpdateMode {
        get { store.string(forKey: "update.mode").flatMap(UpdateMode.init) ?? .notify }
        set { store.set(newValue.rawValue, forKey: "update.mode"); onChange?(); checkIfDue() }
    }
    var checkedAt: Date? { store.object(forKey: "update.checked") as? Date }
    /// Notes de la version trouvée, sinon de celle qui vient d'être installée.
    var notes: String { release?.body ?? (store.string(forKey: "update.notes.version") == version ? store.string(forKey: "update.notes") ?? "" : "") }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        welcome()
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
    }
    /// Au premier lancement après une installation : annonce la version, une seule fois.
    func welcome() {
        guard let v = store.string(forKey: "update.done") else { return }
        store.removeObject(forKey: "update.done")
        if v == version { announce(tr("Braise \(v) est installée", "Braise \(v) is installed"), tr("Clique pour voir les nouveautés.", "Click to see what's new.")) }
    }

    /// Une recherche par jour, sauf en mode manuel. Une installation repoussée est retentée ici.
    func checkIfDue(now: Date = Date()) {
        guard mode != .manual, state != .checking, state != .installing else { return }
        if let last = checkedAt, last <= now, now.timeIntervalSince(last) < Self.day {
            if state == .available { found() }
            return
        }
        check(now: now)
    }
    func check(byHand: Bool = false, now: Date = Date()) {
        guard state != .checking, state != .installing else { return }
        state = .checking
        fetch { [weak self] data in
            guard let self else { return }
            guard let data else { return self.state = .failed(.network) }
            guard let r = Release(data) else { return self.state = .failed(.unreadable) }
            self.store.set(now, forKey: "update.checked")
            self.release = Release.isNewer(r.version, than: self.version) ? r : nil
            self.state = self.release == nil ? .current : .available
            if self.release != nil, !byHand { self.found() }
        }
    }
    private func found() {
        guard let r = release else { return }
        if mode == .install { return isBusy() ? () : install(byHand: false) }
        tell(r)
    }
    /// Une seule annonce par version.
    private func tell(_ r: Release) {
        guard store.string(forKey: "update.notified") != r.version else { return }
        store.set(r.version, forKey: "update.notified")
        announce(tr("Braise \(r.version) est disponible", "Braise \(r.version) is available"), tr("Clique pour lire les nouveautés et l'installer.", "Click to read what's new and install it."))
    }

    func install(byHand: Bool = true) {
        guard let r = release, state != .installing, state != .checking else { return }
        state = .installing
        perform(r) { [weak self] error in
            guard let self else { return }
            if let error {
                self.state = .failed(error)
                if !byHand { self.tell(r) }
                return
            }
            self.store.set(r.version, forKey: "update.done")
            self.store.set(r.version, forKey: "update.notes.version")
            self.store.set(r.body, forKey: "update.notes")
            self.relaunch()
        }
    }

    // MARK: Réseau et installation

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 300
        return URLSession(configuration: c)
    }()
    private static func latest(_ done: @escaping (Data?) -> Void) {
        var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(Release.repo)/releases/latest")!)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        q.setValue("Braise", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: q) { data, answer, _ in
            let ok = (answer as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { done(ok ? data : nil) }
        }.resume()
    }
    private func download(_ r: Release, _ done: @escaping (UpdateError?) -> Void) {
        let target = target, finish = { (e: UpdateError?) in DispatchQueue.main.async { done(e) } }
        // Ouverte depuis l'image disque, ou déplacée par macOS dans un dossier temporaire : rien à remplacer.
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else { return finish(.place) }
        Self.session.downloadTask(with: r.image) { file, answer, _ in
            guard let file, (answer as? HTTPURLResponse)?.statusCode == 200 else { return finish(.network) }
            do { try Self.install(file, r, at: target); finish(nil) } catch { finish(error as? UpdateError ?? .replace) }
        }.resume()
    }
    /// Vérifie l'image disque, puis l'app qu'elle contient, avant de toucher à celle qui est en place.
    static func install(_ file: URL, _ r: Release, at target: URL) throws {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count == r.size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == r.sha256 else { throw UpdateError.corrupt }
        let files = FileManager.default, room = files.temporaryDirectory.appendingPathComponent("Braise-" + UUID().uuidString), disk = room.appendingPathComponent("disque")
        defer { try? files.removeItem(at: room) }
        do {
            try files.createDirectory(at: disk, withIntermediateDirectories: true)
            try files.copyItem(at: file, to: room.appendingPathComponent("Braise.dmg"))
        } catch { throw UpdateError.image }
        guard run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path, room.appendingPathComponent("Braise.dmg").path) else { throw UpdateError.image }
        defer { if !run("/usr/bin/hdiutil", "detach", "-quiet", disk.path) { _ = run("/usr/bin/hdiutil", "detach", "-quiet", "-force", disk.path) } }
        // Copiée sur le disque de destination, puis vérifiée là : c'est exactement cette copie qui prend la place.
        guard let stage = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) else { throw UpdateError.replace }
        defer { try? files.removeItem(at: stage) }
        let fresh = stage.appendingPathComponent("Braise.app")
        guard run("/usr/bin/ditto", disk.appendingPathComponent("Braise.app").path, fresh.path) else { throw UpdateError.image }
        guard isGenuine(fresh, r.version) else { throw UpdateError.refused }
        do { _ = try files.replaceItemAt(target, withItemAt: fresh) } catch { throw UpdateError.replace }
    }
    /// Bon identifiant, bonne version, signature intacte, macOS assez récent.
    static func isGenuine(_ app: URL, _ version: String) -> Bool {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), info["CFBundleShortVersionString"] as? String == version, info["CFBundleIdentifier"] as? String == "local.braise.app" else { return false }
        if let need = info["LSMinimumSystemVersion"] as? String, let n = Release.numbers(need) {
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: n[0], minorVersion: n.count > 1 ? n[1] : 0, patchVersion: n.count > 2 ? n[2] : 0)) else { return false }
        }
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"local.braise.app\"" as CFString, [], &rule) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess
    }
    private static func run(_ tool: String, _ args: String...) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
    /// Rouvre l'app une fois celle-ci vraiment fermée.
    private func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$1\"", "\(getpid())", target.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: Notifications

    /// Sans l'accord de l'utilisateur pour les notifications, la fenêtre s'ouvre d'elle-même, sans prendre le clavier.
    private func post(_ title: String, _ text: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return DispatchQueue.main.async { self.onOpen?() } }
            let c = UNMutableNotificationContent()
            (c.title, c.body) = (title, text)
            center.add(UNNotificationRequest(identifier: "braise.update", content: c, trigger: nil))
        }
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true); self.onOpen?() }
        done()
    }
}

/// Fenêtre « Mises à jour » : version, notes, choix du mode.
final class UpdateController: NSObject {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 470), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let updater: Updater
    let headline = NSTextField(labelWithString: ""), detail = NSTextField(wrappingLabelWithString: ""), notes = NSTextView()
    let mode = NSPopUpButton(), action = NSButton(), web = NSButton(), wheel = NSProgressIndicator()

    init(_ u: Updater) {
        updater = u
        super.init()
        window.title = tr("Mises à jour de Braise", "Braise Updates")
        window.isReleasedWhenClosed = false
        let page = window.contentView!, w = page.bounds.width, pad: CGFloat = 20
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); page.addSubview(v) }
        let icon = NSImageView(image: Ember.appIcon(56))
        put(icon, pad, 394, 56, 56)
        headline.font = .systemFont(ofSize: 17, weight: .semibold)
        put(headline, 90, 426, w - 90 - pad, 24)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        put(detail, 90, 388, w - 90 - pad, 34)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        put(scroll, pad, 112, w - 2 * pad, 264)
        notes.frame = NSRect(origin: .zero, size: scroll.contentSize)
        notes.autoresizingMask = .width
        notes.isEditable = false
        notes.textContainerInset = NSSize(width: 8, height: 10)
        notes.setAccessibilityLabel(tr("Notes de version", "Release notes"))
        scroll.documentView = notes
        let label = NSTextField(labelWithString: tr("Mode", "Mode"))
        label.font = .systemFont(ofSize: 13)
        put(label, pad, 73, 60, 18)
        mode.addItems(withTitles: UpdateMode.allCases.map(\.title))
        mode.target = self; mode.action = #selector(modeChanged)
        mode.toolTip = tr("Automatique : une recherche par jour, auprès de GitHub.", "Automatic: one check a day, on GitHub.")
        mode.setAccessibilityLabel(tr("Mode de mise à jour", "Update mode"))
        put(mode, 84, 68, w - 84 - pad, 26)
        web.title = tr("Voir sur GitHub", "View on GitHub")
        web.bezelStyle = .rounded
        web.target = self; web.action = #selector(openPage)
        put(web, pad, 18, 150, 30)
        wheel.style = .spinning
        wheel.controlSize = .small
        wheel.isDisplayedWhenStopped = false
        put(wheel, w - 250, 25, 16, 16)
        action.bezelStyle = .rounded
        action.keyEquivalent = "\r"
        action.target = self; action.action = #selector(act)
        put(action, w - pad - 200, 18, 200, 30)
        window.center()
        sync()
    }

    func sync() {
        let u = updater, when = u.checkedAt.map { d -> String in
            let f = DateFormatter()
            f.locale = Locale(identifier: Language.current == .en ? "en_US" : "fr_FR")
            (f.dateStyle, f.timeStyle, f.doesRelativeDateFormatting) = (.medium, .short, true)
            return tr("Dernière recherche : ", "Last check: ") + f.string(from: d)
        } ?? tr("Aucune recherche pour l'instant", "Not checked yet")
        let mine = tr("Version installée : \(u.version)", "Installed version: \(u.version)")
        var name = "Braise \(u.version)", text = mine + "\n" + when
        switch u.state {
        case .idle: break
        case .checking: name = tr("Recherche en cours…", "Checking…")
        case .current: name = tr("Braise est à jour", "Braise is up to date")
        case .available: name = tr("Braise \(u.release?.version ?? "") est disponible", "Braise \(u.release?.version ?? "") is available")
        case .installing: (name, text) = (tr("Installation de Braise \(u.release?.version ?? "")…", "Installing Braise \(u.release?.version ?? "")…"), tr("Braise va se fermer, puis se rouvrir.", "Braise will quit, then open again."))
        case .failed(let e): (name, text) = (tr("La mise à jour a échoué", "The update failed"), e.text)
            if u.release == nil { name = tr("La recherche a échoué", "The check failed") }
        }
        headline.stringValue = name
        detail.stringValue = text
        let body = Release.notes(u.notes)
        notes.textStorage?.setAttributedString(Release.styledNotes(body.isEmpty ? tr("Les notes de la prochaine version s'afficheront ici.", "The next version's release notes will appear here.") : body))
        let busy = u.state == .checking || u.state == .installing
        if busy { wheel.startAnimation(nil) } else { wheel.stopAnimation(nil) }
        action.title = u.release == nil ? tr("Rechercher maintenant", "Check Now") : tr("Installer et relancer", "Install and Relaunch")
        action.isEnabled = !busy
        mode.isEnabled = !busy
        mode.selectItem(at: UpdateMode.allCases.firstIndex(of: u.mode) ?? 1)
    }
    @objc private func modeChanged() { updater.mode = UpdateMode.allCases[mode.indexOfSelectedItem] }
    @objc private func act() { if updater.release == nil { updater.check(byHand: true) } else { updater.install() } }
    @objc private func openPage() { NSWorkspace.shared.open(updater.release?.page ?? URL(string: "https://github.com/\(Release.repo)/releases")!) }
}
