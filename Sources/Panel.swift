import AppKit

func styled(_ s: String, _ size: CGFloat, _ w: NSFont.Weight = .regular, _ c: NSColor = .labelColor) -> NSAttributedString {
    let p = NSMutableParagraphStyle()
    p.lineBreakMode = .byTruncatingTail
    return NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: w),
                                                      .foregroundColor: c, .paragraphStyle: p])
}

/// Titre des tuiles : le gris secondaire de macOS est trop effacé sur le fond d'une tuile en mode sombre.
let tileTitle = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.85) : .secondaryLabelColor }

final class TileView: NSView {
    let metric: Metric
    var history: [Double] = [] { didSet { needsDisplay = true } }
    var split: [Ember.Split] = []
    var density = Density.normal
    var tinted = false
    /// Alerte : pastille allumée ou au temps faible du clignotement ; nil = pas d'alerte.
    var alert: Bool? { didSet { if alert != oldValue { needsDisplay = true } } }
    var caption = ""   // stockage : « occupé / capacité », écrit dans la barre
    var charging = false
    var backup: Backup?
    var link: Link? { didSet { needsDisplay = true } }
    var value = "–" { didSet { needsDisplay = true; setAccessibilityLabel("\(metric.title) \(value)") } }
    var selected = false { didSet { needsDisplay = true; setAccessibilitySelected(selected) } }
    var onPick: ((Metric) -> Void)?

    init(_ m: Metric, frame: NSRect) {
        metric = m
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(m.title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 11, yRadius: 11)
        NSColor.labelColor.withAlphaComponent(selected ? 0.10 : 0.05).setFill()
        shape.fill()
        if selected {
            Ember.color(0.4).setStroke()
            shape.lineWidth = 1.5
            shape.stroke()
        }
        styled(metric.title, 11, .medium, tileTitle).draw(at: NSPoint(x: 12, y: bounds.height - 24))
        if let alert { Ember.faded(!alert) { Ember.dot(.poor, at: NSPoint(x: bounds.width - 16, y: bounds.height - 17), size: 9) } }
        if metric == .disk {   // il change trop lentement pour un historique : une barre de remplissage dit tout
            if let v = history.last { Ember.gauge(v, in: NSRect(x: 12, y: (bounds.height - 30) / 2 - 9, width: bounds.width - 24, height: 20), [(caption, .center)], size: 10.5) }
            return
        }
        if metric == .battery {
            if let v = history.last { Ember.battery(v, charging: charging, value, in: NSRect(x: 12, y: (bounds.height - 30) / 2 - 14, width: bounds.width - 24, height: 30)) }
            return
        }
        let lines = value.components(separatedBy: "\n"), inks = tinted ? Ember.inks(metric, history, split) : []
        if lines.count == 2 {
            if let link { Ember.dot(link.quality, at: NSPoint(x: 15.5, y: bounds.height - 37)) }
            for (i, l) in lines.enumerated() { Ember.number(l, .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), i < inks.count ? inks[i] : nil).draw(at: NSPoint(x: link == nil ? 12 : 24, y: bounds.height - 38 - CGFloat(i) * 13)) }
        } else {
            Ember.number(value, .monospacedDigitSystemFont(ofSize: 18, weight: .semibold), inks.first).draw(at: NSPoint(x: 12, y: bounds.height - 46))
        }
        let area = NSRect(x: 12, y: 10, width: bounds.width - 24, height: bounds.height - 60)
        if metric == .wifi {   // les ondes, comme dans la barre : les arcs suivent la réception
            let h: CGFloat = 34, w = h * 1.34
            Ember.waves(history.last, in: NSRect(x: bounds.width - 14 - w, y: 12, width: w, height: h), color: inks.first ?? .labelColor)
            return
        }
        if metric == .backup {   // l'avancement pendant une sauvegarde, sinon le disque de la dernière
            if let v = backup?.progress { Ember.gauge(v, in: NSRect(x: area.minX, y: area.minY + 2, width: area.width, height: 10), [], size: 10) }
            else if let b = backup, let t = b.isRunning ? b.step : b.request == .starting ? tr("Démarrage…", "Starting…") : b.request == .refused ? tr("Non démarrée", "Not started") : b.latest?.name {
                styled(t, 10.5, .regular, .secondaryLabelColor).draw(in: NSRect(x: area.minX, y: area.minY + 1, width: area.width, height: 15))
            }
            return
        }
        let bars = density == .normal ? 20 : density.count(in: area.width)
        if metric == .band { Ember.splitColumns(split, count: bars, in: area, gap: density.gap) }
        else { Ember.columns(history, count: bars, in: area, gap: density.gap, inverted: metric.lowIsHot) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPick?(metric) }
    override func accessibilityPerformPress() -> Bool { onPick?(metric); return true }
}

/// Bas du panneau : chiffres détaillés de la mesure choisie, puis applis responsables.
final class DetailView: NSView {
    var metric: Metric = .cpu
    var level = 0.0   // remplissage du stockage
    var disks: [BackupDisk] = []   // Time Machine
    var details: [Detail] = [] { didSet { needsDisplay = true; updateAccessibility() } }
    var appsSince: String?   // si le suivi par appli a commencé après le compte général
    var apps: [AppUsage]? { didSet { needsDisplay = true; updateAccessibility() } }
    static let height: CGFloat = 246
    private static let row: CGFloat = 30
    private var icons: [String: NSImage] = [:]

    private func label(_ a: AppUsage) -> String { a.text(metric) }
    private func updateAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue((details.map { "\($0.name) \($0.value)" } + (metric == .backup ? disks : []).map { "\($0.name) \(Self.when($0)) \($0.summary)" } + (apps ?? []).map { "\($0.name) \(label($0))" })
            .joined(separator: ", "))
    }
    private func pair(_ d: Detail, in r: NSRect) {
        // Mêmes couleurs que la tuile pour les deux débits.
        let tint = metric != .band && metric != .net ? NSColor.labelColor : [tr("Réception", "Download"), tr("Reçu", "Received")].contains(d.name) ? Ember.down
            : [tr("Envoi", "Upload"), tr("Envoyé", "Sent")].contains(d.name) ? Ember.up : .labelColor
        let v = styled(d.value, 11.5, .medium, tint), vw = min(ceil(v.size().width), r.width * 0.7)
        v.draw(in: NSRect(x: r.maxX - vw, y: r.minY, width: vw + 1, height: 16))
        styled(d.name, 11.5, .regular, .secondaryLabelColor)
            .draw(in: NSRect(x: r.minX, y: r.minY, width: r.width - vw - 6, height: 16))
    }
    private static func when(_ d: BackupDisk) -> String { d.last.map { Backup.date($0) } ?? tr("jamais", "never") }
    /// Sous les infos générales, chaque disque de sauvegarde : son nom, sa dernière sauvegarde, son état.
    private func drawDisks(below top: CGFloat) {
        let wide = bounds.width > 380, full: CGFloat = wide ? 38 : 52, brief = CGFloat(disks.count) * full > top - 18   // trop de disques : une ligne chacun
        let each = brief ? 20 : full, room = Int((top - 18) / each)
        let shown = disks.count > room ? max(0, room - 1) : disks.count   // la dernière place annonce le reste
        styled(disks.count > 1 ? tr("Disques de sauvegarde", "Backup disks") : tr("Disque de sauvegarde", "Backup disk"), 11, .semibold, .secondaryLabelColor).draw(at: NSPoint(x: 2, y: top - 16))
        for (i, d) in disks.prefix(shown).enumerated() {
            let y = top - 18 - CGFloat(i) * each
            Ember.dot(d.failed ? .poor : d.isConnected ? .good : .unknown, at: NSPoint(x: 6, y: y - 11))
            let t = styled(Self.when(d), 11.5, .medium), w = min(ceil(t.size().width), bounds.width * 0.6)
            t.draw(in: NSRect(x: bounds.width - 2 - w, y: y - 19, width: w + 1, height: 16))
            styled(d.name, 12, .medium).draw(in: NSRect(x: 16, y: y - 19, width: bounds.width - w - 26, height: 16))
            if brief { continue }
            let s = NSMutableAttributedString(attributedString: styled(d.summary, 10.5, .regular, .secondaryLabelColor)), p = NSMutableParagraphStyle()
            p.lineBreakMode = wide ? .byTruncatingTail : .byWordWrapping
            s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
            s.draw(with: NSRect(x: 16, y: y - (wide ? 34 : 48), width: bounds.width - 18, height: wide ? 14 : 28), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if shown < disks.count {
            let n = disks.count - shown
            styled(n == 1 ? tr("et 1 autre disque", "and 1 more disk") : tr("et \(n) autres disques", "and \(n) more disks"), 11, .regular, .secondaryLabelColor).draw(at: NSPoint(x: 16, y: top - 36 - CGFloat(shown) * each))
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let half = (bounds.width - 20) / 2
        if metric == .disk {
            let used = details.first, free = details.dropFirst().first
            Ember.gauge(level, in: NSRect(x: 2, y: bounds.height - 46, width: bounds.width - 4, height: 30),
                        [((used?.value ?? "–") + tr(" utilisés", " used"), .left), ((free?.value ?? "–") + tr(" libres", " free"), .right)], size: 12.5)
            return
        }
        if metric == .backup {
            for (i, d) in details.enumerated() { pair(d, in: NSRect(x: 2, y: bounds.height - 18 - CGFloat(i) * 20, width: bounds.width - 4, height: 16)) }
            if !disks.isEmpty { drawDisks(below: bounds.height - 12 - CGFloat(details.count) * 20) }
            return
        }
        guard metric.hasApps || metric == .wifi else {   // seule la fiche détaillée : une colonne, plus aérée
            for (i, d) in details.prefix(10).enumerated() {
                pair(d, in: NSRect(x: 2, y: bounds.height - 22 - CGFloat(i) * 24, width: bounds.width - 4, height: 16))
            }
            return
        }
        for (i, d) in details.prefix(6).enumerated() {
            pair(d, in: NSRect(x: 2 + CGFloat(i % 2) * (half + 18), y: bounds.height - 18 - CGFloat(i / 2) * 20, width: half - 2, height: 16))
        }
        let top = bounds.height - 88
        styled(metric == .net ? tr("Données par appli", "Data by app") + (appsSince.map { tr(" · depuis le ", " · since ") + $0 } ?? "") : metric == .wifi ? tr("Points d'accès à portée", "Access points in range") : tr("Applis les plus gourmandes", "Top apps"), 11, .semibold, .secondaryLabelColor).draw(at: NSPoint(x: 2, y: top + 6))
        if metric == .wifi { return }   // la liste est une vue à part
        guard let apps, !apps.isEmpty else {
            styled(apps == nil ? tr("Mesure en cours…", "Measuring…") : metric == .net ? tr("Aucune donnée échangée pour l'instant", "No data exchanged yet") : tr("Aucune activité notable", "No notable activity"), 12, .regular, .secondaryLabelColor)
                .draw(at: NSPoint(x: 2, y: top - 22))
            return
        }
        let most = max(apps[0].value, .leastNonzeroMagnitude)
        for (i, a) in apps.enumerated() {
            let y = top - CGFloat(i + 1) * Self.row
            let icon = icons[a.path] ?? NSWorkspace.shared.icon(forFile: a.path)
            icons[a.path] = icon
            icon.draw(in: NSRect(x: 0, y: y + 5, width: 20, height: 20))
            let v = NSMutableAttributedString(attributedString: styled(label(a), 12, .medium)), vw = ceil(v.size().width)
            if a.split != nil {
                let cut = (v.string as NSString).range(of: "↑").location
                v.addAttribute(.foregroundColor, value: Ember.down, range: NSRange(location: 0, length: cut))
                v.addAttribute(.foregroundColor, value: Ember.up, range: NSRange(location: cut, length: v.length - cut))
            }
            v.draw(at: NSPoint(x: bounds.width - vw, y: y + 11))
            styled(a.name, 12).draw(in: NSRect(x: 28, y: y + 11, width: bounds.width - vw - 40, height: 16))
            let share = a.value / most
            Ember.color(share * 0.8).setFill()
            NSBezierPath(roundedRect: NSRect(x: 28, y: y + 5, width: max(3, (bounds.width - 28) * CGFloat(share)), height: 3),
                         xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

final class PanelController: NSViewController {
    var onPick: ((Metric) -> Void)?
    var onSettings: (() -> Void)?
    var onReset: (() -> Void)?
    var onBackup: (() -> Void)?
    private var tiles: [TileView] = []
    private let detail = DetailView()
    let points = AccessPointList(frame: .zero)
    private let heading = NSTextField(labelWithString: "")
    private let gear = NSButton()
    let reset = NSButton()   // données consommées, fiche Données
    let backUp = NSButton()   // fiche Time Machine
    private(set) var size = NSSize(width: 320, height: 300)

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: size))
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        gear.isBordered = false
        gear.contentTintColor = .secondaryLabelColor
        gear.target = self
        gear.action = #selector(openSettings)
        for (b, action) in [(reset, #selector(resetUsage)), (backUp, #selector(startBackup))] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            b.target = self
            b.action = action
            b.isHidden = true
        }
        [heading, gear, reset, backUp, detail, points].forEach(view.addSubview)
        points.isHidden = true
    }
    @objc private func openSettings() { onSettings?() }
    @objc private func resetUsage() { onReset?() }
    @objc private func startBackup() { onBackup?() }

    /// Dispose les tuiles choisies : deux par rangée, trois au-delà de quatre.
    func layout(_ metrics: [Metric]) {
        _ = view
        tiles.forEach { $0.removeFromSuperview() }
        gear.toolTip = tr("Réglages", "Settings")
        gear.setAccessibilityLabel(gear.toolTip)
        let pad: CGFloat = 14, gap: CGFloat = 10, w: CGFloat = 141
        let cols = metrics.count > 4 ? 3 : 2, h: CGFloat = metrics.count > 4 ? 82 : 92
        let rows = CGFloat((metrics.count + cols - 1) / cols)
        size = NSSize(width: 2 * pad + CGFloat(cols) * w + CGFloat(cols - 1) * gap,
                      height: pad + rows * (h + gap) + 26 + DetailView.height + 8)
        view.setFrameSize(size)
        tiles = metrics.enumerated().map { i, m in
            let t = TileView(m, frame: NSRect(x: pad + CGFloat(i % cols) * (w + gap),
                                              y: size.height - pad - h - CGFloat(i / cols) * (h + gap), width: w, height: h))
            t.onPick = { [weak self] in self?.onPick?($0) }
            view.addSubview(t)
            return t
        }
        heading.frame = NSRect(x: pad, y: 8 + DetailView.height + 6, width: size.width - 2 * pad - 30, height: 18)
        gear.frame = NSRect(x: size.width - pad - 22, y: 8 + DetailView.height + 4, width: 22, height: 22)
        reset.title = tr("Remettre à zéro", "Reset")
        reset.toolTip = tr("Recommence à compter les données reçues et envoyées", "Starts counting received and sent data again")
        place(reset)
        detail.frame = NSRect(x: pad, y: 8, width: size.width - 2 * pad, height: DetailView.height)
        points.frame = NSRect(x: pad, y: 8, width: size.width - 2 * pad, height: DetailView.height - 88)
        preferredContentSize = size
    }

    /// À gauche de la roue dentée.
    private func place(_ b: NSButton) {
        b.sizeToFit()
        b.setFrameOrigin(NSPoint(x: gear.frame.minX - b.frame.width - 6, y: gear.frame.midY - b.frame.height / 2))
    }
    private func offer(_ b: Backup?) {
        backUp.isHidden = b?.disks.isEmpty != false
        guard let b else { return }
        backUp.isEnabled = b.canStart
        backUp.title = b.isRunning ? tr("Sauvegarde en cours…", "Backing Up…") : b.request == .starting ? tr("Démarrage…", "Starting…") : tr("Sauvegarder maintenant", "Back Up Now")
        backUp.toolTip = b.canStart ? tr("Lance une sauvegarde Time Machine sans attendre la prochaine", "Starts a Time Machine backup without waiting for the next one")
            : b.isRunning || b.request == .starting ? nil : tr("Branche d'abord un disque de sauvegarde", "Plug in a backup disk first")
        place(backUp)
    }

    func update(readings: [Metric: Reading], history: [Metric: [Double]], split: [Ember.Split], density: (Metric) -> Density, tinted: Set<Metric>, shown: Metric, auto: Bool) {
        for t in tiles {
            t.split = split
            t.density = density(t.metric)
            t.link = readings[t.metric]?.link
            t.charging = readings[t.metric]?.charging ?? false
            t.backup = readings[t.metric]?.backup
            t.tinted = tinted.contains(t.metric)
            if t.metric == .disk, let d = readings[.disk]?.details, d.count == 3 { t.caption = Self.ratio(d[0].value, d[2].value) }
            t.history = history[t.metric] ?? []
            t.value = readings[t.metric].map { $0.display(t.metric) } ?? "–"
            t.selected = t.metric == shown
        }
        heading.stringValue = shown.title + (auto ? " (auto)" : "")
        points.isHidden = shown != .wifi
        reset.isHidden = shown != .net
        offer(shown == .backup ? readings[.backup]?.backup : nil)
        detail.metric = shown
        detail.disks = readings[shown]?.backup?.disks ?? []
        detail.level = readings[shown]?.level ?? 0
        detail.details = readings[shown]?.details ?? []
    }
    /// Pastille des infos en alerte : allumée ou non.
    func alert(_ lit: [Metric: Bool]) { for t in tiles { t.alert = lit[t.metric] } }
    var alerts: [Metric: Bool] { Dictionary(uniqueKeysWithValues: tiles.compactMap { t in t.alert.map { (t.metric, $0) } }) }
    /// « 611 / 995 Go » : l'unité n'est répétée que si elle diffère.
    static func ratio(_ used: String, _ total: String) -> String {
        let u = used.components(separatedBy: " "), t = total.components(separatedBy: " ")
        return u.last == t.last ? "\(u[0]) / \(total)" : "\(used) / \(total)"
    }
    func show(apps: [AppUsage]?, since: String? = nil) { detail.appsSince = since; detail.apps = apps }
    var listed: [AppUsage]? { detail.apps }
    var detailCount: Int { detail.details.count }
    var tileCount: Int { tiles.count }
    func press(_ m: Metric) { _ = tiles.first { $0.metric == m }?.accessibilityPerformPress() }
}
