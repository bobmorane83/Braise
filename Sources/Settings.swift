import AppKit
import ServiceManagement

/// Case à cocher discrète : contour fin, simple coche.
final class EmberCheck: NSButton {
    var onToggle: ((Bool) -> Void)?
    init(_ label: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        setButtonType(.switch)
        title = ""
        setAccessibilityLabel(label)
        target = self
        action = #selector(flip)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func flip() { onToggle?(state == .on) }
    override var intrinsicContentSize: NSSize { NSSize(width: 26, height: 26) }
    override var focusRingMaskBounds: NSRect { box }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill() }
    private var box: NSRect { NSRect(x: bounds.midX - 7, y: bounds.midY - 7, width: 14, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        let fade: CGFloat = isEnabled ? 1 : 0.35, on = state == .on
        let shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
        if on || isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.10 * fade).setFill()
            shape.fill()
        }
        NSColor.labelColor.withAlphaComponent(0.28 * fade).setStroke()
        shape.stroke()
        guard on else { return }
        let up: CGFloat = isFlipped ? -1 : 1, tick = NSBezierPath()
        tick.move(to: NSPoint(x: box.midX - 3.2, y: box.midY - 0.2 * up))
        tick.line(to: NSPoint(x: box.midX - 0.9, y: box.midY - 2.6 * up))
        tick.line(to: NSPoint(x: box.midX + 3.3, y: box.midY + 2.9 * up))
        tick.lineWidth = 1.5
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.labelColor.withAlphaComponent(0.8 * fade).setStroke()
        tick.stroke()
    }
}

private final class Card: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
    }
}
private final class Page: NSView { override var isFlipped: Bool { true } }

/// Aperçu fidèle de la barre, sur le fond prune de l'icône. Les valeurs s'y déplacent à la souris.
final class Preview: NSView {
    private var order: [Slot] = [], images: [Slot: NSImage] = [:]
    private var held: (slot: Slot, grab: CGFloat, x: CGFloat)?   // valeur tenue, point de prise, pointeur
    private(set) var gap: CGFloat = 16
    var onReorder: (([Slot]) -> Void)?

    private var drawn: CGFloat { order.reduce(-gap) { $0 + (images[$1]?.size.width ?? 0) + gap } }
    var total: CGFloat { drawn + max(CGFloat(Config.systemGap), gap) }   // avec les marges de macOS
    private var scale: CGFloat { min(1, (bounds.width - 24) / max(1, drawn)) }

    func show(_ slots: [Slot], _ imgs: [NSImage], gap: CGFloat) {
        self.gap = gap
        images = Dictionary(uniqueKeysWithValues: zip(slots, imgs))
        // Pendant un déplacement, les valeurs continuent de vivre mais l'ordre reste celui de la souris.
        if held == nil || Set(order) != Set(slots) { order = slots; held = nil }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    func frames() -> [(slot: Slot, frame: NSRect)] {
        let k = scale
        var x = bounds.midX - drawn * k / 2
        return order.map { s in
            let size = images[s]?.size ?? .zero
            defer { x += (size.width + gap) * k }
            return (s, NSRect(x: x, y: bounds.midY - size.height * k / 2, width: size.width * k, height: size.height * k))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
        NSGradient(starting: NSColor(srgbRed: 0.27, green: 0.11, blue: 0.22, alpha: 1),
                   ending: NSColor(srgbRed: 0.13, green: 0.05, blue: 0.13, alpha: 1))!.draw(in: shape, angle: -90)
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            for (s, f) in frames() {
                guard s == held?.slot else { images[s]?.draw(in: f); continue }
                // Emplacement où la valeur se posera.
                NSColor.white.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: f.insetBy(dx: -4, dy: -3), xRadius: 8, yRadius: 8).fill()
            }
            if let h = held, let img = images[h.slot], let f = frames().first(where: { $0.slot == h.slot })?.frame {
                let r = NSRect(x: h.x - h.grab, y: f.minY, width: f.width, height: f.height)
                Ember.accent(0.4).withAlphaComponent(0.35).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: -5, dy: -4), xRadius: 9, yRadius: 9).fill()
                img.draw(in: r)
            }
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        guard order.count > 1 else { return }
        for f in frames() { addCursorRect(f.frame.insetBy(dx: -gap * scale / 2, dy: -10), cursor: .openHand) }
    }
    override func mouseDown(with e: NSEvent) {
        let x = convert(e.locationInWindow, from: nil).x, reach = gap * scale / 2 + 1
        guard order.count > 1, let hit = frames().first(where: { x >= $0.frame.minX - reach && x <= $0.frame.maxX + reach }) else { return }
        held = (hit.slot, x - hit.frame.minX, x)
        NSCursor.closedHand.push()
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard var h = held, let start = order.firstIndex(of: h.slot) else { return }
        h.x = min(bounds.maxX, max(bounds.minX, convert(e.locationInWindow, from: nil).x))
        held = h
        var i = start
        let center = { () -> CGFloat in h.x - h.grab + self.frames()[i].frame.width / 2 }
        // On échange dès que le centre de la valeur tenue dépasse celui d'une voisine.
        while i > 0, center() < frames()[i - 1].frame.midX { order.swapAt(i, i - 1); i -= 1 }
        while i < order.count - 1, center() > frames()[i + 1].frame.midX { order.swapAt(i, i + 1); i += 1 }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        guard held != nil else { return }
        held = nil
        NSCursor.pop()
        needsDisplay = true
        onReorder?(order)
    }
}

/// Mesure en direct à gauche d'une ligne : mini-colonnes et valeur.
private final class LiveCell: NSView {
    var history: [Double] = [], split: [Ember.Split]?, inverted = false, density = Density.normal
    override func draw(_ dirtyRect: NSRect) {
        let area = NSRect(x: 0, y: 7, width: 28, height: 14)
        if let split { Ember.splitColumns(split, count: density.count(in: 28), in: area, gap: density.gap) }
        else { Ember.columns(history, count: density.count(in: 28), in: area, gap: density.gap, inverted: inverted) }
    }
}

final class SettingsController: NSObject, NSWindowDelegate {
    let config: Config
    let window: NSWindow
    var onClose: (() -> Void)?
    private struct Row { let slot: Slot; let live: LiveCell; let value: NSTextField; let bar: EmberCheck; let panel: EmberCheck?; let icon: NSPopUpButton; let parts: [(Parts, EmberCheck)] }
    private var rows: [Row] = []
    let preview = Preview()
    private let hint = NSTextField(labelWithString: "")
    private let rate = NSPopUpButton(), graphWidth = NSPopUpButton(), density = NSPopUpButton()
    private let backdrop = NSPopUpButton(), well = NSColorWell()
    private let palette = NSPopUpButton(), calm = NSColorWell(), busy = NSColorWell(), link = NSPopUpButton()
    private let spacing = NSSlider(), spacingValue = NSTextField(labelWithString: "")
    private let login = EmberCheck("Ouvrir au démarrage")
    private static let width: CGFloat = 764

    init(_ c: Config) {
        config = c
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Réglages de Braise"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
        sync()
    }
    func windowWillClose(_ n: Notification) { onClose?() }

    private func text(_ s: String, _ size: CGFloat, _ w: NSFont.Weight = .regular, _ c: NSColor = .labelColor) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .monospacedDigitSystemFont(ofSize: size, weight: w)
        t.textColor = c
        return t
    }

    private func build() {
        let page = Page(), pad: CGFloat = 18, inner = Self.width - 2 * pad, rowH: CGFloat = 29
        func put(_ v: NSView, in p: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            v.frame = NSRect(x: x, y: y, width: w, height: h)
            p.addSubview(v)
        }
        var y: CGFloat = 16
        preview.toolTip = "Glisse une valeur pour changer sa place dans la barre"
        preview.onReorder = { [unowned self] o in if o != self.config.bar { self.config.bar = o } }
        put(preview, in: page, pad, y, inner, 44); y += 50
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        put(hint, in: page, pad + 4, y, inner - 8, 16); y += 26

        let xs: [CGFloat] = [308, 366, 424, 480, 542, 600, 652, 704]   // centres des cases
        for (t, x) in zip(["Barre", "Panneau", "Libellé", "Icône", "Colonnes", "Valeur", "Empilé", "Teinté"], xs) {
            let l = text(t, 11, .semibold, .secondaryLabelColor)
            l.alignment = .center
            if t == "Teinté" { l.toolTip = "Colore les chiffres selon leur niveau, avec le thème des graphes" }
            if t == "Icône" { l.toolTip = "Remplace le texte du libellé par une icône" }
            if t == "Empilé" { l.toolTip = "Place la valeur sous le libellé" }
            put(l, in: page, pad + x - 35, y, 70, 16)
        }
        put(text("Informations", 11, .semibold, .secondaryLabelColor), in: page, pad + 14, y, 200, 16)
        y += 20
        let table = Card()
        put(table, in: page, pad, y, inner, CGFloat(Slot.all.count) * rowH + 12)
        for (i, s) in Slot.all.enumerated() {
            let ry = 6 + CGFloat(i) * rowH, ok = config.has(s)
            let live = LiveCell()
            live.inverted = s.metric?.lowIsHot ?? false
            put(live, in: table, 14, ry, 28, 28)
            put(text(s.title, 13, .medium, ok ? .labelColor : .tertiaryLabelColor), in: table, 54, ry + 5, 130, 18)
            let value = text(ok ? "–" : "absent de ce Mac", 11.5, .regular, ok ? .secondaryLabelColor : .tertiaryLabelColor)
            value.alignment = .right
            put(value, in: table, 150, ry + 6, 140, 17)
            func check(_ what: String, _ x: CGFloat, _ f: @escaping (Bool) -> Void) -> EmberCheck {
                let c = EmberCheck("\(s.title) : \(what)")
                c.isEnabled = ok
                c.onToggle = f
                put(c, in: table, x - 13, ry + 1, 26, 26)
                return c
            }
            let bar = check("dans la barre", xs[0]) { [unowned self] on in
                self.config.bar = on ? self.config.bar + [s] : self.config.bar.filter { $0 != s }
            }
            let panel = s.metric.map { m in
                check("dans le panneau", xs[1]) { [unowned self] on in
                    self.config.panel = on ? self.config.panel + [m] : self.config.panel.filter { $0 != m }
                }
            }
            let parts: [(Parts, EmberCheck)] = [(.label, "libellé", 2), (.columns, "colonnes", 4), (.value, "valeur", 5), (.stacked, "valeur sous le libellé", 6), (.tinted, "chiffres colorés selon leur niveau", 7)].map { p, n, k in
                (p, check(n, xs[k]) { [unowned self] on in
                    self.config.setParts(on ? self.config.parts(s).union(p) : self.config.parts(s).subtracting(p), s)
                })
            }
            let icon = NSPopUpButton()
            icon.isBordered = false
            icon.imagePosition = .imageOnly
            for (v, name) in [("", "Texte")] + (s.metric?.icons.map { ($0.symbol, $0.name) } ?? [("auto", "Icône")]) {
                icon.addItem(withTitle: name)
                icon.lastItem?.representedObject = v
                icon.lastItem?.image = v.isEmpty ? Self.textIcon(s.metric?.short ?? "Abc")
                    : NSImage(systemSymbolName: v == "auto" ? "sparkles" : v, accessibilityDescription: name)
            }
            icon.identifier = NSUserInterfaceItemIdentifier(s.key)
            icon.target = self; icon.action = #selector(iconChanged(_:))
            icon.toolTip = s == .auto ? "Texte, ou icône de la mesure affichée" : "Texte ou icône à afficher comme libellé"
            icon.setAccessibilityLabel("\(s.title) : icône")
            put(icon, in: table, xs[3] - 28, ry + 2, 56, 24)
            rows.append(Row(slot: s, live: live, value: value, bar: bar, panel: panel, icon: icon, parts: parts))
        }
        y += table.frame.height + 14

        let general = Card()
        put(general, in: page, pad, y, inner, 198)
        put(text("Rafraîchissement", 13), in: general, 14, 14, 130, 18)
        rate.addItems(withTitles: ["1 seconde", "2 secondes", "5 secondes"])
        rate.target = self; rate.action = #selector(rateChanged)
        put(rate, in: general, 152, 10, 140, 26)
        put(text("Largeur des graphes", 13), in: general, 434, 14, 140, 18)
        graphWidth.addItems(withTitles: ["Petite", "Moyenne", "Grande"])
        graphWidth.target = self; graphWidth.action = #selector(widthChanged)
        put(graphWidth, in: general, 578, 10, 138, 26)
        put(text("Densité des graphes", 13), in: general, 14, 90, 130, 18)
        density.addItems(withTitles: Density.allCases.map(\.title))
        density.target = self; density.action = #selector(densityChanged)
        density.toolTip = "Plus de colonnes, plus fines, dans la même largeur : l'historique affiché est plus long."
        put(density, in: general, 152, 86, 140, 26)
        put(text("Qualité de liaison", 13), in: general, 434, 90, 140, 18)
        for m in LinkMode.allCases { link.addItem(withTitle: m.title) }
        link.target = self; link.action = #selector(linkChanged)
        link.toolTip = "Point de couleur devant les débits de la bande passante. « Internet » envoie un ping à \(LinkProbe.host) toutes les 5 secondes."
        put(link, in: general, 578, 86, 138, 26)
        put(text("Couleur des graphes", 13), in: general, 14, 128, 136, 18)
        for t in Ember.themes {
            palette.addItem(withTitle: t.name)
            palette.lastItem?.image = NSImage(size: NSSize(width: 26, height: 12), flipped: false) { r in
                let p = Ember.palette(t.name)
                for (i, h) in [5.0, 7, 9, 12].enumerated() {
                    Ember.color(Double(i) / 3, in: p).setFill()
                    NSBezierPath(roundedRect: NSRect(x: r.minX + 2 + CGFloat(i) * 6, y: r.minY, width: 4, height: h), xRadius: 2, yRadius: 2).fill()
                }
                return true
            }
        }
        palette.addItem(withTitle: "Personnalisé")
        palette.target = self; palette.action = #selector(paletteChanged)
        put(palette, in: general, 152, 124, 140, 26)
        for (w, x, name) in [(calm, 304.0, "Calme"), (busy, 404.0, "Chargé")] {
            w.target = self; w.action = #selector(paletteWellChanged)
            w.setAccessibilityLabel("Couleur des graphes : \(name.lowercased())")
            put(w, in: general, x, 125, 44, 24)
            put(text(name, 11, .regular, .secondaryLabelColor), in: general, x + 50, 130, 48, 16)
        }
        put(text("Fond des icônes", 13), in: general, 14, 52, 130, 18)
        backdrop.addItem(withTitle: "Aucun")
        for b in Ember.backgrounds {
            backdrop.addItem(withTitle: b.name)
            backdrop.lastItem?.image = NSImage(size: NSSize(width: 22, height: 12), flipped: false) { r in
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
                Ember.color(hex: b.hex)?.setFill()
                p.fill()
                NSColor.gray.withAlphaComponent(0.5).setStroke()
                p.stroke()
                return true
            }
        }
        backdrop.addItem(withTitle: "Personnalisé")
        backdrop.target = self; backdrop.action = #selector(backdropChanged)
        put(backdrop, in: general, 152, 48, 140, 26)
        NSColorPanel.shared.showsAlpha = true
        well.target = self; well.action = #selector(wellChanged)
        well.toolTip = "Choisir une autre couleur"
        well.setAccessibilityLabel("Couleur de fond des icônes")
        put(well, in: general, 304, 49, 44, 24)
        put(text("Séparation", 13), in: general, 434, 52, 76, 18)
        spacing.minValue = Double(Config.gaps.lowerBound)
        spacing.maxValue = Double(Config.gaps.upperBound)
        spacing.trackFillColor = Ember.accent(0.4)
        spacing.target = self; spacing.action = #selector(spacingChanged)
        spacing.toolTip = "Écart entre les infos de la barre. 16 points : écart habituel de macOS."
        spacing.setAccessibilityLabel("Séparation entre les infos")
        put(spacing, in: general, 518, 49, 150, 24)
        spacingValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        spacingValue.textColor = .secondaryLabelColor
        spacingValue.alignment = .right
        put(spacingValue, in: general, 674, 53, 42, 17)
        login.onToggle = { [unowned self] on in self.setLogin(on) }
        put(login, in: general, 9, 162, 26, 26)
        put(text("Ouvrir au démarrage du Mac", 13), in: general, 40, 166, 220, 18)
        let everything = NSButton(title: "Tout afficher", target: self, action: #selector(showAll))
        let reset = NSButton(title: "Par défaut", target: self, action: #selector(resetAll))
        put(reset, in: general, inner - 236, 161, 104, 28)
        put(everything, in: general, inner - 130, 161, 118, 28)
        y += 198 + 18

        page.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        window.setContentSize(page.frame.size)
        window.contentView = page
    }

    /// Le libellé lui-même, en image, pour figurer dans la liste à côté des icônes.
    private static func textIcon(_ s: String) -> NSImage {
        let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .bold)]), size = t.size()
        let i = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { _ in t.draw(at: .zero); return true }
        i.isTemplate = true
        return i
    }
    @objc private func iconChanged(_ p: NSPopUpButton) {
        guard let s = p.identifier.flatMap({ Slot(key: $0.rawValue) }), let v = p.selectedItem?.representedObject as? String else { return }
        config.setIcon(v, s)
    }
    func chooseIcon(_ s: Slot, _ name: String) {
        guard let p = rows.first(where: { $0.slot == s })?.icon else { return }
        p.selectItem(withTitle: name)
        p.sendAction(p.action, to: p.target)
    }

    /// Recopie la configuration dans les contrôles.
    func sync() {
        let bar = config.bar, panel = config.panel
        for r in rows {
            let on = bar.contains(r.slot)
            r.bar.state = on ? .on : .off
            r.bar.isEnabled = config.has(r.slot) && !(on && bar.count == 1)   // au moins une icône
            r.bar.toolTip = on && bar.count == 1 ? "Il faut garder au moins une icône" : nil
            if let p = r.panel { p.state = r.slot.metric.map(panel.contains) == true ? .on : .off }
            let parts = config.parts(r.slot), symbol = config.icon(r.slot, r.slot.metric ?? .cpu)
            r.icon.selectItem(at: r.slot == .auto ? (symbol == nil ? 0 : 1) : (r.slot.metric?.icons.firstIndex { $0.symbol == symbol }.map { $0 + 1 } ?? 0))
            r.icon.isEnabled = on && parts.contains(.label)
            for (p, c) in r.parts {
                c.state = parts.contains(p) ? .on : .off
                if p == .tinted {   // vaut aussi pour la tuile du panneau
                    let tile = r.slot.metric.map(panel.contains) == true
                    c.isEnabled = config.has(r.slot) && (tile || on && (parts.contains(.value) || symbol == "wifi" && parts.contains(.label)))
                    c.toolTip = r.slot == .metric(.band) ? "Colore les nombres selon le débit ; les flèches restent bleue et orange"
                        : "Colore les chiffres selon leur niveau, avec le thème des graphes"
                } else if p == .stacked {
                    let can = r.slot.metric?.canStack ?? true
                    c.isEnabled = on && can && parts.isSuperset(of: [.label, .value])
                    c.toolTip = can ? "Place la valeur sous le libellé ou l'icône" : "Déjà sur deux lignes"
                } else {
                    c.isEnabled = on && parts.content != p   // au moins un élément
                }
            }
        }
        rate.selectItem(at: [1.0, 2.0, 5.0].firstIndex(of: config.interval) ?? 1)
        graphWidth.selectItem(at: [4, 8, 12].firstIndex(of: config.columns) ?? 1)
        density.selectItem(at: config.density.rawValue)
        link.selectItem(at: LinkMode.allCases.firstIndex(of: config.link) ?? 0)
        let key = config.palette ?? Ember.themes[0].name, p = Ember.palette(key)
        palette.selectItem(at: Ember.themes.firstIndex { $0.name == key } ?? Ember.themes.count)
        for (w, c) in [(calm, p[0]), (busy, p[2])] where Ember.hex(w.color) != Ember.hex(c) { w.color = c }
        if Int(spacing.doubleValue.rounded()) != config.gap { spacing.doubleValue = Double(config.gap) }
        spacingValue.stringValue = "\(config.gap) pt"
        if let h = config.background {
            backdrop.selectItem(at: (Ember.backgrounds.firstIndex { $0.hex == h } ?? Ember.backgrounds.count) + 1)
            if Ember.hex(well.color) != h, let c = Ember.color(hex: h) { well.color = c }
        } else {
            backdrop.selectItem(at: 0)
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func update(readings: [Metric: Reading], history: [Metric: [Double]], split: [Ember.Split], auto: Metric, images: [NSImage]) {
        for r in rows where config.has(r.slot) {
            let m = r.slot.metric ?? auto
            r.live.history = history[m] ?? []
            r.live.inverted = m.lowIsHot
            r.live.density = config.density
            r.live.split = m == .band ? split : nil
            r.live.needsDisplay = true
            let shown = r.slot == .auto ? m.title : readings[m]?.display(m) ?? "–"
            guard m == .band else { r.value.stringValue = shown; continue }
            let line = NSMutableAttributedString()
            for l in shown.components(separatedBy: "\n") {
                if line.length > 0 { line.append(styled("  ", 11.5)) }
                line.append(styled(l, 11.5, .medium, Ember.lineColor(l) ?? .secondaryLabelColor))
            }
            line.addAttribute(.paragraphStyle, value: { let p = NSMutableParagraphStyle(); p.alignment = .right; return p }(),
                              range: NSRange(location: 0, length: line.length))
            r.value.attributedStringValue = line
        }
        preview.show(config.bar, images, gap: CGFloat(config.gap))
        let room = NSScreen.main.map { $0.auxiliaryTopRightArea?.width ?? $0.frame.width / 2 } ?? 700
        let wide = preview.total > room * 0.6
        hint.stringValue = "Place occupée dans la barre : \(Int(preview.total)) points."
            + (!wide ? (config.bar.count > 1 ? " Glisse les valeurs ci-dessus pour changer leur ordre." : "") : config.grouped ? " macOS risque de masquer toute l'icône groupée, faute de place."
                : " macOS risque de masquer des icônes, faute de place.")
        hint.textColor = wide ? Ember.accent(0.6) : .secondaryLabelColor
    }

    @objc private func rateChanged() { config.interval = [1.0, 2.0, 5.0][rate.indexOfSelectedItem] }
    @objc private func linkChanged() { config.link = LinkMode.allCases[link.indexOfSelectedItem] }
    @objc private func paletteChanged() {
        let i = palette.indexOfSelectedItem
        if i < Ember.themes.count { config.palette = Ember.themes[i].name }
        else { calm.activate(true); paletteWellChanged() }   // part des couleurs actuelles
    }
    @objc private func paletteWellChanged() {
        if let a = Ember.hex(calm.color), let b = Ember.hex(busy.color) { config.palette = a + "-" + b }
    }
    func choosePalette(_ t: String) { palette.selectItem(withTitle: t); palette.sendAction(palette.action, to: palette.target) }
    func setCustom(_ a: String, _ b: String) {
        calm.color = Ember.color(hex: a)!; busy.color = Ember.color(hex: b)!
        busy.sendAction(busy.action, to: busy.target)
    }
    func chooseLink(_ m: LinkMode) { link.selectItem(withTitle: m.title); link.sendAction(link.action, to: link.target) }
    @objc private func widthChanged() { config.columns = [4, 8, 12][graphWidth.indexOfSelectedItem] }
    @objc private func densityChanged() { config.density = Density(rawValue: density.indexOfSelectedItem) ?? .normal }
    func chooseDensity(_ d: Density) { density.selectItem(at: d.rawValue); density.sendAction(density.action, to: density.target) }
    @objc private func backdropChanged() {
        let i = backdrop.indexOfSelectedItem - 1
        if i < 0 { config.background = nil }
        else if i < Ember.backgrounds.count { config.background = Ember.backgrounds[i].hex }
        else { well.activate(true); wellChanged() }   // ouvre le nuancier de macOS
    }
    @objc private func spacingChanged() {
        let v = Int(spacing.doubleValue.rounded())
        if v != config.gap { config.gap = v }
    }
    func slide(_ v: Int) { spacing.doubleValue = Double(v); spacing.sendAction(spacing.action, to: spacing.target) }
    @objc private func wellChanged() { config.background = Ember.hex(well.color) }
    /// Pour l'autotest : choisit une entrée de la vraie liste.
    func chooseBackdrop(_ title: String) {
        backdrop.selectItem(withTitle: title)
        backdrop.sendAction(backdrop.action, to: backdrop.target)
    }
    @objc func showAll() { config.showEverything() }
    @objc func resetAll() { config.reset() }
    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch {
            // Cas courant : une copie de Braise, ouverte depuis un autre dossier, est déjà inscrite.
            let a = NSAlert()
            a.messageText = on ? "macOS refuse l'ouverture au démarrage" : "macOS refuse de retirer l'ouverture au démarrage"
            a.informativeText = "Une autre copie de Braise est peut-être déjà inscrite. Retire « Braise » de la liste des éléments d'ouverture, puis réessaie.\n\n(\(error.localizedDescription))"
            a.addButton(withTitle: "Ouvrir la liste")
            a.addButton(withTitle: "Annuler")
            if a.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
        sync()
    }
    /// Pour l'autotest : actionne la vraie case.
    func toggle(_ s: Slot) { rows.first { $0.slot == s }?.bar.performClick(nil) }
    func togglePart(_ s: Slot, _ p: Parts) { rows.first { $0.slot == s }?.parts.first { $0.0 == p }?.1.performClick(nil) }
    func togglePanel(_ m: Metric) { rows.first { $0.slot == .metric(m) }?.panel?.performClick(nil) }
}
