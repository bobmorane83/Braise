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
private final class Page: NSView {
    override var isFlipped: Bool { true }
    /// Un clic dans le vide valide la saisie en cours.
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(nil) }
}

/// Aperçu fidèle de la barre, sur le fond prune de l'icône. Les valeurs s'y déplacent à la souris.
final class Preview: NSView {
    private var order: [Slot] = [], images: [Slot: NSImage] = [:]
    private var held: (slot: Slot, grab: CGFloat, x: CGFloat)?   // valeur tenue, point de prise, pointeur
    private(set) var gap: CGFloat = 16
    private var shared = false, dividers = true, backdrop: NSColor?   // mode compact : un seul fond
    var onReorder: (([Slot]) -> Void)?

    private var drawn: CGFloat { order.reduce(-gap) { $0 + (images[$1]?.size.width ?? 0) + gap } }
    private var edge: CGFloat { shared && backdrop != nil ? 8 : 0 }
    var total: CGFloat { drawn + 2 * edge + max(CGFloat(Config.systemGap), gap) }   // avec les marges de macOS
    private var scale: CGFloat { min(1, (bounds.width - 24) / max(1, drawn + 2 * edge)) }

    func show(_ slots: [Slot], _ imgs: [NSImage], gap: CGFloat, shared: Bool, dividers: Bool, backdrop: NSColor?) {
        self.gap = gap
        (self.shared, self.dividers, self.backdrop) = (shared, dividers, backdrop)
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
        if shared, let backdrop {
            let r = NSRect(x: bounds.midX - (drawn / 2 + edge) * scale, y: bounds.midY - 12 * scale, width: (drawn + 2 * edge) * scale, height: 24 * scale)
            backdrop.setFill()
            NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        }
        let look = shared ? backdrop.flatMap(Ember.look(on:)) : nil
        (look ?? NSAppearance(named: .darkAqua)!).performAsCurrentDrawingAppearance {
            if shared, dividers { for f in frames().dropLast() { Ember.divider(x: f.frame.maxX + gap * scale / 2, midY: bounds.midY) } }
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
    /// Quand clignoter : sous ou sur, et le seuil.
    private struct AlertRule { let side = NSPopUpButton(), level = NSTextField(), step = NSStepper() }
    private struct Row { let slot: Slot; let live: LiveCell; let value: NSTextField; let bar: EmberCheck; let panel: EmberCheck?; let inBubble: EmberCheck?; let alert: EmberCheck?; let rule: AlertRule?; let icon: NSPopUpButton; let parts: [(Parts, EmberCheck)] }
    private var rows: [Row] = []
    let preview = Preview()
    private let hint = NSTextField(labelWithString: "")
    private let rate = NSPopUpButton(), graphWidth = NSPopUpButton(), density = NSPopUpButton()
    private let backdrop = NSPopUpButton(), well = NSColorWell()
    private let palette = NSPopUpButton(), calm = NSColorWell(), busy = NSColorWell(), link = NSPopUpButton(), language = NSPopUpButton(), bubble = NSPopUpButton()
    private let spacing = NSSlider(), spacingValue = NSTextField(labelWithString: "")
    private let pace = NSPopUpButton()
    private lazy var dividersLabel = text(tr("Séparateur", "Divider"), 13)
    private let login = EmberCheck(tr("Ouvrir au démarrage", "Open at login")), compact = EmberCheck(tr("Mode compact", "Compact mode")), dividers = EmberCheck(tr("Séparateur", "Divider"))
    private static let width: CGFloat = 988

    init(_ c: Config) {
        config = c
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = tr("Réglages de Braise", "Braise Settings")
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
        sync()
    }
    func windowWillClose(_ n: Notification) {
        window.makeFirstResponder(nil)   // valide une saisie en cours
        onClose?()
    }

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
        preview.toolTip = tr("Glisse une valeur pour changer sa place dans la barre", "Drag a value to change its place in the bar")
        preview.onReorder = { [unowned self] o in if o != self.config.bar { self.config.bar = o } }
        put(preview, in: page, pad, y, inner, 44); y += 50
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        put(hint, in: page, pad + 4, y, inner - 8, 16); y += 26

        let xs: [CGFloat] = [308, 366, 422, 478, 534, 596, 654, 706, 758, 816]   // centres des cases
        for (k, x) in xs.enumerated() {
            let t = [tr("Barre", "Bar"), tr("Panneau", "Panel"), tr("Bulle", "Bubble"), tr("Libellé", "Label"), tr("Icône", "Icon"), tr("Colonnes", "Graph"), tr("Valeur", "Value"), tr("Empilé", "Stacked"), tr("Teinté", "Tinted"), tr("Attention", "Alert")][k]
            let l = text(t, 11, .semibold, .secondaryLabelColor)
            l.alignment = .center
            if k == 9 { l.toolTip = tr("Fait clignoter le libellé et la valeur dans la barre, sous ou sur le pourcentage choisi", "Blinks the label and value in the bar, below or above the chosen percentage") }
            if k == 8 { l.toolTip = tr("Colore les chiffres selon leur niveau, avec le thème des graphes", "Colors the numbers by level, using the graph theme") }
            if k == 4 { l.toolTip = tr("Remplace le texte du libellé par une icône", "Replaces the label text with an icon") }
            if k == 2 { l.toolTip = tr("Au survol de la barre : l'appli la plus gourmande, ou le point d'accès pour le Wi-Fi", "On hover: the top app, or the access point for Wi-Fi") }
            if k == 7 { l.toolTip = tr("Place la valeur sous le libellé", "Puts the value below the label") }
            put(l, in: page, pad + (k == 9 ? 871 : x) - 35, y, 70, 16)   // Attention : quatre contrôles, titre au milieu
        }
        put(text(tr("Informations", "Items"), 11, .semibold, .secondaryLabelColor), in: page, pad + 14, y, 200, 16)
        y += 20
        let table = Card()
        put(table, in: page, pad, y, inner, CGFloat(Slot.all.count) * rowH + 12)
        for (i, s) in Slot.all.enumerated() {
            let ry = 6 + CGFloat(i) * rowH, ok = config.has(s)
            let live = LiveCell()
            live.inverted = s.metric?.lowIsHot ?? false
            put(live, in: table, 14, ry, 28, 28)
            put(text(s.title, 13, .medium, ok ? .labelColor : .tertiaryLabelColor), in: table, 54, ry + 5, 130, 18)
            let value = text(ok ? "–" : tr("absent de ce Mac", "not on this Mac"), 11.5, .regular, ok ? .secondaryLabelColor : .tertiaryLabelColor)
            value.alignment = .right
            put(value, in: table, 150, ry + 6, 140, 17)
            func check(_ what: String, _ x: CGFloat, _ f: @escaping (Bool) -> Void) -> EmberCheck {
                let c = EmberCheck(s.title + tr(" : ", ": ") + what)
                c.isEnabled = ok
                c.onToggle = f
                put(c, in: table, x - 13, ry + 1, 26, 26)
                return c
            }
            let bar = check(tr("dans la barre", "in the bar"), xs[0]) { [unowned self] on in
                self.config.bar = on ? self.config.bar + [s] : self.config.bar.filter { $0 != s }
            }
            let panel = s.metric.map { m in
                check(tr("dans le panneau", "in the panel"), xs[1]) { [unowned self] on in
                    self.config.panel = on ? self.config.panel + [m] : self.config.panel.filter { $0 != m }
                }
            }
            let inBubble = s.metric.flatMap { m in
                !m.hasBubble ? nil : check(tr("dans la bulle", "in the bubble"), xs[2]) { [unowned self] on in
                    self.config.bubbleMetrics = on ? self.config.bubbleMetrics + [m] : self.config.bubbleMetrics.filter { $0 != m }
                }
            }
            let alert = s.metric.flatMap { m in
                !m.hasPercent ? nil : check(tr("clignote selon le seuil", "blinks at the threshold"), xs[9]) { [unowned self] on in
                    self.config.alerts = on ? self.config.alerts + [m] : self.config.alerts.filter { $0 != m }
                }
            }
            let rule = alert.map { _ in AlertRule() }
            if let a = rule {
                a.side.addItems(withTitles: [tr("sous", "below"), tr("sur", "above")])
                a.side.isBordered = false
                a.side.font = .systemFont(ofSize: 12)
                a.side.target = self; a.side.action = #selector(alertSideChanged(_:))
                a.side.toolTip = tr("Clignote sous ou sur ce pourcentage", "Blinks below or above this percentage")
                a.side.setAccessibilityLabel(s.title + tr(" : sous ou sur le seuil", ": below or above the threshold"))
                put(a.side, in: table, 830, ry + 3, 62, 22)
                a.level.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                a.level.alignment = .right
                a.level.isBordered = false
                a.level.drawsBackground = false
                a.level.cell?.sendsActionOnEndEditing = true
                a.level.target = self; a.level.action = #selector(alertTyped(_:))
                a.level.toolTip = tr("Seuil : clique pour saisir une valeur de 0 à 100", "Threshold: click to type a value from 0 to 100")
                a.level.setAccessibilityLabel(s.title + tr(" : seuil", ": threshold"))
                put(a.level, in: table, 888, ry + 6, 42, 17)
                a.step.minValue = Double(Config.alertLevels.lowerBound)
                a.step.maxValue = Double(Config.alertLevels.upperBound)
                a.step.valueWraps = false
                a.step.controlSize = .small
                a.step.target = self; a.step.action = #selector(alertStepped(_:))
                a.step.setAccessibilityLabel(s.title + tr(" : seuil", ": threshold"))
                put(a.step, in: table, 931, ry + 4, 15, 21)
            }
            let parts: [(Parts, EmberCheck)] = [(.label, tr("libellé", "label"), 3), (.columns, tr("colonnes", "graph"), 5), (.value, tr("valeur", "value"), 6), (.stacked, tr("valeur sous le libellé", "value below the label"), 7), (.tinted, tr("chiffres colorés selon leur niveau", "numbers colored by level"), 8)].map { p, n, k in
                (p, check(n, xs[k]) { [unowned self] on in
                    self.config.setParts(on ? self.config.parts(s).union(p) : self.config.parts(s).subtracting(p), s)
                })
            }
            let icon = NSPopUpButton()
            icon.isBordered = false
            icon.imagePosition = .imageOnly
            for (v, name) in [("", tr("Texte", "Text"))] + (s.metric?.icons.map { ($0.symbol, $0.name) } ?? [("auto", tr("Icône", "Icon"))]) {
                icon.addItem(withTitle: name)
                icon.lastItem?.representedObject = v
                icon.lastItem?.image = v.isEmpty ? Self.textIcon(s.metric?.short ?? "Abc")
                    : NSImage(systemSymbolName: v == "auto" ? "sparkles" : v, accessibilityDescription: name)
            }
            icon.identifier = NSUserInterfaceItemIdentifier(s.key)
            icon.target = self; icon.action = #selector(iconChanged(_:))
            icon.toolTip = s == .auto ? tr("Texte, ou icône de la mesure affichée", "Text, or the icon of the item shown") : tr("Texte ou icône à afficher comme libellé", "Text or icon to show as the label")
            icon.setAccessibilityLabel(s.title + tr(" : icône", ": icon"))
            put(icon, in: table, xs[4] - 28, ry + 2, 56, 24)
            rows.append(Row(slot: s, live: live, value: value, bar: bar, panel: panel, inBubble: inBubble, alert: alert, rule: rule, icon: icon, parts: parts))
        }
        y += table.frame.height + 14

        let general = Card()
        put(general, in: page, pad, y, inner, 218)
        put(text(tr("Rafraîchissement", "Refresh"), 13), in: general, 14, 14, 130, 18)
        rate.addItems(withTitles: [tr("1 seconde", "1 second"), tr("2 secondes", "2 seconds"), tr("5 secondes", "5 seconds")])
        rate.target = self; rate.action = #selector(rateChanged)
        put(rate, in: general, 152, 10, 140, 26)
        put(text(tr("Largeur des graphes", "Graph width"), 13), in: general, 658, 14, 140, 18)
        graphWidth.addItems(withTitles: [tr("Petite", "Small"), tr("Moyenne", "Medium"), tr("Grande", "Large")])
        graphWidth.target = self; graphWidth.action = #selector(widthChanged)
        put(graphWidth, in: general, 802, 10, 138, 26)
        put(text(tr("Densité des graphes", "Graph density"), 13), in: general, 14, 82, 130, 18)
        density.addItems(withTitles: Density.allCases.map(\.title))
        density.target = self; density.action = #selector(densityChanged)
        density.toolTip = tr("Plus de colonnes, plus fines, dans la même largeur : l'historique affiché est plus long.", "More, thinner bars in the same width: shows a longer history.")
        put(density, in: general, 152, 78, 140, 26)
        put(text(tr("Qualité de liaison", "Link quality"), 13), in: general, 658, 82, 140, 18)
        for m in LinkMode.allCases { link.addItem(withTitle: m.title) }
        link.target = self; link.action = #selector(linkChanged)
        link.toolTip = tr("Point de couleur devant les débits de la bande passante. « Internet » envoie un ping à \(LinkProbe.host) toutes les 5 secondes.", "Colored dot next to the bandwidth values. “Internet” pings \(LinkProbe.host) every 5 seconds.")
        put(link, in: general, 802, 78, 138, 26)
        put(text(tr("Couleur des graphes", "Graph colors"), 13), in: general, 14, 116, 136, 18)
        for t in Ember.themes {
            palette.addItem(withTitle: Ember.title(t.name))
            palette.lastItem?.image = NSImage(size: NSSize(width: 26, height: 12), flipped: false) { r in
                let p = Ember.palette(t.name)
                for (i, h) in [5.0, 7, 9, 12].enumerated() {
                    Ember.color(Double(i) / 3, in: p).setFill()
                    NSBezierPath(roundedRect: NSRect(x: r.minX + 2 + CGFloat(i) * 6, y: r.minY, width: 4, height: h), xRadius: 2, yRadius: 2).fill()
                }
                return true
            }
        }
        palette.addItem(withTitle: tr("Personnalisé", "Custom"))
        palette.target = self; palette.action = #selector(paletteChanged)
        put(palette, in: general, 152, 112, 140, 26)
        for (w, x, name) in [(calm, 304.0, tr("Calme", "Calm")), (busy, 404.0, tr("Chargé", "Busy"))] {
            w.target = self; w.action = #selector(paletteWellChanged)
            w.setAccessibilityLabel(tr("Couleur des graphes : ", "Graph color: ") + name.lowercased())
            put(w, in: general, x, 113, 44, 24)
            put(text(name, 11, .regular, .secondaryLabelColor), in: general, x + 50, 118, 48, 16)
        }
        put(text(tr("Fond des icônes", "Icon background"), 13), in: general, 14, 48, 130, 18)
        backdrop.addItem(withTitle: tr("Aucun", "None"))
        for b in Ember.backgrounds {
            backdrop.addItem(withTitle: Ember.title(b.name))
            backdrop.lastItem?.image = NSImage(size: NSSize(width: 22, height: 12), flipped: false) { r in
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
                Ember.color(hex: b.hex)?.setFill()
                p.fill()
                NSColor.gray.withAlphaComponent(0.5).setStroke()
                p.stroke()
                return true
            }
        }
        backdrop.addItem(withTitle: tr("Personnalisé", "Custom"))
        backdrop.target = self; backdrop.action = #selector(backdropChanged)
        put(backdrop, in: general, 152, 44, 140, 26)
        NSColorPanel.shared.showsAlpha = true
        well.target = self; well.action = #selector(wellChanged)
        well.toolTip = tr("Choisir une autre couleur", "Choose another color")
        well.setAccessibilityLabel(tr("Couleur de fond des icônes", "Icon background color"))
        put(well, in: general, 304, 45, 44, 24)
        put(text(tr("Séparation", "Spacing"), 13), in: general, 658, 48, 76, 18)
        spacing.minValue = Double(Config.gaps.lowerBound)
        spacing.maxValue = Double(Config.gaps.upperBound)
        spacing.trackFillColor = Ember.accent(0.4)
        spacing.target = self; spacing.action = #selector(spacingChanged)
        spacing.toolTip = tr("Écart entre les infos de la barre. 16 points : écart habituel de macOS.", "Gap between items in the bar. 16 points is the usual macOS gap.")
        spacing.setAccessibilityLabel(tr("Séparation entre les infos", "Spacing between items"))
        put(spacing, in: general, 742, 45, 150, 24)
        spacingValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        spacingValue.textColor = .secondaryLabelColor
        spacingValue.alignment = .right
        put(spacingValue, in: general, 898, 49, 42, 17)
        put(text(tr("Langue", "Language"), 13), in: general, 14, 150, 130, 18)
        language.addItems(withTitles: Language.allCases.map(\.title))
        language.target = self; language.action = #selector(languageChanged)
        language.toolTip = tr("« Automatique » suit la langue du Mac.", "“Automatic” follows your Mac’s language.")
        put(language, in: general, 152, 146, 140, 26)
        compact.onToggle = { [unowned self] on in self.config.compact = on }
        compact.toolTip = tr("Un seul fond pour toutes les infos et débits abrégés (« 12 M » pour 12 Mo/s).",
                             "A single background for all items and short speeds (“12 M” for 12 MB/s).")
        put(compact, in: general, 653, 146, 26, 26)
        put(text(tr("Mode compact", "Compact mode"), 13), in: general, 684, 150, 108, 18)
        dividers.onToggle = { [unowned self] on in self.config.dividers = on }
        dividers.toolTip = tr("Trait fin entre les infos, en mode compact", "Thin line between items, in compact mode")
        put(dividers, in: general, 797, 146, 26, 26)
        put(dividersLabel, in: general, 828, 150, 112, 18)
        put(text(tr("Bulle au survol", "Hover bubble"), 13), in: general, 14, 184, 130, 18)
        bubble.addItems(withTitles: BubbleStyle.allCases.map(\.title))
        bubble.target = self; bubble.action = #selector(bubbleChanged)
        bubble.toolTip = tr("Quand la souris reste sur la barre. Choisis ici comment montrer les catégories, et lesquelles dans la colonne « Bulle ».",
                            "When the pointer rests on the menu bar. Choose here how categories are shown, and which ones in the “Bubble” column.")
        put(bubble, in: general, 152, 180, 140, 26)
        login.onToggle = { [unowned self] on in self.setLogin(on) }
        put(login, in: general, 653, 180, 26, 26)
        put(text(tr("Ouvrir au démarrage du Mac", "Open at login"), 13), in: general, 684, 184, 240, 18)
        put(text(tr("Clignotement", "Blinking"), 13), in: general, 658, 116, 140, 18)
        pace.addItems(withTitles: Pace.allCases.map(\.title))
        pace.target = self; pace.action = #selector(paceChanged)
        pace.toolTip = tr("Durée d'un clignotement complet", "Length of one full blink")
        put(pace, in: general, 802, 112, 138, 26)
        y += 218 + 18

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
            r.bar.toolTip = on && bar.count == 1 ? tr("Il faut garder au moins une icône", "At least one icon must stay") : nil
            if let b = r.inBubble {
                b.state = r.slot.metric.map(config.bubbleMetrics.contains) == true ? .on : .off
                b.isEnabled = config.has(r.slot) && config.bubble != .off
            }
            if let p = r.panel { p.state = r.slot.metric.map(panel.contains) == true ? .on : .off }
            if let a = r.alert, let m = r.slot.metric {
                a.state = config.alerts.contains(m) ? .on : .off
                let own = on && !config.parts(r.slot).isDisjoint(with: [.label, .value])
                let auto = bar.contains(.auto) && AutoPicker.watched.contains(m) && !config.parts(.auto).isDisjoint(with: [.label, .value])
                a.isEnabled = config.has(r.slot) && (own || auto)
                if let u = r.rule {
                    u.side.selectItem(at: config.alertAbove(m) ? 1 : 0)
                    if u.level.currentEditor() == nil { u.level.stringValue = percent(Double(config.alertLevel(m)) / 100) }
                    u.step.integerValue = config.alertLevel(m)
                    let live = a.isEnabled && a.state == .on
                    for c in [u.side, u.level, u.step] as [NSControl] { c.isEnabled = live }
                    u.level.textColor = live ? .labelColor : .tertiaryLabelColor
                }
            }
            let parts = config.parts(r.slot), symbol = config.icon(r.slot, r.slot.metric ?? .cpu)
            r.icon.selectItem(at: r.slot == .auto ? (symbol == nil ? 0 : 1) : (r.slot.metric?.icons.firstIndex { $0.symbol == symbol }.map { $0 + 1 } ?? 0))
            r.icon.isEnabled = on && parts.contains(.label)
            for (p, c) in r.parts {
                c.state = parts.contains(p) ? .on : .off
                if p == .tinted {   // vaut aussi pour la tuile du panneau
                    let tile = r.slot.metric.map { panel.contains($0) && $0 != .disk && $0 != .battery } == true   // ces deux tuiles sont des jauges
                    c.isEnabled = config.has(r.slot) && (tile || on && (parts.contains(.value) || symbol == "wifi" && parts.contains(.label)))
                    c.toolTip = r.slot == .metric(.band) ? tr("Colore les nombres selon le débit ; les flèches restent bleue et orange", "Colors the numbers by speed; the arrows stay blue and orange")
                        : tr("Colore les chiffres selon leur niveau, avec le thème des graphes", "Colors the numbers by level, using the graph theme")
                } else if p == .stacked {
                    let can = r.slot.metric?.canStack ?? true
                    c.isEnabled = on && can && parts.isSuperset(of: [.label, .value])
                    c.toolTip = can ? tr("Place la valeur sous le libellé ou l'icône", "Puts the value below the label or icon") : tr("Déjà sur deux lignes", "Already on two lines")
                } else {
                    c.isEnabled = on && parts.content != p   // au moins un élément
                }
            }
        }
        rate.selectItem(at: [1.0, 2.0, 5.0].firstIndex(of: config.interval) ?? 1)
        graphWidth.selectItem(at: [4, 8, 12].firstIndex(of: config.columns) ?? 1)
        density.selectItem(at: config.density.rawValue)
        language.selectItem(at: Language.allCases.firstIndex(of: config.language) ?? 0)
        link.selectItem(at: LinkMode.allCases.firstIndex(of: config.link) ?? 0)
        let key = config.palette ?? Ember.themes[0].name, p = Ember.palette(key)
        palette.selectItem(at: Ember.themes.firstIndex { $0.name == key } ?? Ember.themes.count)
        for (w, c) in [(calm, p[0]), (busy, p[2])] where Ember.hex(w.color) != Ember.hex(c) { w.color = c }
        if Int(spacing.doubleValue.rounded()) != config.gap { spacing.doubleValue = Double(config.gap) }
        spacingValue.stringValue = "\(config.spacing) pt"
        pace.selectItem(at: Pace.allCases.firstIndex(of: config.alertPace) ?? 1)
        pace.isEnabled = !config.alerts.isEmpty
        compact.state = config.compact ? .on : .off
        bubble.selectItem(at: BubbleStyle.allCases.firstIndex(of: config.bubble) ?? 0)
        dividers.state = config.dividers ? .on : .off
        dividers.isEnabled = config.compact && config.grouped
        dividersLabel.textColor = config.compact && config.grouped ? .labelColor : .tertiaryLabelColor
        spacing.isEnabled = !(config.compact && config.grouped)   // l'écart compact est fixe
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
        preview.show(config.bar, images, gap: CGFloat(config.spacing), shared: config.compact && config.grouped, dividers: config.dividers, backdrop: config.background.flatMap(Ember.color(hex:)))
        let room = NSScreen.main.map { $0.auxiliaryTopRightArea?.width ?? $0.frame.width / 2 } ?? 700
        let wide = preview.total > room * 0.6
        hint.stringValue = tr("Place occupée dans la barre : \(Int(preview.total)) points.", "Space used in the menu bar: \(Int(preview.total)) points.")
            + (!wide ? (config.bar.count > 1 ? tr(" Glisse les valeurs ci-dessus pour changer leur ordre.", " Drag the values above to reorder them.") : "") : config.grouped ? tr(" macOS risque de masquer toute l'icône groupée, faute de place.", " macOS may hide the whole grouped icon for lack of room.")
                : tr(" macOS risque de masquer des icônes, faute de place.", " macOS may hide some icons for lack of room."))
        hint.textColor = wide ? Ember.accent(0.6) : .secondaryLabelColor
    }

    @objc private func rateChanged() { config.interval = [1.0, 2.0, 5.0][rate.indexOfSelectedItem] }
    @objc private func languageChanged() { config.language = Language.allCases[language.indexOfSelectedItem] }
    @objc private func bubbleChanged() { config.bubble = BubbleStyle.allCases[bubble.indexOfSelectedItem] }
    func chooseBubble(_ b: BubbleStyle) { bubble.selectItem(withTitle: b.title); bubble.sendAction(bubble.action, to: bubble.target) }
    func toggleDividers() { dividers.performClick(nil) }
    func toggleCompact() { compact.performClick(nil) }
    func chooseLanguage(_ l: Language) { language.selectItem(withTitle: l.title); language.sendAction(language.action, to: language.target) }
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
    /// Ligne d'où vient un contrôle d'alerte.
    private func alertRow(_ c: NSControl) -> (Metric, AlertRule)? {
        rows.lazy.compactMap { r in r.rule.flatMap { a in r.slot.metric.map { ($0, a) } } }.first { $0.1.side === c || $0.1.level === c || $0.1.step === c }
    }
    @objc private func alertSideChanged(_ c: NSPopUpButton) {
        guard let (m, a) = alertRow(c) else { return }
        config.setAlertAbove(a.side.indexOfSelectedItem == 1, m)
    }
    @objc private func alertStepped(_ c: NSStepper) {
        guard let (m, a) = alertRow(c) else { return }
        a.level.abortEditing()
        config.setAlertLevel(c.integerValue, m)
    }
    @objc private func alertTyped(_ c: NSTextField) {
        guard let (m, _) = alertRow(c) else { return }
        // « 25 », « 25 % » ou « 25% » ; toute autre saisie est ignorée.
        let typed = Int(c.stringValue.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
        let v = typed.map { min(Config.alertLevels.upperBound, max(Config.alertLevels.lowerBound, $0)) } ?? config.alertLevel(m)
        c.stringValue = percent(Double(v) / 100)
        if v != config.alertLevel(m) { config.setAlertLevel(v, m) }
    }
    @objc private func paceChanged() { config.alertPace = Pace.allCases[pace.indexOfSelectedItem] }
    /// Pour l'autotest : règle le sens et saisit le seuil dans les vrais contrôles.
    func setAlert(_ m: Metric, above: Bool, _ typed: String) {
        guard let a = rows.first(where: { $0.slot == .metric(m) })?.rule else { return }
        a.side.selectItem(at: above ? 1 : 0); a.side.sendAction(a.side.action, to: a.side.target)
        a.level.stringValue = typed; a.level.sendAction(a.level.action, to: a.level.target)
    }
    func alertText(_ m: Metric) -> String? { rows.first { $0.slot == .metric(m) }?.rule?.level.stringValue }
    func choosePace(_ p: Pace) { pace.selectItem(withTitle: p.title); pace.sendAction(pace.action, to: pace.target) }
    @discardableResult
    func toggleAlert(_ m: Metric) -> Bool {
        guard let a = rows.first(where: { $0.slot == .metric(m) })?.alert else { return false }
        a.performClick(nil)
        return true
    }
    func slide(_ v: Int) { spacing.doubleValue = Double(v); spacing.sendAction(spacing.action, to: spacing.target) }
    @objc private func wellChanged() { config.background = Ember.hex(well.color) }
    /// Pour l'autotest : choisit une entrée de la vraie liste.
    func chooseBackdrop(_ title: String) {
        backdrop.selectItem(withTitle: title)
        backdrop.sendAction(backdrop.action, to: backdrop.target)
    }
    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch {
            // Cas courant : une copie de Braise, ouverte depuis un autre dossier, est déjà inscrite.
            let a = NSAlert()
            a.messageText = on ? tr("macOS refuse l'ouverture au démarrage", "macOS refused to open Braise at login") : tr("macOS refuse de retirer l'ouverture au démarrage", "macOS refused to stop opening Braise at login")
            a.informativeText = tr("Une autre copie de Braise est peut-être déjà inscrite. Retire « Braise » de la liste des éléments d'ouverture, puis réessaie.\n\n(\(error.localizedDescription))", "Another copy of Braise may already be registered. Remove “Braise” from the login items list, then try again.\n\n(\(error.localizedDescription))")
            a.addButton(withTitle: tr("Ouvrir la liste", "Open the list"))
            a.addButton(withTitle: tr("Annuler", "Cancel"))
            if a.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
        sync()
    }
    /// Pour l'autotest : actionne la vraie case.
    func toggle(_ s: Slot) { rows.first { $0.slot == s }?.bar.performClick(nil) }
    func togglePart(_ s: Slot, _ p: Parts) { rows.first { $0.slot == s }?.parts.first { $0.0 == p }?.1.performClick(nil) }
    @discardableResult
    func toggleBubble(_ m: Metric) -> Bool {
        guard let b = rows.first(where: { $0.slot == .metric(m) })?.inBubble else { return false }
        b.performClick(nil)
        return true
    }
    func togglePanel(_ m: Metric) { rows.first { $0.slot == .metric(m) }?.panel?.performClick(nil) }
}
