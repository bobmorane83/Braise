import AppKit
import ServiceManagement

/// Choisit la mesure qui s'écarte le plus de son niveau habituel.
struct AutoPicker {
    static let watched: [Metric] = [.cpu, .gpu, .ram, .net]
    private var base: [Metric: Double] = [:]
    private(set) var current: Metric = .cpu
    private var calmSince: TimeInterval = 0
    private var switchedAt: TimeInterval = -100

    mutating func feed(_ r: [Metric: Reading], now: TimeInterval) {
        var scores: [Metric: Double] = [:]
        for m in Self.watched {
            guard let x = r[m] else { continue }
            let v = m == .net ? min(1, x.raw / 10e6) : x.level   // 10 Mo/s = pic franc
            let b = base[m] ?? v
            scores[m] = v - b
            base[m] = b + (v - b) * 0.05
        }
        if let (m, s) = scores.max(by: { $0.value < $1.value }), s > 0.15 {
            calmSince = now
            if m != current, now - switchedAt > 4, s > (scores[current] ?? 0) + 0.05 { current = m; switchedAt = now }
        } else if now - calmSince > 15 {
            current = .cpu
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store: UserDefaults
    private var config: Config!
    private var items: [Slot: NSStatusItem] = [:]
    private var pool: [NSStatusItem] = []   // icônes séparées ; `items` dit quelle valeur chacune montre
    private var group: NSStatusItem?   // remplace `items` quand la séparation est serrée
    private var pointer: () -> NSPoint = { NSEvent.mouseLocation }   // remplacé dans l'autotest
    private var clicks = 0   // lu par l'autotest
    private var segments: [(slot: Slot, frame: NSRect)] = []
    private let popover = NSPopover()
    private let panel = PanelController()
    private var settings: SettingsController?
    private let system: SystemSampler
    private let traffic: AppTraffic
    private let networks = Networks()
    private let apps = AppSampler(), tipApps = AppSampler()
    private lazy var bubble = Bubble()
    private var hoverTimer: Timer?, over: (window: NSWindow, since: TimeInterval)?, lastPoint = NSPoint.zero
    private var tops: [Metric: [AppUsage]] = [:], accessPoint: (name: String, detail: String)?, topsAt: TimeInterval = 0, topsFor: [Metric] = []   // contenu de la bulle
    private let sysQueue = DispatchQueue(label: "braise.system", qos: .utility)
    private let appQueue = DispatchQueue(label: "braise.apps", qos: .utility)
    private var timer: Timer?
    private var auto = AutoPicker()
    private var history: [Metric: [Double]] = [:]
    private var split: [Ember.Split] = []
    private var readings: [Metric: Reading] = [:]
    private var appsBusy = false
    private var openMenu: NSMenu?   // menu du clic droit, tant qu'il est ouvert
    // Attention : depuis quand chaque seuil est passé, infos qui clignotent, et temps écoulé en quarts de seconde.
    private var blinkTimer: Timer?, since: [Metric: TimeInterval] = [:], alerting: Set<Metric> = []
    private var lit: [Metric: TimeInterval] = [:], dimmed: Set<Metric> = []   // début du clignotement, et infos éteintes en ce moment
    private var clock = { ProcessInfo.processInfo.systemUptime }
    private var anchor: Slot = .auto
    private var closed: (slot: Slot, time: TimeInterval)?
    private var picked: Metric?   // mesure détaillée dans le panneau ; nil = suit le mode automatique

    init(store: UserDefaults) {
        self.store = store
        system = SystemSampler(store: store)
        traffic = AppTraffic(store: store)
        Language.current = Language.saved(in: store).resolved
        super.init()
    }

    private var shown: Metric { picked ?? auto.current }
    private var settingsOpen: Bool { settings?.window.isVisible ?? false }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Premier relevé : point de départ des débits, et inventaire de ce que ce Mac sait mesurer.
        readings = sysQueue.sync { system.sample() }
        config = Config(store: store, available: Set(readings.keys))
        config.onChange = { [weak self] in self?.apply() }
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.delegate = self
        panel.onPick = { [weak self] in self?.pick($0) }
        panel.points.onAsk = { [weak self] in self?.networks.ask() }
        panel.points.onPick = { [weak self] in self?.join($0) }
        networks.onChange = { [weak self] in self?.showNetworks() }
        panel.onSettings = { [weak self] in self?.openSettings() }
        panel.onReset = { [weak self] in
            guard let self else { return }
            self.traffic.reset()
            self.sysQueue.async { self.system.resetUsage() }
            self.tick()
        }
        NSApp.mainMenu = shortcuts()
        traffic.start()
        apply()
    }
    func applicationWillTerminate(_ n: Notification) {
        sysQueue.sync { system.saveUsage() }
        traffic.stop()
    }
    /// Relancer l'app ouvre les réglages : utile si macOS masque les icônes.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    /// Applique la configuration : icônes, tuiles, cadence.
    private func apply() {
        Ember.palette = Ember.palette(config.palette)
        let spoken = config.language.resolved
        if spoken != Language.current {
            Language.current = spoken
            NSApp.mainMenu = shortcuts()
            DispatchQueue.main.async { self.translateSettings() }   // la liste qui vient de servir est dans cette fenêtre
        }
        let mode = config.link
        sysQueue.async { self.system.linkMode = mode }
        let wanted = config.grouped ? [] : config.bar
        if !config.grouped, let g = group {
            NSStatusBar.system.removeStatusItem(g)
            group = nil
        } else if config.grouped, group == nil {
            group = makeItem("Braise-groupe")
        }
        while pool.count > wanted.count { NSStatusBar.system.removeStatusItem(pool.removeLast()) }
        while pool.count < wanted.count { pool.append(makeItem("Braise-\(pool.count + 1)")) }
        // Les icônes neuves n'ont leur place définitive qu'un instant plus tard.
        for t in [0.2, 0.8] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.render() } }
        watchPointer()
        panel.layout(config.panel)
        popover.contentSize = panel.size
        settings?.sync()
        schedule()
        render()
    }

    /// macOS décide où vont les icônes et s'en souvient ; on répartit donc les valeurs dedans, de gauche à droite.
    private func assign() {
        let x = pool.map { $0.button?.window?.frame.minX ?? 0 }
        let sorted = pool.indices.sorted { (x[$0], $0) < (x[$1], $1) }.map { pool[$0] }
        items = config.grouped ? [:] : Dictionary(uniqueKeysWithValues: zip(config.bar, sorted))
    }
    private func makeItem(_ name: String) -> NSStatusItem {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        i.autosaveName = name
        i.button?.target = self
        i.button?.action = #selector(clicked(_:))
        i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return i
    }

    private func schedule() {
        timer?.invalidate()
        let every = popover.isShown || settingsOpen ? min(1, config.interval) : config.interval
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = every * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        // Fenêtres fermées, on ne relève que le nécessaire (les capteurs coûtent plus cher).
        var wanted = Set(AutoPicker.watched).union(config.bar.compactMap(\.metric)).union(config.alerts.filter(config.alertInPanel))
        if popover.isShown || settingsOpen { wanted = config.available }
        sysQueue.async {
            let r = self.system.sample(wanted)
            DispatchQueue.main.async { self.receive(r) }
        }
        refreshTops()
        if popover.isShown { refreshApps() }
        if popover.isShown, shown == .wifi { networks.scan(); showNetworks() }
    }

    private func showNetworks() {
        guard popover.isShown, shown == .wifi else { return }
        panel.points.show(networks.list, access: networks.access, searched: networks.searched, joining: networks.joining)
    }

    /// Mot de passe retenu par Braise, puis celui du Mac (accord d'un administrateur, une fois par réseau), puis question.
    /// CoreWLAN et `networksetup` refusent tous deux de rejoindre un réseau connu sans qu'on leur donne le mot de passe.
    private enum JoinStep { case saved, retry, mac, ask(failed: Bool) }

    private func tell(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func join(_ ap: AccessPoint, _ step: JoinStep = .saved) {
        guard !ap.current, networks.joining == nil else { return }
        if networks.isEnterprise(ap.id) {
            return tell(tr("« \(ap.name) » est un réseau d'entreprise", "“\(ap.name)” is an enterprise network"), tr("Il demande un identifiant : rejoins-le depuis Réglages Système → Wi-Fi.", "It needs a user name: join it from System Settings → Wi-Fi."))
        }
        guard ap.secured else { return connect(ap, nil, orElse: nil) }
        switch step {
        case .saved:
            if let p = Networks.password(ap.name) { connect(ap, p, orElse: .retry) } else { join(ap, .mac) }
        case .retry:   // un raté passager (partage de connexion en veille, par exemple) ne doit pas relancer la demande d'administrateur
            connect(ap, Networks.password(ap.name), orElse: .ask(failed: true))
        case .mac:
            guard Networks.known(ap.name) else { return join(ap, .ask(failed: false)) }
            NSApp.activate(ignoringOtherApps: true)   // la demande de macOS doit passer devant
            networks.systemPassword(ap.name) { [weak self] p in
                if let p { self?.connect(ap, p, keep: true, orElse: .ask(failed: true)) } else { self?.join(ap, .ask(failed: false)) }
            }
        case .ask(let failed):
            ask(ap, failed: failed)
        }
    }

    /// `keep` : retenir le mot de passe si la connexion réussit. `orElse` : étape suivante en cas d'échec.
    private func connect(_ ap: AccessPoint, _ password: String?, keep: Bool = false, orElse next: JoinStep?) {
        networks.join(ap.id, password: password) { [weak self] failure in
            switch failure {
            case nil: if keep, let password { Networks.remember(password, ap.name) }
            case .gone?: self?.tell(tr("Point d'accès introuvable", "Access point not found"), tr("« \(ap.name) » n'est plus à portée.", "“\(ap.name)” is no longer in range."))
            case .other(let why)?:
                if let next { self?.join(ap, next) } else { self?.tell(tr("Connexion impossible à « \(ap.name) »", "Could not connect to “\(ap.name)”"), why) }
            }
            self?.tick()
        }
    }

    private func ask(_ ap: AccessPoint, failed: Bool) {
        let a = NSAlert(), field = NSSecureTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 24)), known = Networks.known(ap.name)
        let box = NSButton(checkboxWithTitle: tr("Retenir dans le trousseau", "Remember in my keychain"), target: nil, action: nil), form = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.frame = NSRect(x: 0, y: 0, width: 260, height: 20)
        box.state = .on
        form.addSubview(field); form.addSubview(box)
        a.messageText = failed ? tr("Connexion impossible à « \(ap.name) »", "Could not connect to “\(ap.name)”") : tr("Mot de passe de « \(ap.name) »", "Password for “\(ap.name)”")
        a.informativeText = (failed ? tr("Vérifie le mot de passe. ", "Check the password. ") : "") + tr("Point d'accès \(ap.band), canal \(ap.channel).", "Access point \(ap.band), channel \(ap.channel).")
            + (known ? tr(" Ton Mac connaît déjà ce réseau : « Mot de passe du Mac » reprend celui qu'il a enregistré, avec l'accord d'un administrateur, une seule fois.", " Your Mac already knows this network: “Use Mac’s Password” takes the saved one, with an administrator’s approval, only once.") : "")
        a.accessoryView = form
        a.addButton(withTitle: tr("Se connecter", "Connect"))
        a.addButton(withTitle: tr("Annuler", "Cancel"))
        if known { a.addButton(withTitle: tr("Mot de passe du Mac", "Use Mac’s Password")) }
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        let answer = a.runModal(), keep = box.state == .on
        if answer == .alertFirstButtonReturn {
            guard !field.stringValue.isEmpty else { NSSound.beep(); return ask(ap, failed: failed) }
            connect(ap, field.stringValue, keep: keep, orElse: .ask(failed: true))
        } else if answer == .alertThirdButtonReturn {
            join(ap, .mac)
        }
    }

    private func receive(_ r: [Metric: Reading]) {
        readings.merge(r) { $1 }
        for (m, x) in r {
            history[m] = Array(((history[m] ?? []) + [x.level]).suffix(Density.samples))
        }
        if let s = r[.band]?.split { split = Array((split + [s]).suffix(Density.samples)) }
        let before = shown
        auto.feed(r, now: ProcessInfo.processInfo.systemUptime)
        if popover.isShown, before != shown { panel.show(apps: nil); refreshApps() }
        render()
    }

    private func refreshApps() {
        let m = shown
        guard m.hasApps, !appsBusy else { return }
        appsBusy = true
        appQueue.async {
            var top: [AppUsage]?, since: String?
            if m == .net {
                let t = self.traffic.top(), all = self.sysQueue.sync { self.system.usageStart }
                (top, since) = (t.apps, t.since.timeIntervalSince(all) > 60 ? Usage.format(t.since) : nil)
            } else { top = self.apps.top(m) }
            DispatchQueue.main.async {
                self.appsBusy = false
                guard self.popover.isShown else { return }
                if m == self.shown { self.panel.show(apps: top, since: since) } else { self.refreshApps() }
            }
        }
    }

    /// Appli la plus gourmande de chaque catégorie de la barre, pour la bulle. Toutes les 5 secondes : lu au survol seulement.
    private func refreshTops(now force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let wanted = config.bubbleMetrics   // une catégorie qu'on vient de cocher n'attend pas
        guard config.bubble != .off, force || now - topsAt > 4.5 || wanted != topsFor else { return }
        (topsAt, topsFor) = (now, wanted)
        appQueue.async {
            var out: [Metric: [AppUsage]] = [:]
            let here = wanted.contains(.wifi) ? Networks.current() : nil
            for m in wanted where m.hasApps {
                switch m {
                case .net: out[m] = self.traffic.top(count: 1).apps
                case .band: out[m] = self.traffic.rates(count: 1)
                default: out[m] = self.tipApps.top(m, count: 1)
                }
            }
            DispatchQueue.main.async { (self.tops, self.accessPoint) = (out, here) }
        }
    }
    private func bubbleRows() -> [Bubble.Row] {
        config.bubbleMetrics.compactMap { m in
            let symbol = config.icon(.metric(m), m) ?? m.icons[0].symbol
            if m == .wifi { return accessPoint.map { Bubble.Row(title: m.title, symbol: symbol, name: $0.name, path: nil, value: $0.detail) } }
            return tops[m]?.first.map { Bubble.Row(title: m.title, symbol: symbol, name: $0.name, path: $0.path, value: $0.text(m)) }
        }
    }

    /// Icône de Braise sous le pointeur.
    private func hovered() -> (window: NSWindow, screen: NSRect)? {
        let p = pointer()
        for item in Array(items.values) + [group].compactMap({ $0 }) {
            // Tout en haut de l'écran, le pointeur est juste au-dessus de la fenêtre.
            if let w = item.button?.window, w.occlusionState.contains(.visible), let s = w.screen, w.frame.insetBy(dx: 0, dy: -2).contains(p) { return (w, s.frame) }
        }
        return nil
    }
    /// macOS dessine lui-même les icônes de la barre et ne signale pas toujours le survol : on suit donc la position du pointeur.
    private func watchPointer() {
        guard config.bubble != .off else {
            hoverTimer?.invalidate()
            (hoverTimer, over) = (nil, nil)
            return bubble.hide()
        }
        guard hoverTimer == nil else { return }
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.trackPointer() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }
    private func trackPointer() {
        let p = pointer()
        if p == lastPoint, over == nil { return }   // immobile ailleurs : rien à faire
        lastPoint = p
        // Ni pendant un clic, ni avec le panneau ou le menu.
        guard NSEvent.pressedMouseButtons == 0, !popover.isShown, openMenu == nil, let hit = hovered() else {
            over = nil
            return bubble.hide()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if over?.window !== hit.window { over = (hit.window, now) }
        if now - over!.since >= 0.4 || !bubble.rows.isEmpty { showBubble(hit) }
    }
    private func showBubble(_ hit: (window: NSWindow, screen: NSRect)) {
        bubble.show(bubbleRows(), config.bubble, x: pointer().x, bottom: hit.window.frame.minY, on: hit.screen)
    }

    /// Le minuteur ne tourne que si une info visible a passé son seuil depuis assez longtemps.
    private func blink() {
        let now = clock(), bar = Set(config.bar.map { $0.metric ?? auto.current }), alerts = config.alerts
        // Une info qu'on ne relève pas en continu ne compte pas : sa dernière valeur peut être ancienne.
        let followed = bar.union(AutoPicker.watched).union(alerts.filter(config.alertInPanel))
        since = Dictionary(uniqueKeysWithValues: alerts.filter { followed.contains($0) && config.isAlert($0, readings[$0]) }.map { ($0, since[$0] ?? now) })
        let ripe = Set(since.filter { now - $0.value >= Double(config.alertDelay($0.key)) }.keys)
        alerting = ripe.intersection(bar).union(popover.isShown ? ripe.intersection(config.panel).filter(config.alertInPanel) : [])
        // Chaque info commence allumée, reste ainsi le temps choisi, puis s'éteint 300 ms, et recommence.
        lit = Dictionary(uniqueKeysWithValues: alerting.map { ($0, lit[$0] ?? now) })
        dimmed = []
        var next = Double.infinity
        for (m, start) in lit {
            let on = config.alertPace(m).rawValue, phase = max(0, now - start).truncatingRemainder(dividingBy: on + Pace.off)
            if phase >= on { dimmed.insert(m) }
            next = min(next, (phase >= on ? on + Pace.off : on) - phase)
        }
        blinkTimer?.invalidate()
        blinkTimer = nil
        guard next.isFinite else { return }
        let t = Timer(timeInterval: next + 0.002, repeats: false) { [weak self] _ in self?.render(barOnly: true) }
        RunLoop.main.add(t, forMode: .common)
        blinkTimer = t
    }
    /// Cette info est éteinte en ce moment.
    private func isDim(_ m: Metric) -> Bool { dimmed.contains(m) }

    private func render(barOnly: Bool = false) {
        assign()
        blink()
        var images: [NSImage] = [], tips: [String] = []
        let shared = config.compact && config.grouped, backdrop = config.background.flatMap(Ember.color(hex:))   // un seul fond pour tous
        func picture(_ s: Slot) -> NSImage {
            let m = s.metric ?? auto.current, parts = config.parts(s)
            // Automatique : la place de la plus large des mesures possibles, pour ne pas bouger en changeant de mesure.
            let room = s != .auto ? 0 : AutoPicker.watched.map {
                Ember.statusImage($0, history: [], value: "", parts: parts, count: config.columns(s), density: config.density(s),
                                  icon: config.icon(s, $0), compact: config.compact).size.width }.max() ?? 0
            // Le point de liaison garde sa place dès que l'option est active, même avant la première mesure.
            let link = config.link == .off ? nil : readings[m]?.link?.quality ?? .unknown
            return Ember.statusImage(m, history: history[m] ?? [], value: readings[m].map { $0.display(m) } ?? "–", minWidth: room, split: split, parts: parts, count: config.columns(s),
                                     density: config.density(s), link: link, charging: readings[m]?.charging ?? false, icon: config.icon(s, m), compact: config.compact, dim: isDim(m))
        }
        var pictures: [Slot: NSImage] = [:]   // avec leur fond, pour la liste des réglages
        if settingsOpen { for s in Slot.all where config.has(s) { pictures[s] = Ember.pill(picture(s), backdrop) } }
        for s in config.bar {
            let m = s.metric ?? auto.current
            let value = readings[m].map { $0.display(m) } ?? "–"
            let img = Ember.pill(picture(s), shared ? nil : backdrop)
            images.append(img)
            tips.append(m.title + tr(" : ", ": ") + value.replacingOccurrences(of: "\n", with: "  ") + (readings[m]?.link.map { tr(" · liaison ", " · link ") + $0.quality.title.lowercased() } ?? "") + (readings[m]?.charging == true ? tr(" · en charge", " · charging") : ""))
            // macOS centre l'image : la place en plus se répartit de chaque côté.
            items[s]?.length = config.gap > Config.systemGap ? img.size.width + CGFloat(config.gap) : NSStatusItem.variableLength
            items[s]?.button?.image = img
            items[s]?.button?.setAccessibilityLabel("Braise, \(m.title) \(value)")
        }
        if let b = group?.button {
            let row = Ember.row(images, gap: CGFloat(config.spacing), dividers: shared && config.dividers)
            let whole = shared ? Ember.pill(row.image, backdrop) : row.image, edge = (whole.size.width - row.image.size.width) / 2
            segments = zip(config.bar, row.frames).map { ($0, $1.offsetBy(dx: edge, dy: 0)) }
            b.image = whole
            b.setAccessibilityLabel("Braise, " + tips.joined(separator: ", "))
        }
        if popover.isShown { panel.alert(Dictionary(uniqueKeysWithValues: alerting.filter(config.alertInPanel).map { ($0, !isDim($0)) })) }
        if popover.isShown, !barOnly { panel.update(readings: readings, history: history, split: split, density: { self.config.density(.metric($0)) },
                                              tinted: Set(Metric.allCases.filter { config.parts(.metric($0)).contains(.tinted) }), shown: shown, auto: picked == nil) }
        if settingsOpen { settings?.update(readings: readings, history: history, split: split, auto: auto.current, images: images, pictures: pictures) }
    }

    private func pick(_ m: Metric?) {
        picked = m
        panel.show(apps: nil)
        refreshApps()
        render()
        if shown == .wifi { networks.scan(); showNetworks() }
    }

    // MARK: Interaction

    /// Abscisse du clic dans le bouton. macOS recentre la position portée par l'événement sur l'icône :
    /// c'est donc le pointeur qui fait foi, et l'événement ne sert que de secours (autre écran, par exemple).
    private func clickX(in b: NSStatusBarButton, _ e: NSEvent?) -> CGFloat? {
        guard let w = b.window, let e, e.type == .leftMouseUp || e.type == .rightMouseUp else { return nil }
        let p = b.convert(w.convertPoint(fromScreen: pointer()), from: nil)
        if b.bounds.insetBy(dx: -4, dy: -12).contains(p) { return p.x }
        return e.window === w ? b.convert(e.locationInWindow, from: nil).x : nil
    }

    /// Info située à l'abscisse `x` du bouton groupé, et sa zone.
    private func segment(at x: CGFloat, in b: NSStatusBarButton) -> (slot: Slot, frame: NSRect)? {
        let inset = (b.bounds.width - (b.image?.size.width ?? 0)) / 2
        guard let s = segments.min(by: { abs($0.frame.midX + inset - x) - $0.frame.width / 2 < abs($1.frame.midX + inset - x) - $1.frame.width / 2 })
        else { return nil }
        return (s.slot, NSRect(x: s.frame.minX + inset, y: 0, width: s.frame.width, height: b.bounds.height))
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        clicks += 1
        bubble.hide()
        over = nil
        let e = NSApp.currentEvent
        let slot: Slot, item: NSStatusItem, area: NSRect
        if let g = group, g.button === sender {
            // Sans souris (clavier, VoiceOver) : la première info.
            guard let hit = segment(at: clickX(in: sender, e) ?? 0, in: sender) else { return }
            (slot, item, area) = (hit.slot, g, hit.frame)
        } else if let own = items.first(where: { $0.value.button === sender }) {
            (slot, item, area) = (own.key, own.value, sender.bounds)
        } else { return }
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            popover.close()
            let menu = buildMenu()
            // Pas attaché à l'icône : macOS lui donnerait au moins la largeur de toute la barre groupée.
            openMenu = menu
            menu.popUp(positioning: nil, at: NSPoint(x: area.minX, y: sender.isFlipped ? sender.bounds.maxY + 6 : -6), in: sender)
            openMenu = nil
            return
        }
        // Le panneau se ferme dès l'appui : ne pas le rouvrir au relâchement sur la même icône.
        if let c = closed, c.slot == slot, ProcessInfo.processInfo.systemUptime - c.time < 0.4 { return }
        let same = popover.isShown && anchor == slot
        popover.close()
        if same { return }
        anchor = slot
        popover.show(relativeTo: area, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        pick(slot.metric)
        schedule()
        tick()
    }

    func popoverWillClose(_ n: Notification) { closed = (anchor, ProcessInfo.processInfo.systemUptime) }
    func popoverDidClose(_ n: Notification) {
        guard !popover.isShown else { return }
        appQueue.async { self.apps.reset() }
        schedule()
    }

    @objc private func openSettings() {
        popover.close()
        if settings == nil {
            let s = SettingsController(config)
            s.onClose = { [weak self] in DispatchQueue.main.async { self?.schedule() } }
            s.window.center()
            settings = s
        }
        settings?.sync()
        NSApp.activate(ignoringOtherApps: true)
        settings?.window.makeKeyAndOrderFront(nil)
        settings?.window.makeFirstResponder(nil)   // sinon macOS sélectionne le premier seuil
        schedule()
        render()
        tick()
    }

    /// Reconstruit la fenêtre de réglages dans la nouvelle langue, au même endroit.
    private func translateSettings() {
        guard let old = settings else { return tick() }
        let open = old.window.isVisible, place = old.window.frame.origin, page = old.selection
        old.onClose = nil
        settings = nil
        if open {
            openSettings()
            settings?.window.setFrameOrigin(place)
            settings?.select(page)
        }
        old.window.close()
        if !open { tick() }
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let set = NSMenuItem(title: tr("Réglages…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        set.target = self
        menu.addItem(set)
        menu.addItem(NSMenuItem(title: tr("Quitter Braise", "Quit Braise"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }
    /// Menu invisible (app sans Dock), pour ⌘W et ⌘Q dans la fenêtre de réglages.
    private func shortcuts() -> NSMenu {
        let main = NSMenu(), sub = NSMenu(), i = NSMenuItem()
        sub.addItem(withTitle: tr("Fermer", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        sub.addItem(withTitle: tr("Quitter Braise", "Quit Braise"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        i.submenu = sub
        main.addItem(i)
        return main
    }
}

// MARK: Outils de développement

extension AppDelegate {
    /// Parcourt la vraie interface, avec des réglages à part. `shots` : dossier d'images facultatif.
    func selfTest(shots: URL?) {
        var ok = true, steps: [(wait: Double, run: () -> Void)] = []
        func check(_ name: String, _ v: Bool) { print(v ? "ok    " : "ÉCHEC ", name); ok = ok && v }
        func then(_ wait: Double, _ f: @escaping () -> Void) {
            steps.append((wait, f))
        }
        func shoot(_ v: NSView, _ name: String) {
            guard let shots else { return }
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                let old = v.window?.appearance
                v.window?.appearance = NSAppearance(named: look)
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                let img = NSImage(size: v.bounds.size, flipped: false) { r in
                    NSColor(white: look == .aqua ? 0.96 : 0.15, alpha: 1).setFill()
                    r.fill()
                    rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    return true
                }
                try? pngData(img, scale: 2).write(to: shots.appendingPathComponent("\(name)-\(look == .aqua ? "clair" : "sombre").png"))
                v.window?.appearance = old
            }
        }
        then(1) {
            self.popover.behavior = .applicationDefined   // un clic ailleurs ne doit pas fausser le test
            check("une seule icône par défaut", self.config.bar == [.auto] && self.items.count == 1)
            let missing = Metric.allCases.filter { !self.config.available.contains($0) }.map(\.title)
            print("       absents de ce Mac :", missing.isEmpty ? "aucun" : missing.joined(separator: ", "))
            self.items[.auto]?.button?.performClick(nil)
            let w = self.items[.auto]?.button?.window
            print("       icône \(w?.frame ?? .zero), visible : \(w?.occlusionState.contains(.visible) ?? false), panneau ouvert : \(self.popover.isShown)")
        }
        // BRAISE_COURT=1 : saute le parcours des mesures pour répéter le reste rapidement.
        for m in Metric.allCases where ProcessInfo.processInfo.environment["BRAISE_COURT"] == nil {
            then(1) { if self.config.available.contains(m) { self.panel.press(m) } }
            then(!m.hasApps ? 0.8 : m == .net || m == .band ? 4 : 2.6) {   // les applis demandent deux relevés
                guard self.config.available.contains(m), let r = self.readings[m] else { return }
                check("\(m.title) \(r.display(m).replacingOccurrences(of: "\n", with: " ")), \(self.panel.detailCount) détails, \(m.hasApps ? "\(self.panel.listed?.count ?? -1) applis" : "sans applis")",
                      self.popover.isShown && self.shown == m && self.panel.detailCount > 0 && (!m.hasApps || self.panel.listed != nil))
                if !self.popover.isShown { print("         panneau fermé") }
                for d in r.details { print("         \(d.name) : \(d.name.hasPrefix("IP") ? "(masquée)" : d.value)") }
                if [.cpu, .net, .band, .wifi, .disk, .battery].contains(m) { shoot(self.panel.view, "panneau-\(m.rawValue)") }
            }
        }
        then(0.5) { self.openSettings() }
        then(1.5) {
            check("réglages ouverts, panneau refermé", self.settingsOpen && !self.popover.isShown)
            shoot(self.settings!.window.contentView!, "reglages")
            self.settings!.toggle(.auto)
            check("dernière icône protégée", self.items.count == 1)
            self.settings!.toggle(.metric(.ram))
            for t in Ember.themes {
                self.settings!.choosePalette(t.name)
                check("thème \(t.name)", self.config.palette == t.name && Ember.hex(Ember.color(1)) == t.hex[2] && Ember.hex(Ember.color(0)) == t.hex[0])
            }
            self.settings!.setCustom("00FF00FF", "0000FFFF")
            check("couleurs personnalisées (\(self.config.palette ?? "–"), chargé \(Ember.hex(Ember.color(1)) ?? "–"))", self.config.palette == "00FF00FF-0000FFFF" && Ember.hex(Ember.color(1)) == "0000FFFF")
            var worst = CGFloat.infinity
            for t in Ember.themes.map(\.name) + ["00FF00FF-0000FFFF", "FFFFFFFF-000000FF"] {
                Ember.palette = Ember.palette(t)
                for (look, ground) in [(NSAppearance.Name.aqua, Ember.paper), (.darkAqua, Ember.slate)] {
                    NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                        for i in 0...10 { worst = min(worst, Ember.contrast(Ember.ink(Double(i) / 10).usingColorSpace(.sRGB)!, ground)) }
                    }
                }
            }
            Ember.palette = Ember.palette(self.config.palette)
            check("chiffres teintés lisibles, contraste minimal \(decimal(worst, 1))", worst >= 3.95)
            let plain = self.config.parts(.metric(.ram))
            self.settings!.togglePart(.metric(.ram), .tinted)
            check("teinte activée, reste inchangé", self.config.parts(.metric(.ram)) == plain.union(.tinted) && !self.config.parts(.metric(.cpu)).contains(.tinted))
            check("seuils de qualité", Quality.signal(-55) == .good && Quality.signal(-70) == .fair && Quality.signal(-82) == .poor
                  && Quality.internet([20, 30, 25]) == .good && Quality.internet([20, nil, 25]) == .fair && Quality.internet([180, 170]) == .fair
                  && Quality.internet([20, nil, nil]) == .poor && Quality.internet([nil]) == .poor && Quality.internet([]) == .unknown)
            self.settings!.choosePalette("Océan")
            check("liaison désactivée par défaut", self.config.link == .off && self.readings[.band]?.link == nil)
            self.settings!.chooseLink(.wifi)
            let base = self.items[.metric(.ram)]!.button!.image!.size.width
            for d in Density.allCases {
                self.settings!.chooseDensity(.metric(.ram), d)
                let now = self.items[.metric(.ram)]!.button!.image!.size.width
                check("densité \(d.title.lowercased()) : \(d.count(in: 38)) colonnes en barre, \(d == .normal ? 20 : d.count(in: 117)) en tuile, \(Int(now)) points",
                      self.config.density(.metric(.ram)) == d && self.config.density(.metric(.cpu)) == .normal && abs(now - base) <= 1 && d.count(in: 117) <= Density.samples)
            }
            check("ajout de la mémoire", Set(self.items.keys) == [.auto, .metric(.ram)])
            self.settings!.toggle(.auto)
            check("retrait du mode automatique", Set(self.items.keys) == [.metric(.ram)])
            let flat = self.items[.metric(.ram)]!.button!.image!.size
            self.settings!.togglePart(.metric(.ram), .stacked)
            let stack = self.items[.metric(.ram)]!.button!.image!.size
            check("valeur sous le libellé : \(Int(flat.width)) → \(Int(stack.width)) points", stack.width < flat.width && stack.height > flat.height)
            let w = stack.width
            self.settings!.togglePart(.metric(.ram), .columns)
            check("colonnes masquées, icône plus étroite", self.items[.metric(.ram)]!.button!.image!.size.width < w)
            let bare = self.items[.metric(.ram)]!.button!.image!.size.width
            self.settings!.chooseBackdrop("Prune")
            check("fond prune", self.config.background == "45203AFF" && self.items[.metric(.ram)]!.button!.image!.size.width == bare + 16)
            self.settings!.chooseBackdrop("Aucun")
            check("fond retiré", self.config.background == nil && self.items[.metric(.ram)]!.button!.image!.size.width == bare)
            self.settings!.chooseBackdrop("Nuit")
            self.settings!.chooseIcon(.metric(.ram), "Couches")
            check("icône à la place du libellé", self.config.icon(.metric(.ram), .ram) == "square.stack.3d.up" && self.config.icon(.metric(.cpu), .cpu) == nil)
            self.settings!.chooseIcon(.metric(.ram), "Texte")
            check("retour au texte, même largeur", self.config.icon(.metric(.ram), .ram) == nil && self.items[.metric(.ram)]!.button!.image!.size.width == bare + 16)
            self.settings!.chooseIcon(.auto, "Icône")
            check("icône en mode automatique", self.config.icon(.auto, .gpu) == "display")
            check("Wi-Fi : icône seule par défaut", self.config.icon(.metric(.wifi), .wifi) == "wifi" && self.config.parts(.metric(.wifi)) == .label)
            self.settings!.chooseIcon(.metric(.cpu), "Puce")
            let n = self.panel.tileCount
            self.settings!.togglePanel(.gpu)
            check("tuile retirée du panneau", self.panel.tileCount == n - 1)
            self.store.removeObject(forKey: "panel")
            self.config.bar = self.config.bar.filter { $0 != .auto } + Slot.all.filter { $0 != .auto && self.config.has($0) && !self.config.bar.contains($0) }
        }
        then(2.5) {
            let l = self.readings[.band]?.link
            check("signal Wi-Fi : \(l?.quality.title ?? "–")", l != nil && l!.quality != .unknown)
            for d in l?.details ?? [] { print("         \(d.name) : \(d.value)") }
            self.settings!.chooseLink(.internet)
        }
        then(8) {
            self.readings[.battery]?.charging = false   // en charge, la pile verte remplace l'icône choisie
            let l = self.readings[.band]?.link
            check("liaison Internet : \(l?.quality.title ?? "–")", l != nil && l!.quality != .unknown)
            for d in l?.details ?? [] { print("         \(d.name) : \(d.value)") }
            check("tout afficher : \(self.items.count) icônes", self.items.count == self.config.available.count)
            for s in self.config.bar { print("         \(s.title) à x=\(Int(self.items[s]?.button?.window?.frame.minX ?? -1))") }
            check("menu réduit à l'essentiel", self.buildMenu().items.map(\.title) == ["Réglages…", "Quitter Braise"])
            shoot(self.settings!.window.contentView!, "reglages-tout")
            let s = self.settings!
            for i in self.config.bar {
                let own = self.items[i]?.button?.image?.size ?? .zero, c = s.cell(i)!
                if c.scale < 1 { print("         \(i.title) réduit à \(percent(Double(c.scale)))") }
                c.performClick(nil)
                check("fiche \(i.title) : seule ouverte, dessin de \(Int(own.width)) points à taille réelle", s.selection == i && s.openSheets == 1 && c.isOn && c.scale == 1)
            }
            for i in [Slot.auto, .metric(.cpu), .metric(.band), .metric(.fan)] { s.select(i); shoot(s.window.contentView!, "fiche-\(i.key)") }
            s.select(nil)
            check("fiche Général", s.selection == nil && s.openSheets == 1)
            shoot(s.window.contentView!, "fiche-general")
            for m in [Metric.cpu, .temp, .fan] {
                let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 130, height: 26))
                v.image = Ember.statusImage(m, history: [0.1, 0.2, 0.4, 0.7, 1, 0.8, 0.5, 0.3], value: m == .cpu ? "38 %" : m == .temp ? "47 °C" : "2350 tr/min",
                                            parts: [.all, .stacked])
                let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = v
                shoot(v, "empile-\(m.rawValue)")
            }
            let tight = Parts([.label, .value, .stacked])
            func width(_ m: Metric, _ v: String, _ p: Parts, _ least: CGFloat = 0) -> CGFloat { Ember.statusImage(m, history: [], value: v, minWidth: least, parts: p).size.width }
            let layouts: [Parts] = [.all, tight, [.all, .stacked], [.value], [.label, .value], [.columns, .value]]
            check("largeur constante quelle que soit la valeur", Metric.allCases.allSatisfy { m in
                layouts.allSatisfy { p in Set(["–", "2", m.widest, "123456789 tr/min"].map { width(m, $0, p) }).count == 1 } })
            check("toutes les icônes existent", Metric.allCases.allSatisfy { m in
                m.icons.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil } })
            let (above, beside) = (Ember.statusImage(.ram, history: [], value: "5 %", parts: tight, icon: "memorychip").size,
                                   Ember.statusImage(.ram, history: [], value: "5 %", parts: [.label, .value], icon: "memorychip").size)
            check("icône empilée ou à gauche : \(Int(above.width)) et \(Int(beside.width)) points", above.width < beside.width && above.height > beside.height)
            check("légende du stockage", PanelController.ratio("611 Go", "995 Go") == "611 / 995 Go" && PanelController.ratio("611 Go", "2,0 To") == "611 Go / 2,0 To")
            // Barre de stockage presque vide, moyenne, pleine, dans chaque thème.
            let bars = NSImageView(frame: NSRect(x: 0, y: 0, width: 440, height: 180))
            bars.image = NSImage(size: bars.frame.size, flipped: false) { _ in
                let old = Ember.palette
                for (i, t) in Ember.themes.enumerated() {
                    Ember.palette = Ember.palette(t.name)
                    for (j, v) in [0.04, 0.5, 0.97].enumerated() {
                        Ember.gauge(v, in: NSRect(x: 8 + CGFloat(j) * 145, y: 150 - CGFloat(i) * 34, width: 117, height: 20), [("611 / 995 Go", .center)], size: 10.5)
                    }
                }
                Ember.palette = old
                return true
            }
            let stage5 = NSWindow(contentRect: bars.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage5.isReleasedWhenClosed = false
            stage5.contentView = bars
            shoot(bars, "stockage")
            // Liste de points d'accès fictifs.
            let points = AccessPointList(frame: NSRect(x: 0, y: 0, width: 443, height: 158))
            func ap(_ id: String, _ n: String, _ l: Double, _ now: Bool = false) -> AccessPoint {
                AccessPoint(id: "aa:bb:cc:dd:0\(id):1\(id)", name: n, level: l, band: l > 0.5 ? "5 GHz" : "2,4 GHz", channel: l > 0.5 ? 36 : 6, secured: true, current: now) }
            let near = [ap("1", "Maison", 0.9, true), ap("2", "Maison", 0.55), ap("3", "Atelier", 0.4), ap("4", "Un nom de réseau vraiment très long pour cette ligne", 0.2)]
            let stage6 = NSWindow(contentRect: points.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage6.isReleasedWhenClosed = false
            stage6.contentView = points
            points.show(near, access: .granted, searched: true, joining: near[2].id, hovering: false)
            shoot(points, "points-acces")
            points.show([near[3], near[1], near[0]], access: .granted, searched: true, joining: nil, hovering: true)
            check("liste stable sous le pointeur", points.order == [near[0], near[1], near[3]].map(\.id))
            points.show([near[3], near[1], near[0]], access: .granted, searched: true, joining: nil, hovering: false)
            check("liste triée sinon", points.order == [near[3], near[1], near[0]].map(\.id))
            points.show([], access: .unasked, searched: false, joining: nil, hovering: false)
            check("sans autorisation, aucune ligne", points.count == 0)
            check("arcs Wi-Fi selon la réception", [-50.0, -65, -66, -75, -76, -85, -86, -110].map { SystemSampler.arcs(SystemSampler.reception($0)) } == [3, 3, 2, 2, 1, 1, 0, 0]
                  && SystemSampler.arcs(0) == nil)
            check("largeur constante avec icône", Metric.allCases.allSatisfy { m in m.icons.allSatisfy { i in layouts.allSatisfy { p in
                Set([("–", []), ("5 %", [0.05]), (m.widest, [1])].map { (v: String, h: [Double]) in
                    Ember.statusImage(m, history: h, value: v, parts: p, icon: i.symbol).size.width }).count == 1 } } })
            // Planche des icônes : à côté de la valeur, empilées, puis les états du Wi-Fi.
            let board = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 230))
            func lay(_ imgs: [NSImage], _ y: CGFloat) {
                var x: CGFloat = 6
                for i in imgs { let v = NSImageView(frame: NSRect(x: x, y: y, width: i.size.width, height: 24)); v.image = i; board.addSubview(v); x += i.size.width + 10 }
            }
            for k in 0..<3 {
                let set = Metric.allCases.filter { $0.icons.count > k && $0 != .wifi && $0 != .band }
                lay(set.map { Ember.statusImage($0, history: [], value: "5", parts: .label, icon: $0.icons[k].symbol) }, 200 - CGFloat(k) * 26)
                lay(set.prefix(9).map { Ember.pill(Ember.statusImage($0, history: [], value: "38 %", parts: tight, icon: $0.icons[k].symbol), Ember.color(hex: k == 1 ? "F3E3C8FF" : "16294DFF")) }, 120 - CGFloat(k) * 28)
            }
            let air: [[Double]] = [[0.9], [0.6], [0.4], [0.1], [0], []]
            lay(air.map { Ember.statusImage(.wifi, history: $0, value: "", parts: .label, icon: "wifi") }
                + air.map { Ember.statusImage(.wifi, history: $0, value: "\(Int(($0.last ?? 0) * 100)) %", parts: tight.union(.tinted), icon: "wifi") }
                + [Ember.statusImage(.wifi, history: [0.6], value: "60 %", icon: "wifi"), Ember.statusImage(.cpu, history: [0.3, 0.6], value: "60 %", icon: "cpu")], 28)
            let stage4 = NSWindow(contentRect: board.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage4.isReleasedWhenClosed = false
            stage4.contentView = board
            shoot(board, "icones")
            check("largeur constante en mode automatique", layouts.allSatisfy { p in
                let room = AutoPicker.watched.map { width($0, "", p) }.max()!
                return AutoPicker.watched.allSatisfy { width($0, "5 %", p, room) == room } })
            // Toutes les valeurs que Braise peut écrire doivent tenir sans être réduites.
            let digits: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            check("place réservée suffisante pour les débits", (0...9).allSatisfy { e in [1.0, 9.94, 99.4].allSatisfy { k in
                let s = formatValue(.net, min(k * pow(10, Double(e)), 999e6)) as NSString
                return s.size(withAttributes: digits).width <= (Metric.net.widest as NSString).size(withAttributes: digits).width } })
            let strip = NSImageView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
            strip.image = Ember.row([(.cpu, "38 %"), (.ram, "73 %"), (.net, "2 Ko/s"), (.temp, "47 °C"), (.power, "6,2 W")].map { (m: Metric, v: String) in
                Ember.pill(Ember.statusImage(m, history: [], value: v, parts: tight), Ember.color(hex: "16294DFF")) }, gap: 4).image
            // Graphes fictifs aux trois densités, icônes puis tuiles.
            let wave = (0..<Density.samples).map { 0.45 + 0.35 * sin(Double($0) / 4) + 0.15 * sin(Double($0) * 1.7) }
            let two = wave.map { (down: $0, up: 1 - $0) }
            let demo = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 170))
            for (i, d) in Density.allCases.enumerated() {
                for (k, m) in [Metric.cpu, .band].enumerated() {
                    let icon = NSImageView(frame: NSRect(x: 10 + i * 157, y: 138 - k * 28, width: 145, height: 24))
                    icon.image = Ember.statusImage(m, history: wave, value: m == .cpu ? "38 %" : "↓ 12 Mo/s\n↑ 340 Ko/s", split: two, density: d)
                    demo.addSubview(icon)
                }
                let t = TileView(.cpu, frame: NSRect(x: 10 + i * 157, y: 8, width: 141, height: 92))
                t.history = wave; t.value = "38 %"; t.density = d
                demo.addSubview(t)
            }
            let stage = NSWindow(contentRect: demo.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage.isReleasedWhenClosed = false
            stage.contentView = demo
            shoot(demo, "densite")
            let themed = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 200)), current = Ember.palette
            // Une image par thème, figée tout de suite : la palette est lue au moment du dessin.
            for (i, t) in Ember.themes.enumerated() {
                Ember.palette = Ember.palette(t.name)
                let img = Ember.pill(Ember.statusImage(.cpu, history: (0..<12).map { Double($0) / 11 }, value: "38 %", count: 12), Ember.color(hex: "3A414DFF"))
                let v = NSImageView(frame: NSRect(x: 10, y: 165 - i * 34, width: 190, height: 30))
                v.image = NSImage(data: pngData(img, scale: 3)).map { $0.size = img.size; return $0 }
                themed.addSubview(v)
            }
            Ember.palette = current
            for (i, q) in [Quality.good, .fair, .poor, .unknown].enumerated() {
                let v = NSImageView(frame: NSRect(x: 210, y: 165 - i * 34, width: 150, height: 30))
                v.image = Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s", split: two, density: .high, link: q)
                themed.addSubview(v)
            }
            let tb = TileView(.band, frame: NSRect(x: 330, y: 100, width: 141, height: 92))
            tb.value = "↓ 12 Mo/s\n↑ 340 Ko/s"; tb.split = two; tb.link = Link(quality: .good, details: [])
            themed.addSubview(tb)
            let stage2 = NSWindow(contentRect: themed.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage2.isReleasedWhenClosed = false
            stage2.contentView = themed
            shoot(themed, "themes")
            // Chiffres teintés : chaque thème, du calme au chargé, sur fond clair et sombre.
            let inkView = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 210))
            for (i, t) in Ember.themes.enumerated() {
                Ember.palette = Ember.palette(t.name)
                for (g, ground) in ["3A414DFF", "FFFFFFFF"].enumerated() {
                    let row = Ember.row([(0.05, "5 %"), (0.4, "40 %"), (0.7, "70 %"), (1.0, "100 %")].map { l, v in
                        Ember.pill(Ember.statusImage(.ram, history: [l], value: v, parts: [.label, .value, .stacked, .tinted]), Ember.color(hex: ground)) }, gap: 4).image
                    let v = NSImageView(frame: NSRect(x: 5 + g * 215, y: 175 - i * 34, width: 210, height: 30))
                    v.image = NSImage(data: pngData(row, scale: 3)).map { $0.size = row.size; return $0 }
                    inkView.addSubview(v)
                }
            }
            Ember.palette = current
            let bandInk = Ember.pill(Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s", split: [(0.95, 0.1)], parts: [.label, .value, .tinted], link: .good), Ember.slate)
            let bv = NSImageView(frame: NSRect(x: 435, y: 175, width: 120, height: 30))
            bv.image = bandInk
            inkView.addSubview(bv)
            let stage3 = NSWindow(contentRect: inkView.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage3.isReleasedWhenClosed = false
            stage3.contentView = inkView
            shoot(inkView, "teintes")
            let holder = NSWindow(contentRect: strip.frame, styleMask: .borderless, backing: .buffered, defer: false)
            holder.isReleasedWhenClosed = false
            holder.contentView = strip
            shoot(strip, "serre")
            for b in Ember.backgrounds {
                let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 150, height: 30))
                v.image = Ember.pill(Ember.statusImage(.cpu, history: [0.1, 0.2, 0.4, 0.7, 1, 0.8, 0.5, 0.3], value: "38 %", parts: [.all, .stacked]), Ember.color(hex: b.hex))
                let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = v
                shoot(v, "fond-\(b.name)")
            }
            // L'icône seule, avec un trafic fictif dans les deux sens.
            let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 150, height: 26))
            v.image = Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s",
                                        split: [(0.2, 0.1), (0.5, 0.2), (0.8, 0.3), (1, 0.5), (0.7, 0.9), (0.4, 0.6), (0.6, 0.3), (0.8, 0.5)])
            let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = v
            shoot(v, "barre-band")
            self.settings!.slide(30)
            check("séparation 30 : icônes élargies", self.group == nil && self.config.bar.allSatisfy { s in
                self.items[s]!.length == self.items[s]!.button!.image!.size.width + 30 })
            self.config.bar = [.metric(.cpu), .metric(.ram), .metric(.band)]
            self.settings!.slide(4)
            let sum = self.config.bar.count - 1
            let loose = self.group!.button!.image!.size.width
            self.settings!.toggleCompact()
            let tightW = self.group!.button!.image!.size.width
            check("mode compact : \(Int(loose)) → \(Int(tightW)) points", self.config.compact && tightW < loose - 25 && self.segments.count == 3)
            check("mode compact : zones de clic dans l'ordre", zip(self.segments, self.segments.dropFirst()).allSatisfy { $0.frame.maxX < $1.frame.minX }
                  && self.segments[0].frame.minX >= 8 && self.segments[2].frame.maxX <= tightW - 8)
            check("débits abrégés", Metric.abridged("↓ 12 Mo/s\n↑ 676 o/s") == "↓ 12 M\n↑ 676 o" && Metric.abridged("1.8 MB/s") == "1.8 M" && Metric.abridged("38 %") == "38 %")
            check("largeur constante en compact", Metric.allCases.allSatisfy { m in Set(["–", m.widest, formatValue(m, 1), "123456789 W"].map {
                Ember.statusImage(m, history: [], value: $0, compact: true).size.width }).count == 1 })
            shoot(self.settings!.window.contentView!, "reglages-compact")
            // Chaque réglage de chaque valeur doit se voir dans la barre, compact ou non.
            var dead: [String] = []
            let kept = self.config.bar
            for m in Metric.allCases where self.config.available.contains(m) {
                let s = Slot.metric(m), parts = self.config.parts(s), icon = self.store.string(forKey: "icon." + s.key)
                self.config.bar = [s, .metric(m == .cpu ? .ram : .cpu)]
                self.config.setParts(.all, s)
                func bar() -> Data { pngData(self.group!.button!.image!) }
                for on in [true, false] {
                    self.config.gap = 4; self.config.compact = on
                    self.config.setIcon("", s)
                    let text = bar()
                    for p in [Parts.label, .columns, .value] { self.config.setParts(Parts.all.subtracting(p), s); if bar() == text { dead.append("\(m.title) \(p.rawValue) \(on)") } }
                    self.config.setParts(.all, s)
                    for i in m.icons { self.config.setIcon(i.symbol, s); if bar() == text { dead.append("\(m.title) \(i.name) \(on)") } }
                }
                self.config.compact = true
                self.store.set(icon, forKey: "icon." + s.key)
                self.config.setParts(parts, s)
            }
            self.config.bar = kept
            check("chaque libellé, icône, graphe et valeur a un effet \(dead)", dead.isEmpty)
            let lined = pngData(self.group!.button!.image!)
            self.settings!.toggleDividers()
            check("compact sans séparateur : même largeur, traits retirés", !self.config.dividers && self.group!.button!.image!.size.width == tightW && pngData(self.group!.button!.image!) != lined)
            shoot(self.settings!.window.contentView!, "reglages-compact-sans")
            self.settings!.toggleDividers()
            self.settings!.toggleCompact()
            check("séparation 4 : une icône groupée", self.group != nil && self.items.isEmpty && self.segments.count == 3
                  && self.group!.button!.image!.size.width == self.segments.reduce(CGFloat(sum * 4)) { $0 + $1.frame.width })
        }
        then(1.5) {
            let b = self.group!.button!, inset = (b.bounds.width - b.image!.size.width) / 2
            check("chaque info garde son clic", self.segments.allSatisfy { self.segment(at: $0.frame.midX + inset, in: b)?.slot == $0.slot })
            shoot(self.settings!.window.contentView!, "reglages-serre")
            // Glisse la 3e valeur jusqu'au bord gauche de l'aperçu, avec de vrais événements souris.
            let p = self.settings!.preview
            func mouse(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: p.convert(NSPoint(x: x, y: p.bounds.midY), to: nil), modifierFlags: [], timestamp: 0,
                                   windowNumber: p.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let from = p.frames()[2].frame.midX, to = p.frames()[0].frame.minX
            p.mouseDown(with: mouse(.leftMouseDown, from))
            p.mouseDragged(with: mouse(.leftMouseDragged, p.frames()[1].frame.midX - 30))
            check("en cours de glisser : la barre ne bouge pas encore", self.config.bar == [.metric(.cpu), .metric(.ram), .metric(.band)]
                  && p.frames().map(\.slot) == [.metric(.cpu), .metric(.band), .metric(.ram)])
            shoot(self.settings!.window.contentView!, "reglages-glisser")
            p.mouseDragged(with: mouse(.leftMouseDragged, to))
            p.mouseUp(with: mouse(.leftMouseUp, to))
            check("glisser-déposer : bande passante en premier", self.config.bar == [.metric(.band), .metric(.cpu), .metric(.ram)]
                  && self.segments.map(\.slot) == self.config.bar)
            p.mouseDown(with: mouse(.leftMouseDown, p.frames()[1].frame.midX))
            p.mouseUp(with: mouse(.leftMouseUp, p.frames()[1].frame.midX))
            check("simple clic : ordre inchangé", self.config.bar == [.metric(.band), .metric(.cpu), .metric(.ram)])
            self.settings!.window.close()
        }
        // Comme macOS : l'événement arrive au centre de l'icône, seul le pointeur est au bon endroit.
        for k in 0..<3 {
            then(0.8) {
                let b = self.group!.button!, inset = (b.bounds.width - b.image!.size.width) / 2
                let at = b.convert(NSPoint(x: self.segments[k].frame.midX + inset, y: b.bounds.midY), to: nil)
                self.pointer = { b.window?.convertPoint(toScreen: at) ?? .zero }
                let center = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.postEvent(NSEvent.mouseEvent(with: t, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: b.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                }
            }
            then(1) {
                let want = self.segments[k].slot.metric!
                check("clic sur \(want.title) : panneau sur \(self.shown.title) (clics reçus : \(self.clicks), ouvert : \(self.popover.isShown), bouton x=\(Int(self.group!.button!.window!.frame.minX)), visible : \(self.group!.button!.window!.occlusionState.contains(.visible)))", self.popover.isShown && self.shown == want)
            }
        }
        // Vrai clic droit sur l'icône groupée : le menu ne doit pas prendre la largeur de la barre.
        then(0.8) {
            self.popover.close()
            let b = self.group!.button!, center = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
            for t in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: b.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        then(1) {
            // La taille du menu lui-même : sa fenêtre compte aussi l'ombre.
            let w = self.openMenu?.size.width ?? 0
            check("menu du clic droit étroit : \(Int(w)) points, barre de \(Int(self.group!.button!.bounds.width))", w > 0 && w < 220)
            self.openMenu?.cancelTracking()
        }
        then(0.5) { check("menu refermé", self.openMenu == nil) }
        then(0.5) {
            self.popover.close()
            self.settings!.slide(16)
            check("séparation 16 : icônes de macOS", self.group == nil && self.items.count == 3)
        }
        func positions() -> [Slot] {
            self.items.sorted { $0.value.button!.window!.frame.minX < $1.value.button!.window!.frame.minX }.map(\.key)
        }
        then(1.5) {
            check("icônes séparées, ordre à l'écran : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            self.config.bar = [.metric(.ram), .metric(.band), .metric(.cpu)]
        }
        then(1.5) {
            check("nouvel ordre à l'écran : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            self.config.bar += [.metric(.disk)]
        }
        then(1.5) {
            check("ajout à droite : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            for k in self.store.dictionaryRepresentation().keys where ["bar", "mode", "panel", "columns", "interval", "background", "gap", "density", "palette", "link", "compact", "dividers", "bubble", "bubble.metrics", "alerts"].contains(k)
                || k.hasPrefix("alert.") || k.hasPrefix("columns.") || k.hasPrefix("density.") || k.hasPrefix("parts.") || k.hasPrefix("icon.") { self.store.removeObject(forKey: k) }
            self.apply()
            check("réglages d'une première installation", Set(self.items.keys) == [.auto] && self.config.background == nil)
            self.settings!.window.close()
        }
        // Textes de la fenêtre de réglages : libellés, listes, info-bulles et accessibilité.
        func texts(_ v: NSView) -> [String] {
            var t = [v.toolTip, v.accessibilityLabel()].compactMap { $0 }
            if let f = v as? NSTextField { t.append(f.stringValue) }
            if let p = v as? NSPopUpButton { t += p.itemTitles } else if let b = v as? NSButton { t.append(b.title) }
            return t + v.subviews.flatMap(texts)
        }
        let french = CharacterSet(charactersIn: "éèêàâçôûùîœÉÈÀÇ«»")
        func foreign(_ t: [String]) -> [String] { t.filter { $0.rangeOfCharacter(from: french) != nil && $0 != "Français" } }
        var before: Set<String> = []
        then(1) {
            check("réglages refermés", !self.settingsOpen)
            self.openSettings()
            before = Set(texts(self.settings!.window.contentView!))
            self.settings!.chooseLanguage(.en)
        }
        then(2.5) {
            let now = Set(texts(self.settings!.window.contentView!)), left = foreign(Array(now))
            check("réglages en anglais, sans relancer", self.settingsOpen && self.settings!.window.title == "Braise Settings" && self.config.language == .en)
            check("aucun texte français restant \(left)", left.isEmpty && now.count > 80)
            print("       identiques dans les deux langues :", before.intersection(now).filter { $0.rangeOfCharacter(from: .letters) != nil }.sorted().joined(separator: " | "))
            check("menu en anglais", self.buildMenu().items.map(\.title) == ["Settings…", "Quit Braise"])
            check("nombres anglais", formatValue(.net, 1.8e6) == "1.8 MB/s" && percent(0.5) == "50%" && formatValue(.power, 4.5) == "4.5 W" && formatValue(.fan, 1200) == "1200 rpm")
            let all = self.readings.flatMap { [$0.value.display($0.key)] + $0.value.details.flatMap { [$0.name, $0.value] } }
            check("mesures en anglais \(foreign(all))", foreign(all).isEmpty && !all.contains { $0.contains(" Mo") || $0.contains(" Go") || $0.contains(" %") })
            for (m, r) in self.readings.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("        ", m.title, "·", r.details.map(\.name).joined(separator: " | ")) }
            shoot(self.settings!.window.contentView!, "english-settings")
            self.items[.auto]?.button?.performClick(nil)
        }
        then(0.3) {
            var u = Usage(since: Date(timeIntervalSince1970: 0))
            u.feed(["en0": [1000, 100]], boot: "a"); u.feed(["en0": [1500, 150], "en5": [50, 5]], boot: "a")
            check("données : écarts et nouvelle interface", u.down == 1550 && u.up == 155)
            u.feed(["en0": [1600, 160]], boot: "a"); u.feed(["en0": [1600, 160], "en5": [10, 1]], boot: "a")
            check("données : interface rebranchée", u.down == 1660 && u.up == 166)
            u = Usage(u.saved)!
            u.feed(["en0": [2000, 200]], boot: "b")
            check("données : enregistrées, puis Mac redémarré", u.down == 3660 && u.up == 366)
            u.reset(); u.feed(["en0": [2300, 230]], boot: "b")
            check("données : remise à zéro", u.down == 300 && u.up == 30 && abs(u.since.timeIntervalSinceNow) < 5)
            var w = Usage(since: Date()); w.feed(["en0": [(1 << 32) - 10, 0]], boot: "a"); w.reset(); w.feed(["en0": [20, 0]], boot: "a")
            check("données : compteur de 4 Go dépassé", w.down == 30)
            let t = AppTraffic(store: UserDefaults(suiteName: "local.braise.selftest.traffic")!)
            let head = ",bytes_in,bytes_out,\n"
            t.reset()
            t.test(head + "launchd.1,900,90,\nParti.999999,500,50,\n" + head + "launchd.1,1000,190,\nPar")   // ligne coupée en deux
            t.test("ti.999999,2500,60,\nNouveau, un.999998,10,5,\n" + head)
            let top = t.top().apps
            check("applis : écarts seulement, classés \(top.map { "\($0.name) \(Int($0.split!.down))/\(Int($0.split!.up))" })",
                  top.map(\.name).prefix(2) == ["Parti", "launchd"] && top.last?.name == "Nouveau, un" && top[0].split! == (2000, 10) && top[1].split! == (100, 100))
            UserDefaults.standard.removePersistentDomain(forName: "local.braise.selftest.traffic")
            self.panel.press(.net)
        }
        then(2.5) {
            shoot(self.panel.view, "english-net")
            let d = self.readings[.net]!.details
            check("fiche Données : consommation, sans débit", d.prefix(4).map(\.name) == ["Received", "Sent", "Total", "Since"] && !d.contains { $0.value.hasSuffix("/s") } && !self.panel.reset.isHidden)
            self.panel.reset.performClick(nil)
        }
        then(1.5) {
            let u = Usage(self.store.dictionary(forKey: "usage"))
            check("bouton de remise à zéro", u.map { $0.down < 50_000_000 && abs($0.since.timeIntervalSinceNow) < 10 } ?? false)
            shoot(self.panel.view, "english-net-reset")
        }
        for m in [Metric.wifi, .battery, .disk, .cpu] {
            then(0.8) { self.panel.press(m) }
            then(m.hasApps ? 2.5 : 0.8) { shoot(self.panel.view, "english-\(m.rawValue)") }
        }
        then(0.5) {
            self.popover.close()
            self.config.bar = [.metric(.cpu), .metric(.ram), .metric(.band), .metric(.disk)]
            self.config.compact = true
            check("bulle : nom et icône par défaut", self.config.bubble == .both && self.hoverTimer != nil)
            self.refreshTops(now: true)
        }
        func point(_ b: NSStatusBarButton) { let f = b.window!.frame, p = NSPoint(x: f.midX, y: f.midY); self.pointer = { p } }
        then(2) { self.refreshTops(now: true) }
        then(0.7) { point(self.group!.button!) }
        for style in [BubbleStyle.both, .name, .icon] {
            then(0.2) { self.settings!.chooseBubble(style) }
            then(1) {
                let f = self.bubble.frame, w = self.group!.button!.window!, rows = self.bubble.rows
                check("bulle \(style.title), \(Int(f.width))×\(Int(f.height)) : \(rows.filter { $0.path != nil }.map { "\($0.title) → \($0.name) \($0.value)" })",
                      rows.count == self.tops.values.filter { !$0.isEmpty }.count + (self.accessPoint == nil ? 0 : 1) && rows.prefix(2).map(\.title) == ["CPU", "Memory"]
                      && self.config.bubble == style && f.maxY <= w.frame.minY && w.screen!.frame.contains(f))
                let ap = rows.last
                check("bulle : point d'accès courant (\(ap?.value ?? "–"))", !self.config.available.contains(.wifi) || ap?.title == "Wi-Fi" && ap?.path == nil && ap?.name.isEmpty == false)
                shoot(self.bubble.view, "bulle-\(style.rawValue)")
            }
        }
        then(0.2) { self.group!.button!.performClick(nil) }
        then(0.8) { check("bulle : fermée par le panneau", self.popover.isShown && self.bubble.rows.isEmpty); self.popover.close() }
        then(1.2) {
            check("bulle : attend que la souris bouge", self.bubble.rows.isEmpty)
            let p = self.pointer(); self.pointer = { NSPoint(x: p.x + 2, y: p.y) }
        }
        then(1) { check("bulle : revient ensuite", !self.bubble.rows.isEmpty); self.pointer = { NSPoint(x: 300, y: 300) } }
        then(0.6) {
            check("bulle : fermée en quittant la barre", self.bubble.rows.isEmpty)
            self.config.gap = 16; self.config.compact = false
        }
        then(1.2) { point(self.items[.metric(.ram)]!.button!) }
        then(1) {
            check("bulle, icônes séparées : mêmes lignes", self.bubble.rows.count >= 2)
            self.settings!.toggleBubble(.cpu); self.settings!.toggleBubble(.band); self.settings!.toggleBubble(.gpu)
            check("colonne Bulle", self.config.bubbleMetrics == [.ram, .gpu, .wifi].filter { self.config.available.contains($0) } && self.settings!.toggleBubble(.disk) == false)
        }
        then(0.5) {
            check("bulle : catégories décochées retirées", self.bubble.rows.first?.title == "Memory" && !self.bubble.rows.contains { ["CPU", "Bandwidth"].contains($0.title) })
            for m in self.config.bubbleMetrics { self.settings!.toggleBubble(m) }
        }
        then(0.5) { check("bulle : rien de coché, pas de bulle", self.bubble.rows.isEmpty && self.config.bubbleMetrics.isEmpty); self.settings!.chooseBubble(.off) }
        then(0.2) { check("bulle : arrêtée avec « Aucune »", self.hoverTimer == nil) }
        // Attention : la mémoire, jamais à 1 % ni à 100 %, passe d'un côté ou de l'autre du seuil.
        var flips: [(time: TimeInterval, on: Bool)] = [], width: CGFloat = 0
        func ram() -> NSImage { self.items[.metric(.ram)]!.button!.image! }
        then(0.2) {
            check("attention : arrêtée par défaut", self.config.alerts.isEmpty && self.config.alertLevel(.battery) == 20 && !self.config.alertAbove(.battery) && self.config.alertLevel(.cpu) == 80 && self.config.alertAbove(.cpu) && self.config.alertPace(.ram) == .normal && self.config.alertDelay(.ram) == 0 && !self.config.alertInPanel(.ram) && self.blinkTimer == nil)
            width = ram().size.width
            check("attention : réglable pour toutes les infos", Metric.allCases.allSatisfy { self.settings!.alertText($0) != nil })
            for (m, typed, shown, under, over) in [(Metric.net, "500 KB/s", "0.5 MB/s", 0.4e6, 0.6e6), (.band, "2.5", "2.5 MB/s", 2.4e6, 2.6e6), (.io, "1 GB/s", "1000 MB/s", 900e6, 1100e6), (.temp, "70", "70 °C", 69, 71),
                                                   (.fan, "3000 rpm", "3000 rpm", 2999, 3001), (.power, "7,5", "7.5 W", 7.4, 7.6), (.cpu, "50", "50%", 0.49, 0.51), (.gpu, "50", "50%", 0.49, 0.51), (.disk, "1 TB", "1000 GB", 990e9, 1010e9),
                                                   (.wifi, "50", "50%", 0.49, 0.51), (.battery, "50", "50%", 0.49, 0.51)] {
                self.config.alerts = [m]
                self.settings!.setAlert(m, above: true, typed)
                let a = Reading(level: 0, raw: under), b = Reading(level: 0, raw: over), text = self.settings!.alertText(m)
                let up = !self.config.isAlert(m, a) && self.config.isAlert(m, b)
                self.config.setAlertAbove(false, m)
                check("attention \(m.title) : « \(typed) » → \(text ?? "–"), sous et sur", text == shown && up && self.config.isAlert(m, a) && !self.config.isAlert(m, b))
            }
            var two = Reading(level: 0, raw: 4e6); two.watched = 2e6
            self.config.alerts = [.band]
            check("attention bande passante : le plus rapide des deux sens", self.config.isAlert(.band, two))
            self.config.alerts = [.battery]
            self.config.setAlertAbove(false, .battery)
            var cell = Reading(level: 0.1, raw: 0.1)
            let empty = self.config.isAlert(.battery, cell)
            cell.charging = true
            check("attention batterie : s'arrête pendant la charge", empty && !self.config.isAlert(.battery, cell))
            for (name, p) in [("libellé et valeur", Parts([.label, .value])), ("empilé", [.label, .value, .stacked]), ("valeur seule", [.value]), ("tout", .all)] {
                for icon in [nil] + Metric.battery.icons.map({ Optional($0.symbol) }) {
                    let i = [false, true].map { Ember.statusImage(.battery, history: [0.17], value: "17%", parts: p, charging: $0, icon: icon, compact: true) }
                    check("charge visible, même largeur : \(name), \(icon ?? "texte")", i[0].size == i[1].size && pngData(i[0], scale: 2) != pngData(i[1], scale: 2))
                }
            }
            self.config.alerts = [.disk]
            let free = self.readings[.disk]?.watched
            self.config.setAlertLevel(100_000, .disk)
            let low = self.config.isAlert(.disk, self.readings[.disk])
            self.config.setAlertLevel(0, .disk)
            check("attention stockage : espace libre réel (\(free.map(formatBytes) ?? "–"))", free != nil && low && !self.config.isAlert(.disk, self.readings[.disk]))
            func ink(_ m: Metric, _ dim: Bool) -> Data { pngData(Ember.statusImage(m, history: [], value: m == .band ? "↓ 5 MB/s\n↑ 1 MB/s" : "42", dim: dim), scale: 2) }
            check("attention : chaque dessin change", Metric.allCases.allSatisfy { ink($0, false) != ink($0, true) })
            self.config.alerts = []
            check("attention : case cochée", self.settings!.toggleAlert(.ram) && self.config.alerts == [.ram])
            self.settings!.choosePace(.ram, .fast); self.settings!.setAlert(.ram, above: false, "1")
            check("attention : sous 1 %, rien ne clignote", self.blinkTimer == nil && !self.isDim(.ram) && self.config.alertPace(.cpu) == .normal)
            var r = Reading(level: 0.2, raw: 0.196)
            self.settings!.setAlert(.ram, above: false, "20")
            let edge = self.config.isAlert(.ram, r)
            r.raw = 0.194
            check("attention : 20 % n'est pas sous 20 %, 19 % oui", !edge && self.config.isAlert(.ram, r) && !self.config.isAlert(.cpu, r))
            self.settings!.setAlert(.ram, above: true, "80 %")
            r.raw = 0.804
            let top = self.config.isAlert(.ram, r)
            r.raw = 0.806
            check("attention : 80 % n'est pas sur 80 %, 81 % oui", !top && self.config.isAlert(.ram, r))
            self.settings!.setAlert(.ram, above: true, "250")
            check("attention : seuil limité à 100 %", self.config.alertLevel(.ram) == 100 && self.blinkTimer == nil)
            self.settings!.setAlert(.ram, above: true, "abc")
            check("attention : saisie invalide ignorée", self.config.alertLevel(.ram) == 100 && self.settings!.alertText(.ram) == "100%")
            self.settings!.setAlert(.ram, above: false, "100")
            check("attention : sous 100 %, clignote", self.blinkTimer != nil)
            self.settings!.setAlert(.ram, above: true, "1")
            check("attention : sur 1 %, clignote, sans toucher aux autres", self.blinkTimer != nil && self.config.alertLevel(.cpu) == 50 && self.config.alertLevel(.battery) == 50)
        }
        // Horloge figée à un instant du clignotement, compté depuis son début.
        func freeze(_ t: Double, _ m: Metric = .ram) { let start = self.lit[m]!; self.clock = { start + t }; self.render() }
        func thaw() { self.clock = { ProcessInfo.processInfo.systemUptime }; self.render() }
        then(0.05) {
            let t = Timer(timeInterval: 0.01, repeats: true) { t in
                flips.append((ProcessInfo.processInfo.systemUptime, self.isDim(.ram)))
                if flips.count >= 330 { t.invalidate() }
            }
            RunLoop.main.add(t, forMode: .common)
        }
        then(4) {
            let turns = zip(flips, flips.dropFirst()).filter { $0.on != $1.on }.map(\.1), spans = zip(turns, turns.dropFirst()).map { (off: $0.on, time: $1.time - $0.time) }
            let on = spans.filter { !$0.off }.map(\.time), off = spans.filter(\.off).map(\.time)
            check("attention : allumé \(on.map { Int($0 * 1000) }) ms, éteint \(off.map { Int($0 * 1000) }) ms",
                  on.count >= 2 && off.count >= 2 && on.allSatisfy { abs($0 - 0.5) < 0.08 } && off.allSatisfy { abs($0 - 0.3) < 0.08 })
            freeze(0.1); let a = pngData(ram(), scale: 2)
            shoot(self.settings!.window.contentView!, "attention-fort")
            freeze(0.6); let b = pngData(ram(), scale: 2)
            shoot(self.settings!.window.contentView!, "attention-faible")
            check("attention : l'image change, largeur constante", a != b && ram().size.width == width)
            thaw()
            self.settings!.choosePace(.ram, .slow)
            func dark(_ m: Metric, _ t: Double) -> Bool { freeze(t, m); defer { thaw() }; return self.isDim(m) }
            check("attention : lent, 2 s puis 300 ms", !dark(.ram, 1.9) && dark(.ram, 2.1) && dark(.ram, 2.25) && !dark(.ram, 2.4) && !dark(.ram, 4.2) && dark(.ram, 4.4))
            // Deux infos, deux rythmes : le minuteur suit le plus rapide, chacune garde le sien.
            self.settings!.setAlert(.cpu, above: false, "100"); self.settings!.toggleAlert(.cpu); self.settings!.choosePace(.cpu, .fast)
            check("attention : un rythme par info", dark(.cpu, 0.6) && !dark(.cpu, 0.9) && !dark(.ram, 0.6) && dark(.ram, 2.1))
            self.settings!.toggleAlert(.cpu)
            self.settings!.toggleAlert(.ram)
            check("attention : décochée, tout s'arrête", self.blinkTimer == nil && !self.isDim(.ram))
            self.settings!.setDelay(.ram, "2 min")
            let long = self.config.alertDelay(.ram)
            self.settings!.setDelay(.ram, "3 s")
            check("attention : délai saisi", long == 120 && self.config.alertDelay(.ram) == 3 && self.config.alertDelay(.cpu) == 0)
            self.settings!.toggleAlert(.ram)
            check("attention : rien avant le délai", self.since[.ram] != nil && self.blinkTimer == nil)
        }
        then(1.5) { self.render(); check("attention : toujours rien à mi-délai", self.blinkTimer == nil) }
        then(4) {
            check("attention : clignote après le délai", self.blinkTimer != nil && self.alerting == [.ram])
            self.settings!.setAlert(.ram, above: false, "1"); self.settings!.setAlert(.ram, above: false, "100")
            check("attention : le délai repart à zéro quand le seuil n'est plus passé", self.blinkTimer == nil && self.since[.ram] != nil)
            self.settings!.setDelay(.ram, "0"); self.settings!.toggleAlertInPanel(.ram)
            check("attention : aussi dans le panneau", self.config.alertInPanel(.ram) && !self.config.alertInPanel(.cpu))
            self.items[.metric(.cpu)]!.button!.performClick(nil)
        }
        then(1) {
            freeze(2.1)
            check("attention : pastille éteinte au temps faible", self.popover.isShown && self.panel.alerts == [.ram: false])
            freeze(1)
            check("attention : pastille allumée au temps fort", self.panel.alerts == [.ram: true])
            shoot(self.panel.view, "panneau-attention")
            self.config.setAlertInPanel(false, .ram)
            freeze(2.1)
            check("attention : seulement dans la barre", self.panel.alerts.isEmpty && self.isDim(.ram))
            self.config.setAlertInPanel(true, .ram)
            self.config.bar = [.metric(.cpu)]
            freeze(2.1)
            check("attention : seulement dans le panneau", self.panel.alerts == [.ram: false])
            thaw()
            self.popover.close()
        }
        then(0.8) {
            self.render()
            check("attention : arrêtée quand le panneau se ferme", self.blinkTimer == nil)
            self.config.alerts = []
        }
        then(0.5) {
            self.config.language = .fr
            check("retour au français", percent(0.5) == "50 %" && self.buildMenu().items.first?.title == "Réglages…")
            exit(ok ? 0 : 1)
        }
        // Chaque étape n'est programmée qu'après la précédente : macOS décale les échéances lointaines (~10 %).
        func next(_ i: Int) {
            guard i < steps.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[i].wait) { steps[i].run(); next(i + 1) }
        }
        next(0)
    }
}

/// `--wifi` : ce que Braise voit des réseaux, sans en écrire les noms ni changer de connexion.
/// À lancer par `open`, pour que macOS applique bien l'autorisation de Braise.
func wifiReport() {
    setbuf(stdout, nil)
    let n = Networks()
    var rounds = 0
    n.onChange = {
        guard n.searched else { return }
        rounds += 1
        let names = Array(Set(n.list.map(\.name))).sorted()
        print("recherche \(rounds) : \(n.list.count) points d'accès, \(names.count) réseaux")
        for a in n.list {
            print("  réseau \(names.firstIndex(of: a.name)! + 1), \(a.band), canal \(a.channel), \(percent(a.level)), protégé : \(a.secured), connu du Mac : \(Networks.known(a.name)), retenu : \(Networks.password(a.name) != nil)\(a.current ? ", CONNECTÉ" : "")")
        }
        if rounds == 3 { exit(0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { n.scan() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { print("autorisation : \(n.access)"); if n.access == .unasked { n.ask() } }
    // Laisse le temps de répondre à la demande de macOS.
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in if !n.searched { n.scan() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 90) { print("fin : \(n.access)"); exit(1) }
}

let args = CommandLine.arguments
let app = NSApplication.shared
if args.count == 3, args[1] == "--iconset" {
    let dir = URL(fileURLWithPath: args[2])
    for s in [16, 32, 128, 256, 512] {
        try pngData(Ember.appIcon(CGFloat(s))).write(to: dir.appendingPathComponent("icon_\(s)x\(s).png"))
        try pngData(Ember.appIcon(CGFloat(s * 2))).write(to: dir.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
    }
} else if let i = args.firstIndex(of: "--demarrage") {   // `--demarrage [oui]` : état de l'ouverture au démarrage, ou l'active
    let s = SMAppService.mainApp
    print("avant :", s.status.rawValue)
    if args.last == "oui", i < args.count - 1 { do { try s.register() } catch { print("refus :", error) } }
    print("après :", s.status.rawValue, "(1 = active)")
} else if args.contains("--wifi") {
    app.setActivationPolicy(.accessory)
    wifiReport()
    app.run()
} else {
    let testing = args.count > 1 && args[1] == "--selftest", suite = "local.braise.selftest"
    let store = testing ? UserDefaults(suiteName: suite)! : .standard
    if testing { store.removePersistentDomain(forName: suite); store.set("fr", forKey: "language"); setbuf(stdout, nil) }
    let delegate = AppDelegate(store: store)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    if testing { delegate.selfTest(shots: args.count > 2 ? URL(fileURLWithPath: args[2]) : nil) }
    app.run()
}
