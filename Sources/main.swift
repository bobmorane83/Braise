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

// Rien n'est privé ici : l'autotest (Tests/) lit et pilote ces membres.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let store: UserDefaults
    var config: Config!
    var items: [Slot: NSStatusItem] = [:]
    var pool: [NSStatusItem] = []   // icônes séparées ; `items` dit quelle valeur chacune montre
    var own: [Slot: NSStatusItem] = [:], ownName = "Braise-info-"   // infos séparées : chacune garde son icône, donc sa place
    var group: NSStatusItem?   // remplace `items` quand la séparation est serrée
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }   // remplacé dans l'autotest
    var clicks = 0   // lu par l'autotest
    var segments: [(slot: Slot, frame: NSRect)] = []
    let popover = NSPopover()
    let panel = PanelController()
    var settings: SettingsController?
    let updater: Updater
    var updates: UpdateController?   // fenêtre « Mises à jour »
    let system: SystemSampler
    let traffic: AppTraffic
    let networks = Networks()
    let apps = AppSampler(), tipApps = AppSampler()
    lazy var bubble = Bubble()
    var hoverTimer: Timer?, over: (window: NSWindow, since: TimeInterval)?, lastPoint = NSPoint.zero
    var tops: [Metric: [AppUsage]] = [:], accessPoint: (name: String, detail: String)?, topsAt: TimeInterval = 0, topsFor: [String] = [], topsRound = 0   // contenu de la bulle
    var tempAt: TimeInterval = -100   // dernier relevé de température
    var drawn: [Slot: (key: String, image: NSImage)] = [:], groupKey = "", redraws = 0   // icônes déjà dessinées ; `redraws` est lu par l'autotest
    let sysQueue = DispatchQueue(label: "braise.system", qos: .utility)
    let appQueue = DispatchQueue(label: "braise.apps", qos: .utility)
    var timer: Timer?
    var auto = AutoPicker()
    var history: [Metric: [Double]] = [:]
    var split: [Ember.Split] = []
    var readings: [Metric: Reading] = [:]
    var appsBusy = false
    var openMenu: NSMenu?   // menu du clic droit, tant qu'il est ouvert
    // Alerte : depuis quand chaque seuil est passé, et infos qui clignotent.
    var blinkTimer: Timer?, since: [Metric: TimeInterval] = [:], alerting: Set<Metric> = []
    var lit: [Metric: TimeInterval] = [:], dimmed: Set<Metric> = []   // début du clignotement, et infos éteintes en ce moment
    var hidCopies = false
    var display = { Display.main }, screenTimer: Timer?   // écran principal ; remplacé dans l'autotest
    var clock = { ProcessInfo.processInfo.systemUptime }
    var anchor: Slot = .auto
    var closed: (slot: Slot, time: TimeInterval)?
    var picked: Metric?   // mesure détaillée dans le panneau ; nil = suit le mode automatique

    init(store: UserDefaults) {
        self.store = store
        system = SystemSampler(store: store)
        traffic = AppTraffic(store: store)
        updater = Updater(store: store)
        Language.current = Language.saved(in: store).resolved
        super.init()
    }

    var shown: Metric { picked ?? auto.current }
    var settingsOpen: Bool { settings?.window.isVisible ?? false }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Premier relevé : point de départ des débits, et inventaire de ce que ce Mac sait mesurer.
        readings = sysQueue.sync { system.sample() }
        config = Config(store: store, available: Set(readings.keys))
        if let d = display() { config.move(to: d) }   // l'écran a pu changer pendant que Braise était fermée
        config.onChange = { [weak self] in self?.apply() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.delegate = self
        panel.onPick = { [weak self] in self?.pick($0) }
        panel.points.onAsk = { [weak self] in self?.networks.ask() }
        panel.points.onPick = { [weak self] in self?.join($0) }
        networks.onChange = { [weak self] in self?.showNetworks() }
        panel.onSettings = { [weak self] in self?.openSettings() }
        panel.onBackup = { [weak self] in
            guard let self else { return }
            self.system.timeMachine.start { DispatchQueue.main.async { self.tick() } }
            self.tick()
        }
        panel.onReset = { [weak self] in
            guard let self else { return }
            self.traffic.reset()
            self.sysQueue.async { self.system.resetUsage() }
            self.tick()
        }
        NSApp.mainMenu = shortcuts()
        traffic.start()
        updater.onChange = { [weak self] in self?.updates?.sync() }
        updater.onOpen = { [weak self] in self?.showUpdates() }
        updater.isBusy = { [weak self] in self.map { $0.popover.isShown || $0.settingsOpen || $0.openMenu != nil || $0.updates?.window.isVisible == true } ?? false }
        #if !AUTOTEST
        updater.start()
        #endif
        apply()
    }
    func applicationWillTerminate(_ n: Notification) {
        sysQueue.sync { system.saveUsage() }
        traffic.stop()
    }
    /// Relancer l'app ouvre les réglages : utile si macOS masque les icônes.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    /// Brancher ou débrancher un écran envoie plusieurs avis de suite, avec des états passagers : on attend le calme.
    @objc func screensChanged() {
        screenTimer?.invalidate()
        screenTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.followScreen() }
    }
    /// Refait à chaque dessin : macOS recrée les copies quand un écran ou une icône arrive.
    func hideCopies() {
        let main = config.mainOnly ? display()?.id : nil
        guard main != nil || hidCopies else { return }
        hidCopies = main != nil
        Copies.show(only: main, Array(items.values) + [group].compactMap { $0 })
    }
    func followScreen() {
        guard let d = display() else { return }
        if config.perScreen { popover.close() }
        if !config.move(to: d) { settings?.sync() }   // même configuration : seul le nom de l'écran peut changer
    }

    /// Applique la configuration : icônes, tuiles, cadence.
    func apply() {
        Ember.palette = Ember.palette(config.palette)
        let spoken = config.language.resolved
        if spoken != Language.current {
            Language.current = spoken
            NSApp.mainMenu = shortcuts()
            rebuildUpdates()
            DispatchQueue.main.async { self.rebuildSettings() }   // la liste qui vient de servir est dans cette fenêtre
        }
        let mode = config.link
        sysQueue.async { self.system.linkMode = mode }
        let wanted = config.grouped || config.separate ? [] : config.bar, alone = config.separate ? config.bar : []
        if !config.grouped, let g = group {
            NSStatusBar.system.removeStatusItem(g)
            group = nil
        } else if config.grouped, group == nil {
            group = makeItem("Braise-groupe")
        }
        while pool.count > wanted.count { NSStatusBar.system.removeStatusItem(pool.removeLast()) }
        while pool.count < wanted.count { pool.append(makeItem("Braise-\(pool.count + 1)")) }
        for s in own.keys where !alone.contains(s) { NSStatusBar.system.removeStatusItem(own.removeValue(forKey: s)!) }
        // macOS pose chaque nouvelle icône à gauche des autres, sauf si l'utilisateur lui a déjà choisi une place.
        for s in alone.reversed() where own[s] == nil { own[s] = makeOwn(s) }
        // Les icônes neuves n'ont leur place définitive qu'un instant plus tard.
        for t in [0.2, 0.8] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.render() } }
        watchPointer()
        panel.layout(config.panel)
        popover.contentSize = panel.size
        dress()
        settings?.sync()
        schedule()
        render()
    }
    /// Thème choisi, sur tout ce que Braise ouvre ; la barre des menus reste à macOS.
    func dress() {
        let a = config.look.appearance
        popover.appearance = a
        bubble.appearance = a
        settings?.window.appearance = a
        updates?.window.appearance = a
        NSColorPanel.shared.appearance = a
    }

    /// Où macOS note la place d'une icône déplacée avec ⌘ + glisser : sa distance au bord droit.
    func placeKey(_ s: Slot) -> String { "NSStatusItem Preferred Position " + ownName + s.key }
    /// macOS efface cette note quand l'icône est retirée, parfois un peu après : Braise en garde une copie et la lui rend.
    func makeOwn(_ s: Slot) -> NSStatusItem {
        let d = UserDefaults.standard
        if d.object(forKey: placeKey(s)) == nil, let p = store.object(forKey: "place." + s.key) { d.set(p, forKey: placeKey(s)) }
        return makeItem(ownName + s.key)
    }
    /// Après un déplacement, retient aussi la place des autres infos : sans note, macOS les remettrait toutes à gauche.
    func rememberPlaces() {
        let d = UserDefaults.standard
        let now = own.compactMap { s, i in i.button?.window.map { (slot: s, x: Double($0.frame.minX)) } }
        let moved = now.compactMap { n in (d.object(forKey: placeKey(n.slot)) as? Double).map { (n.slot, n.x, $0) } }
            .filter { store.object(forKey: "place." + $0.0.key) as? Double != $0.2 }
        guard let (_, x, place) = moved.first, now.count == own.count, now.allSatisfy({ $0.x > 0 }) else { return }
        for n in now {
            let p = moved.first { $0.0 == n.slot }?.2 ?? place + x - n.x
            store.set(p, forKey: "place." + n.slot.key)
            d.set(p, forKey: placeKey(n.slot))
        }
    }
    /// Infos de gauche à droite, telles qu'on les voit : séparées, c'est l'utilisateur qui les range dans la vraie barre.
    var onScreen: [Slot] {
        guard config.separate else { return config.bar }
        let x = config.bar.map { own[$0]?.button?.window?.frame.minX ?? 0 }
        return config.bar.indices.sorted { (x[$0], $0) < (x[$1], $1) }.map { config.bar[$0] }
    }

    /// macOS décide où vont les icônes et s'en souvient ; on répartit donc les valeurs dedans, de gauche à droite.
    func assign() {
        if config.separate {
            items = own
            return rememberPlaces()
        }
        let x = pool.map { $0.button?.window?.frame.minX ?? 0 }
        let sorted = pool.indices.sorted { (x[$0], $0) < (x[$1], $1) }.map { pool[$0] }
        items = config.grouped ? [:] : Dictionary(uniqueKeysWithValues: zip(config.bar, sorted))
    }
    func makeItem(_ name: String) -> NSStatusItem {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        i.autosaveName = name
        i.button?.target = self
        i.button?.action = #selector(clicked(_:))
        i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return i
    }

    func schedule() {
        timer?.invalidate()
        let every = popover.isShown || settingsOpen ? min(1, config.interval) : config.interval
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = every * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func tick() {
        // Fenêtres fermées, on ne relève que le nécessaire (les capteurs coûtent plus cher).
        var wanted = Set(AutoPicker.watched).union(config.bar.compactMap(\.metric)).union(config.alerts.filter(config.alertInPanel)).union(config.awaited)
        let now = ProcessInfo.processInfo.systemUptime
        if popover.isShown || settingsOpen { wanted = Set(Metric.allCases) }   // y compris celles qui ne répondaient pas encore
        // Interroger tous les capteurs de température est long : hors de la barre, un relevé toutes les 10 secondes suffit.
        else if !config.bar.contains(.metric(.temp)), now - tempAt < 9.5 { wanted.remove(.temp) }
        if wanted.contains(.temp) { tempAt = now }
        sysQueue.async {
            let r = self.system.sample(wanted)
            DispatchQueue.main.async { self.receive(r) }
        }
        if over != nil { refreshTops() }
        if popover.isShown { refreshApps() }
        if popover.isShown, shown == .wifi { networks.scan(); showNetworks() }
    }

    func showNetworks() {
        guard popover.isShown, shown == .wifi else { return }
        panel.points.show(networks.list, access: networks.access, searched: networks.searched, joining: networks.joining)
    }

    /// Mot de passe retenu par Braise, puis celui du Mac (accord d'un administrateur, une fois par réseau), puis question.
    /// CoreWLAN et `networksetup` refusent tous deux de rejoindre un réseau connu sans qu'on leur donne le mot de passe.
    enum JoinStep { case saved, retry, mac, ask(failed: Bool) }

    func tell(_ title: String, _ text: String) {
        let a = NSAlert()
        a.window.appearance = config.look.appearance
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    func join(_ ap: AccessPoint, _ step: JoinStep = .saved) {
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
    func connect(_ ap: AccessPoint, _ password: String?, keep: Bool = false, orElse next: JoinStep?) {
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

    func ask(_ ap: AccessPoint, failed: Bool) {
        let a = NSAlert(), field = NSSecureTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 24)), known = Networks.known(ap.name)
        a.window.appearance = config.look.appearance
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

    func receive(_ r: [Metric: Reading]) {
        readings.merge(r) { $1 }
        let new = Set(r.keys).subtracting(config.available)
        if !new.isEmpty {
            config.found(new)
            apply()
            rebuildSettings()
        }
        for (m, x) in r {
            history[m] = Array(((history[m] ?? []) + [x.level]).suffix(Density.samples))
        }
        if let s = r[.band]?.split { split = Array((split + [s]).suffix(Density.samples)) }
        let before = shown
        auto.feed(r, now: ProcessInfo.processInfo.systemUptime)
        if popover.isShown, before != shown { panel.show(apps: nil); refreshApps() }
        render()
    }

    func refreshApps() {
        let m = shown
        guard m.hasApps, !appsBusy else { return }
        appsBusy = true
        appQueue.async {
            var top: [AppUsage]?, since: String?
            if m == .net {
                let t = self.traffic.top(), all = self.sysQueue.sync { self.system.usageStart }
                (top, since) = (t.apps, t.since.timeIntervalSince(all) > 60 ? Usage.format(t.since) : nil)
            } else { top = m == .band ? self.traffic.rates(count: 5) : self.apps.top(m) }
            DispatchQueue.main.async {
                self.appsBusy = false
                guard self.popover.isShown else { return }
                if m == self.shown { self.panel.show(apps: top, since: since) } else { self.refreshApps() }
            }
        }
    }

    /// Appli la plus gourmande de chaque catégorie choisie, ou valeur des infos sans appli, pour la bulle. Relevée au survol seulement, puis toutes les 5 secondes tant qu'il dure.
    func refreshTops(now force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let wanted = config.bubbleMetrics   // une catégorie qu'on vient de cocher n'attend pas
        let counts = Dictionary(uniqueKeysWithValues: wanted.map { ($0, config.bubbleCount($0)) }), key = wanted.map { "\($0.rawValue) \(counts[$0]!)" }
        guard config.bubble != .off, force || now - topsAt > 4.5 || key != topsFor else { return }
        (topsAt, topsFor) = (now, key)
        appQueue.async {
            var out: [Metric: [AppUsage]] = [:]
            let here = wanted.contains(.wifi) ? Networks.current() : nil
            // Les infos sans appli peuvent manquer dans la barre : leur valeur est relevée ici.
            let plain = Set(wanted.filter { !$0.hasApps && $0 != .wifi }), fresh = plain.isEmpty ? [:] : self.sysQueue.sync { self.system.sample(plain) }
            for m in wanted where m.hasApps {
                switch m {
                case .net: out[m] = self.traffic.top(count: counts[m]!).apps
                case .band: out[m] = self.traffic.rates(count: counts[m]!)
                default: out[m] = self.tipApps.top(m, count: counts[m]!)
                }
            }
            DispatchQueue.main.async { (self.tops, self.accessPoint) = (out, here); self.readings.merge(fresh) { $1 }; self.topsRound += 1 }
        }
    }
    /// Début du survol : un débit se calcule entre deux relevés, on en fait donc deux rapprochés avant d'ouvrir la bulle.
    func prepareTops() {
        guard ProcessInfo.processInfo.systemUptime - topsAt > 6 else { return }
        topsRound = 0
        appQueue.async { self.tipApps.reset() }
        refreshTops(now: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshTops(now: true) }
    }
    func bubbleRows() -> [Bubble.Row] {
        config.bubbleMetrics.flatMap { m -> [Bubble.Row] in
            let symbol = config.icon(.metric(m), m) ?? m.icons[0].symbol
            if m == .wifi { return accessPoint.map { [Bubble.Row(title: m.title, symbol: symbol, name: $0.name, path: nil, value: $0.detail, mark: "wifi.router")] } ?? [] }
            if !m.hasApps { return readings[m].map { $0.tip(m) }.map { [Bubble.Row(title: m.title, symbol: symbol, name: $0.name, path: nil, value: $0.value)] } ?? [] }
            // Le nom de l'info n'est écrit que devant sa première appli.
            return (tops[m] ?? []).prefix(config.bubbleCount(m)).enumerated().map { i, a in
                Bubble.Row(title: i == 0 ? m.title : "", symbol: i == 0 ? symbol : "", name: a.name, path: a.path, value: a.text(m))
            }
        }
    }

    /// Icône de Braise sous le pointeur.
    func hovered() -> (window: NSWindow, screen: NSRect)? {
        let p = pointer()
        for item in Array(items.values) + [group].compactMap({ $0 }) {
            // Tout en haut de l'écran, le pointeur est juste au-dessus de la fenêtre.
            if let w = item.button?.window, w.occlusionState.contains(.visible), let s = w.screen, w.frame.insetBy(dx: 0, dy: -2).contains(p) {
                // L'icône suit l'écran actif : ailleurs que sur le principal, sa place est vide.
                return config.mainOnly && s != NSScreen.screens.first ? nil : (w, s.frame)
            }
        }
        return nil
    }
    /// macOS dessine lui-même les icônes de la barre et ne signale pas toujours le survol : on suit donc la position du pointeur.
    func watchPointer() {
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
    func trackPointer() {
        let p = pointer()
        if p == lastPoint, over == nil { return }   // immobile ailleurs : rien à faire
        lastPoint = p
        // Ni pendant un clic, ni avec le panneau ou le menu.
        guard NSEvent.pressedMouseButtons == 0, !popover.isShown, openMenu == nil, let hit = hovered() else {
            over = nil
            return bubble.hide()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if over?.window !== hit.window { over = (hit.window, now); prepareTops() }
        if topsRound >= 2, now - over!.since >= 0.4 || !bubble.rows.isEmpty { showBubble(hit) }
    }
    func showBubble(_ hit: (window: NSWindow, screen: NSRect)) {
        bubble.show(bubbleRows(), config.bubble, x: pointer().x, bottom: hit.window.frame.minY, on: hit.screen)
    }

    /// Le minuteur ne tourne que si une info visible a passé son seuil depuis assez longtemps.
    func blink() {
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
    func isDim(_ m: Metric) -> Bool { dimmed.contains(m) }

    /// Tout ce dont dépend le dessin d'une info, arrondi à ce qui se voit : même clé, même image.
    func drawKey(_ s: Slot, _ m: Metric, _ look: String) -> String {
        let parts = config.parts(s), columns = config.columns(s), density = config.density(s)
        let count = parts.contains(.columns) ? density.count(in: CGFloat(columns * 5 - 2)) : 1   // sans graphe, seul le dernier niveau compte
        func step(_ v: Double) -> String { v < 0.03 ? "-" : "\(Int((v * 100).rounded()))" }   // sous 3 %, une colonne est au repos
        let past = history[m] ?? [], flow = m == .band ? split.suffix(count).map { step($0.down) + "/" + step($0.up) } : []
        let charging = readings[m]?.charging ?? false, link = config.link == .off ? -1 : (readings[m]?.link?.quality ?? .unknown).rawValue
        return [m.rawValue, readings[m].map { $0.display(m) } ?? "–", past.suffix(count).map(step).joined(separator: ","), flow.joined(separator: ","),
                "\(past.last.flatMap(SystemSampler.arcs) ?? -1) \(past.isEmpty) \(parts.rawValue) \(columns) \(density.rawValue) \(link) \(charging) \(config.compact) \(isDim(m))",
                config.icon(s, m) ?? "", config.palette ?? "", config.background ?? "", "\(Language.current)", look].joined(separator: "|")
    }

    func render(barOnly: Bool = false) {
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
        let shownBar = onScreen
        for s in shownBar {
            let m = s.metric ?? auto.current
            let value = readings[m].map { $0.display(m) } ?? "–"
            // Redonner une image à macOS lui fait redessiner la barre : on garde la même tant que rien ne change.
            let button = items[s]?.button, key = drawKey(s, m, "\(shared) \((button ?? group?.button)?.effectiveAppearance.name.rawValue ?? "")")
            let img = drawn[s].flatMap { $0.key == key ? $0.image : nil } ?? Ember.pill(picture(s), shared ? nil : backdrop)
            drawn[s] = (key, img)
            images.append(img)
            tips.append(m.title + tr(" : ", ": ") + value.replacingOccurrences(of: "\n", with: "  ") + (readings[m]?.link.map { tr(" · liaison ", " · link ") + $0.quality.title.lowercased() } ?? "") + (readings[m]?.charging == true ? tr(" · en charge", " · charging") : ""))
            // macOS centre l'image : la place en plus se répartit de chaque côté.
            let length = config.spacing > Config.systemGap ? img.size.width + CGFloat(config.spacing) : NSStatusItem.variableLength
            if let i = items[s], i.length != length { i.length = length }
            if let button, button.image !== img {
                redraws += 1
                button.image = img
                button.setAccessibilityLabel("Braise, \(m.title) \(value)")
            }
        }
        // Icône commune : à refaire si une info, leur ordre ou leur écart a changé.
        let whole = shownBar.map { "\($0.key)=\(drawn[$0]?.key ?? "")" }.joined(separator: "\n") + "\n\(config.spacing) \(shared) \(config.dividers)"
        if let b = group?.button, b.image == nil || whole != groupKey {
            groupKey = whole
            redraws += 1
            let row = Ember.row(images, gap: CGFloat(config.spacing), dividers: shared && config.dividers)
            let full = shared ? Ember.pill(row.image, backdrop) : row.image, edge = (full.size.width - row.image.size.width) / 2
            segments = zip(config.bar, row.frames).map { ($0, $1.offsetBy(dx: edge, dy: 0)) }
            b.image = full
            b.setAccessibilityLabel("Braise, " + tips.joined(separator: ", "))
        }
        hideCopies()
        if popover.isShown { panel.alert(Dictionary(uniqueKeysWithValues: alerting.filter(config.alertInPanel).map { ($0, !isDim($0)) })) }
        if popover.isShown, !barOnly { panel.update(readings: readings, history: history, split: split, density: { self.config.density(.metric($0)) },
                                              tinted: Set(Metric.allCases.filter { config.parts(.metric($0)).contains(.tinted) }), shown: shown, auto: picked == nil) }
        if settingsOpen { settings?.update(readings: readings, history: history, split: split, auto: auto.current, bar: shownBar, images: images, pictures: pictures) }
    }

    func pick(_ m: Metric?) {
        picked = m
        panel.show(apps: nil)
        refreshApps()
        render()
        if shown == .wifi { networks.scan(); showNetworks() }
    }

    // MARK: Interaction

    /// Abscisse du clic dans le bouton. macOS recentre la position portée par l'événement sur l'icône :
    /// c'est donc le pointeur qui fait foi, et l'événement ne sert que de secours (autre écran, par exemple).
    func clickX(in b: NSStatusBarButton, _ e: NSEvent?) -> CGFloat? {
        guard let w = b.window, let e, e.type == .leftMouseUp || e.type == .rightMouseUp else { return nil }
        let p = b.convert(w.convertPoint(fromScreen: pointer()), from: nil)
        if b.bounds.insetBy(dx: -4, dy: -12).contains(p) { return p.x }
        return e.window === w ? b.convert(e.locationInWindow, from: nil).x : nil
    }

    /// Info située à l'abscisse `x` du bouton groupé, et sa zone.
    func segment(at x: CGFloat, in b: NSStatusBarButton) -> (slot: Slot, frame: NSRect)? {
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
        let slot: Slot, area: NSRect
        if let g = group, g.button === sender {
            // Sans souris (clavier, VoiceOver) : la première info.
            guard let hit = segment(at: clickX(in: sender, e) ?? 0, in: sender) else { return }
            (slot, area) = (hit.slot, hit.frame)
        } else if let own = items.first(where: { $0.value.button === sender }) {
            (slot, area) = (own.key, sender.bounds)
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

    @objc func openSettings() {
        popover.close()
        if settings == nil {
            let s = SettingsController(config)
            s.display = { [weak self] in self?.display() }
            s.onClose = { [weak self] in DispatchQueue.main.async { self?.schedule() } }
            s.window.center()
            settings = s
            dress()
        }
        settings?.sync()
        NSApp.activate(ignoringOtherApps: true)
        settings?.window.makeKeyAndOrderFront(nil)
        settings?.window.makeFirstResponder(nil)   // sinon macOS sélectionne le premier seuil
        schedule()
        render()
        tick()
    }

    /// Reconstruit la fenêtre de réglages au même endroit : autre langue, ou info nouvellement disponible.
    func rebuildSettings() {
        guard let old = settings else { return tick() }
        let open = old.window.isVisible, place = old.window.frame.origin, page = old.page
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

    /// Fenêtre des mises à jour. Ne prend pas le clavier d'elle-même : elle peut s'ouvrir sans qu'on l'ait demandée.
    func showUpdates() {
        popover.close()
        if updates == nil { updates = UpdateController(updater); dress() }
        updates?.sync()
        updates?.window.orderFrontRegardless()
    }
    @objc func openUpdates() {
        showUpdates()
        NSApp.activate(ignoringOtherApps: true)
        updates?.window.makeKeyAndOrderFront(nil)
        if updater.release == nil { updater.check(byHand: true) }
    }
    /// Autre langue : la fenêtre est refaite au même endroit.
    func rebuildUpdates() {
        guard let old = updates else { return }
        updates = nil
        if old.window.isVisible { showUpdates(); updates?.window.setFrameOrigin(old.window.frame.origin) }
        old.window.close()
    }

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = config.look.appearance
        let set = NSMenuItem(title: tr("Réglages…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        set.target = self
        menu.addItem(set)
        let new = NSMenuItem(title: updater.release.map { tr("Installer Braise \($0.version)…", "Install Braise \($0.version)…") } ?? tr("Mises à jour…", "Updates…"), action: #selector(openUpdates), keyEquivalent: "")
        new.target = self
        menu.addItem(new)
        menu.addItem(NSMenuItem(title: tr("Quitter Braise", "Quit Braise"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }
    /// Menu invisible (app sans Dock), pour ⌘W et ⌘Q dans la fenêtre de réglages.
    func shortcuts() -> NSMenu {
        let main = NSMenu(), sub = NSMenu(), i = NSMenuItem()
        sub.addItem(withTitle: tr("Fermer", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        sub.addItem(withTitle: tr("Quitter Braise", "Quit Braise"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        i.submenu = sub
        main.addItem(i)
        return main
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
} else if args.contains("--mise-a-jour") {   // `--mise-a-jour [installer]` : cherche une version plus récente, et l'installe
    let u = Updater(store: UserDefaults(suiteName: "local.braise.essai")!)
    setbuf(stdout, nil)
    print("version", u.version, "dans", u.target.path)
    u.onChange = {
        print("état :", u.state, u.release?.version ?? "")
        switch u.state {
        case .available: if args.last == "installer" { DispatchQueue.main.async { u.install() } } else { exit(0) }
        case .current: exit(0)
        case .failed: exit(1)
        default: break
        }
    }
    app.setActivationPolicy(.accessory)
    DispatchQueue.main.async { u.check(byHand: true) }
    app.run()
} else if args.contains("--time-machine") {   // ce que Braise lit de Time Machine ; à lancer par `open`, comme `--wifi`
    let b = TimeMachine().read(), r = b.reading()
    print("barre :", r.display(.backup))
    for d in r.details { print("\(d.name) : \(d.value)") }
    for d in b.disks { print("- \(d.name) :", d.last.map { Backup.date($0) } ?? "jamais", "|", d.summary) }
} else if args.contains("--wifi") {
    app.setActivationPolicy(.accessory)
    wifiReport()
    app.run()
} else {
    #if AUTOTEST
    let suite = "local.braise.selftest", store = UserDefaults(suiteName: suite)!
    store.removePersistentDomain(forName: suite)
    store.set("fr", forKey: "language")
    setbuf(stdout, nil)
    #else
    let store = UserDefaults.standard
    #endif
    let delegate = AppDelegate(store: store)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    #if AUTOTEST
    delegate.selfTest(shots: args.count > 1 ? URL(fileURLWithPath: args[1]) : nil)
    #endif
    app.run()
}
