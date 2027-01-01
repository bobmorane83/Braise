import AppKit
import ServiceManagement

/// Case à cocher discrète : contour fin, simple coche.
final class EmberCheck: NSButton {
    var onToggle: ((Bool) -> Void)?
    private let caption: String
    init(_ label: String, caption: String) {
        self.caption = caption
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        setButtonType(.switch)
        title = ""
        setAccessibilityLabel(label)
        target = self
        action = #selector(flip)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func flip() { onToggle?(state == .on) }
    private func words(_ c: NSColor) -> NSAttributedString { styled(caption, 13, .regular, c) }
    override var intrinsicContentSize: NSSize { NSSize(width: 32 + ceil(words(.labelColor).size().width), height: 26) }
    override var focusRingMaskBounds: NSRect { box }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill() }
    private var box: NSRect { NSRect(x: 4, y: bounds.midY - 7, width: 14, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        let fade: CGFloat = isEnabled ? 1 : 0.35, on = state == .on, t = words(isEnabled ? .labelColor : .tertiaryLabelColor)
        t.draw(at: NSPoint(x: 28, y: bounds.midY - t.size().height / 2))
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
    var movable = true { didSet { if movable != oldValue { window?.invalidateCursorRects(for: self) } } }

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
        guard movable, order.count > 1 else { return }
        for f in frames() { addCursorRect(f.frame.insetBy(dx: -gap * scale / 2, dy: -10), cursor: .openHand) }
    }
    override func mouseDown(with e: NSEvent) {
        let x = convert(e.locationInWindow, from: nil).x, reach = gap * scale / 2 + 1
        guard movable, order.count > 1, let hit = frames().first(where: { x >= $0.frame.minX - reach && x <= $0.frame.maxX + reach }) else { return }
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

/// Ce que montre la partie droite de la fenêtre.
enum SettingsPage: Equatable {
    case item(Slot), bubble, general
    var slot: Slot? { if case .item(let s) = self { return s } else { return nil } }
}

/// Une ligne de la liste : le nom de l'info et son dessin exact dans la barre, estompé si elle n'y est pas.
final class ItemCell: NSButton {
    let page: SettingsPage
    var onPick: (() -> Void)?, onMove: ((Int) -> Void)?
    var isOn = false { didSet { state = isOn ? .on : .off; needsDisplay = true } }
    private var picture: NSImage?, shown = true
    private let name: String
    init(_ page: SettingsPage, _ name: String) {
        (self.page, self.name) = (page, name)
        super.init(frame: .zero)
        setButtonType(.radio)
        title = ""
        setAccessibilityLabel(name)
        target = self
        action = #selector(pick)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// `shown` : présente dans la barre.
    func show(_ i: NSImage?, shown: Bool) {
        (picture, self.shown) = (i, shown)
        needsDisplay = true
    }
    /// Échelle du dessin ; 1 = taille réelle.
    var scale: CGFloat { picture.map { min(1, (bounds.width - 134) / $0.size.width) } ?? 1 }
    @objc private func pick() { onPick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 125: onMove?(1)
        case 126: onMove?(-1)
        default: super.keyDown(with: e)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        if isOn || isHighlighted {
            NSColor.labelColor.withAlphaComponent(isOn ? 0.12 : 0.06).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 8, yRadius: 8).fill()
        }
        let t = styled(name, 13, isOn ? .semibold : .medium, shown ? .labelColor : .secondaryLabelColor)
        t.draw(at: NSPoint(x: 10, y: bounds.midY - t.size().height / 2))
        guard let p = picture else { return }
        let k = scale, r = NSRect(x: bounds.maxX - 10 - p.size.width * k, y: bounds.midY - p.size.height * k / 2, width: p.size.width * k, height: p.size.height * k)
        p.draw(in: r, from: .zero, operation: .sourceOver, fraction: shown ? 1 : 0.35, respectFlipped: true, hints: nil)
    }
}

/// Graphe en direct, en tête de fiche.
private final class LiveCell: NSView {
    var history: [Double] = [], split: [Ember.Split]?, inverted = false, density = Density.normal
    override func draw(_ dirtyRect: NSRect) {
        let area = bounds, count = min(Density.samples, density.count(in: bounds.width))
        if let split { Ember.splitColumns(split, count: count, in: area, gap: density.gap) }
        else { Ember.columns(history, count: count, in: area, gap: density.gap, inverted: inverted) }
    }
}

final class SettingsController: NSObject, NSWindowDelegate {
    let config: Config
    let window: NSWindow
    var onClose: (() -> Void)?
    /// Quand clignoter : sous ou sur, et le seuil.
    private struct AlertRule {
        let side = NSPopUpButton(), level = NSTextField(), step = NSStepper(), pace = NSPopUpButton(), delay = NSTextField(), delayStep = NSStepper()
        let inPanel: EmberCheck, labels: [NSTextField]
        func owns(_ c: NSControl) -> Bool { [side, level, step, pace, delay, delayStep].contains { $0 === c } }
    }
    private struct Row { let slot: Slot; let sheet: NSView; let live: LiveCell; let value: NSTextField; let bar: EmberCheck; let panel: EmberCheck?; let alert: EmberCheck?; let rule: AlertRule?; let icon: NSPopUpButton; let graphWidth: NSPopUpButton; let density: NSPopUpButton; let parts: [(Parts, EmberCheck)] }
    private var rows: [Row] = [], cells: [ItemCell] = []
    private let general = Card(), bubblePage = Card()
    let bubbleList = BubbleList()
    private let followBar = NSButton()
    let preview = Preview()
    private let hint = NSTextField(labelWithString: "")
    private let rate = NSPopUpButton()
    private let backdrop = NSPopUpButton(), well = NSColorWell()
    private let palette = NSPopUpButton(), calm = NSColorWell(), busy = NSColorWell(), link = NSPopUpButton(), language = NSPopUpButton(), look = NSPopUpButton(), bubble = NSPopUpButton()
    private let spacing = NSSlider(), spacingValue = NSTextField(labelWithString: "")
    private let login = EmberCheck(tr("Ouvrir au démarrage", "Open at login"), caption: tr("Ouvrir au démarrage du Mac", "Open at login")), compact = EmberCheck(tr("Mode compact", "Compact mode"), caption: tr("Mode compact", "Compact mode")), dividers = EmberCheck(tr("Séparateur", "Divider"), caption: tr("Séparateur", "Divider"))
    private let separate = EmberCheck(tr("Infos séparées", "Separate items"), caption: tr("Infos séparées", "Separate items"))
    private let perScreen = EmberCheck(tr("Une configuration par écran", "One setup per display"), caption: tr("Une configuration par écran", "One setup per display")), screenName = NSTextField(labelWithString: "")
    private let mainOnly = EmberCheck(tr("Seulement sur l'écran principal", "Only on the main display"), caption: tr("Seulement sur l'écran principal", "Only on the main display"))
    var display: () -> Display? = { Display.main }
    private static let width: CGFloat = 830

    init(_ c: Config) {
        config = c
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = tr("Réglages de Braise", "Braise Settings")
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
        sync()
        select(config.bar[0])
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
        let page = Page(), pad: CGFloat = 18, inner = Self.width - 2 * pad
        func put(_ v: NSView, in p: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            v.frame = NSRect(x: x, y: y, width: w, height: h)
            p.addSubview(v)
        }
        var y: CGFloat = 16
        preview.onReorder = { [unowned self] o in if o != self.config.bar { self.config.bar = o } }
        put(preview, in: page, pad, y, inner, 44); y += 50
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        put(hint, in: page, pad + 4, y, inner - 8, 16); y += 26

        // Seize lignes en tout : la fenêtre doit tenir sur un petit écran.
        // À gauche, chaque info telle qu'elle est dans la barre ; à droite, la fiche de celle qu'on choisit.
        let rowH: CGFloat = 36, listW: CGFloat = 344, gap: CGFloat = 12, height = CGFloat(Slot.all.count + 2) * rowH + 22
        let list = Card()
        put(list, in: page, pad, y, listW, height)
        func add(_ page: SettingsPage, _ title: String, _ top: CGFloat) {
            let c = ItemCell(page, title)
            c.onPick = { [unowned self] in self.select(page) }
            c.onMove = { [unowned self] step in self.move(step) }
            put(c, in: list, 6, top, listW - 12, rowH)
            cells.append(c)
        }
        for (i, s) in Slot.all.enumerated() { add(.item(s), s.title, 6 + CGFloat(i) * rowH) }
        let line = NSBox()
        line.boxType = .separator
        put(line, in: list, 16, 10 + CGFloat(Slot.all.count) * rowH, listW - 32, 1)
        add(.bubble, tr("Bulle au survol", "Hover bubble"), 16 + CGFloat(Slot.all.count) * rowH)
        add(.general, tr("Général", "General"), 16 + CGFloat(Slot.all.count + 1) * rowH)

        let sheetX = pad + listW + gap, sheetW = inner - listW - gap
        func sheet() -> Card {
            let c = Card()
            c.isHidden = true
            put(c, in: page, sheetX, y, sheetW, height)
            return c
        }
        func section(_ t: String, in p: NSView, _ top: CGFloat) {
            put(text(t, 11, .semibold, .secondaryLabelColor), in: p, 18, top, sheetW - 36, 16)
        }
        for s in Slot.all {
            let ok = config.has(s), card = sheet(), live = LiveCell()
            put(text(s.title, 16, .semibold), in: card, 18, 14, 190, 22)
            let value = text(ok ? "–" : tr("absent de ce Mac", "not on this Mac"), 14, .medium, ok ? .labelColor : .tertiaryLabelColor)
            value.alignment = .right
            put(value, in: card, 170, 15, sheetW - 188, 20)
            live.inverted = s.metric?.lowIsHot ?? false
            put(live, in: card, 18, 46, sheetW - 36, 40)
            var top: CGFloat = 102
            func check(_ caption: String, _ help: String? = nil, x: CGFloat = 14, _ f: @escaping (Bool) -> Void) -> EmberCheck {
                let c = EmberCheck(s.title + tr(" : ", ": ") + caption.lowercased(), caption: caption)
                c.isEnabled = ok
                c.toolTip = help
                c.onToggle = f
                put(c, in: card, x, top, c.intrinsicContentSize.width, 26)
                top += 28
                return c
            }
            section(tr("Afficher", "Show"), in: card, top); top += 20
            let bar = check(tr("Dans la barre des menus", "In the menu bar")) { [unowned self] on in
                self.config.bar = on ? self.config.bar + [s] : self.config.bar.filter { $0 != s }
            }
            let panel = s.metric.map { m in
                check(tr("Dans le panneau", "In the panel"), tr("La tuile du panneau qui s'ouvre au clic", "The tile in the panel that opens on click")) { [unowned self] on in
                    self.config.panel = on ? self.config.panel + [m] : self.config.panel.filter { $0 != m }
                }
            }
            top += 10
            section(tr("Contenu dans la barre", "Content in the bar"), in: card, top); top += 20
            let iconTop = top
            let parts: [(Parts, EmberCheck)] = [(.label, tr("Libellé", "Label")), (.columns, tr("Graphe", "Graph")), (.value, tr("Valeur", "Value")),
                                                (.stacked, tr("Valeur sous le libellé", "Value below the label")), (.tinted, tr("Chiffres colorés selon leur niveau", "Numbers colored by level"))].map { p, n in
                (p, check(n) { [unowned self] on in
                    self.config.setParts(on ? self.config.parts(s).union(p) : self.config.parts(s).subtracting(p), s)
                })
            }
            let icon = NSPopUpButton()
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
            put(icon, in: card, sheetW - 198, iconTop, 180, 26)
            let graphWidth = NSPopUpButton(), density = NSPopUpButton()
            graphWidth.addItems(withTitles: [tr("Petite largeur", "Small width"), tr("Largeur moyenne", "Medium width"), tr("Grande largeur", "Large width")])
            density.addItems(withTitles: Density.allCases.map { tr("Densité ", "") + $0.title.lowercased() + tr("", " density") }.map { $0.prefix(1).uppercased() + $0.dropFirst() })
            for (p, action, name) in [(graphWidth, #selector(widthChanged(_:)), tr(" : largeur du graphe", ": graph width")), (density, #selector(densityChanged(_:)), tr(" : densité du graphe", ": graph density"))] {
                p.identifier = NSUserInterfaceItemIdentifier(s.key)
                p.target = self; p.action = action
                p.setAccessibilityLabel(s.title + name)
            }
            graphWidth.toolTip = tr("Largeur du graphe dans la barre", "Width of the graph in the bar")
            density.toolTip = tr("Plus de colonnes, plus fines, dans la même largeur : l'historique affiché est plus long. Vaut aussi pour la tuile du panneau.", "More, thinner bars in the same width: shows a longer history. Also applies to the panel tile.")
            put(graphWidth, in: card, sheetW - 332, iconTop + 28, 150, 26)
            put(density, in: card, sheetW - 178, iconTop + 28, 160, 26)
            if s == .metric(.band) {
                put(text(tr("Qualité de liaison", "Link quality"), 13), in: card, 40, top + 5, 182, 18)
                for m in LinkMode.allCases { link.addItem(withTitle: m.title) }
                link.target = self; link.action = #selector(linkChanged)
                link.toolTip = tr("Point de couleur devant les débits. « Internet » envoie un ping à \(LinkProbe.host) toutes les 15 secondes, ou 5 en cas de doute.", "Colored dot next to the speeds. “Internet” pings \(LinkProbe.host) every 15 seconds, or 5 when in doubt.")
                link.setAccessibilityLabel(tr("Qualité de liaison", "Link quality"))
                put(link, in: card, sheetW - 198, top, 180, 26)
                top += 28
            }

            var alert: EmberCheck?, rule: AlertRule?
            top += 10
            section(tr("Alerte", "Alert"), in: card, top); top += 20
            if s == .auto {
                put(text(tr("Clignote selon le réglage de l'info affichée.", "Blinks according to the settings of the item shown."), 13, .regular, .secondaryLabelColor), in: card, 18, top + 4, sheetW - 36, 18)
            }
            if let m = s.metric {
                let at = top
                alert = check(m == .disk ? tr("Si l'espace libre est", "Blink if free space is") : m == .wifi ? tr("Clignoter si le signal est", "Blink if the signal is") : tr("Clignoter si la valeur est", "Blink if the value is"), tr("Fait clignoter le libellé et la valeur dans la barre, sous ou sur le seuil choisi", "Blinks the label and value in the bar, below or above the chosen threshold")
                              + (m == .band ? tr(". Compte le plus rapide des deux sens.", ". Uses the faster of the two directions.") : "")) { [unowned self] on in
                    if on, !self.inBar(m) { self.config.setAlertInPanel(true, m) }   // sinon elle ne clignoterait nulle part
                    self.config.alerts = on ? self.config.alerts + [m] : self.config.alerts.filter { $0 != m }
                }
                let labels = [text(tr("Attendre avant de clignoter", "Wait before blinking"), 13), text(tr("Rythme", "Speed"), 13)]
                let delayTop = top, paceTop = top + 28
                for (l, t) in zip(labels, [delayTop, paceTop]) { put(l, in: card, 40, t + 5, 182, 18) }
                top += 56
                let inPanel = check(tr("Pastille clignotante dans le panneau", "Blinking dot in the panel"), x: 38) { [unowned self] on in self.config.setAlertInPanel(on, m) }
                let a = AlertRule(inPanel: inPanel, labels: labels)
                rule = a
                a.side.addItems(withTitles: [tr("sous", "below"), tr("sur", "above")])
                a.side.target = self; a.side.action = #selector(alertSideChanged(_:))
                a.side.toolTip = tr("Clignote sous ou sur ce seuil", "Blinks below or above this threshold")
                a.side.setAccessibilityLabel(s.title + tr(" : sous ou sur le seuil", ": below or above the threshold"))
                put(a.side, in: card, sheetW - 224, at, 84, 26)
                a.level.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                a.level.alignment = .right
                a.level.bezelStyle = .roundedBezel
                a.level.cell?.sendsActionOnEndEditing = true
                a.level.target = self; a.level.action = #selector(alertTyped(_:))
                a.level.toolTip = m == .disk ? tr("Seuil : saisis une taille, par exemple 50 ou 1 To", "Threshold: type a size, for example 50 or 1 TB")
                    : m.alert.digits == nil ? tr("Seuil : saisis un débit, par exemple 2,5 ou 500 Ko/s", "Threshold: type a speed, for example 2.5 or 500 KB/s")
                    : tr("Seuil : saisis une valeur de \(Int(m.alert.range.lowerBound)) à \(Int(m.alert.range.upperBound))", "Threshold: type a value from \(Int(m.alert.range.lowerBound)) to \(Int(m.alert.range.upperBound))")
                a.level.setAccessibilityLabel(s.title + tr(" : seuil", ": threshold"))
                put(a.level, in: card, sheetW - 134, at + 1, 92, 24)
                a.step.minValue = m.alert.range.lowerBound
                a.step.maxValue = m.alert.range.upperBound
                a.step.increment = m.alert.step
                a.step.valueWraps = false
                a.step.target = self; a.step.action = #selector(alertStepped(_:))
                a.step.setAccessibilityLabel(s.title + tr(" : seuil", ": threshold"))
                put(a.step, in: card, sheetW - 38, at, 20, 26)
                let help = tr("Clignote seulement si le seuil est passé depuis ce temps, sans interruption. 0 : tout de suite.", "Blinks only once the threshold has been crossed for this long, without a break. 0: right away.")
                a.delay.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                a.delay.alignment = .right
                a.delay.bezelStyle = .roundedBezel
                a.delay.cell?.sendsActionOnEndEditing = true
                a.delay.target = self; a.delay.action = #selector(delayTyped(_:))
                a.delay.toolTip = help
                a.delay.setAccessibilityLabel(s.title + tr(" : délai en secondes", ": delay in seconds"))
                put(a.delay, in: card, sheetW - 134, delayTop + 1, 92, 24)
                a.delayStep.maxValue = Double(Config.alertDelays.upperBound)
                a.delayStep.valueWraps = false
                a.delayStep.target = self; a.delayStep.action = #selector(delayStepped(_:))
                a.delayStep.setAccessibilityLabel(s.title + tr(" : délai en secondes", ": delay in seconds"))
                put(a.delayStep, in: card, sheetW - 38, delayTop, 20, 26)
                a.pace.addItems(withTitles: Pace.allCases.map(\.title))
                a.pace.target = self; a.pace.action = #selector(paceChanged(_:))
                a.pace.toolTip = tr("Reste allumé pendant cette durée, puis s'éteint 300 ms", "Stays on for this long, then goes off for 300 ms")
                a.pace.setAccessibilityLabel(s.title + tr(" : rythme", ": speed"))
                put(a.pace, in: card, sheetW - 198, paceTop, 180, 26)
            }
            rows.append(Row(slot: s, sheet: card, live: live, value: value, bar: bar, panel: panel, alert: alert, rule: rule, icon: icon, graphWidth: graphWidth, density: density, parts: parts))
        }

        put(bubblePage, in: page, sheetX, y, sheetW, height)
        put(text(tr("Bulle au survol", "Hover bubble"), 16, .semibold), in: bubblePage, 18, 14, sheetW - 36, 22)
        put(text(tr("Affichage", "Display"), 13), in: bubblePage, 18, 52, 152, 18)
        bubble.addItems(withTitles: BubbleStyle.allCases.map(\.title))
        bubble.target = self; bubble.action = #selector(bubbleChanged)
        bubble.toolTip = tr("Quand la souris reste sur la barre : comment montrer les catégories. « Aucune » coupe la bulle.", "When the pointer rests on the menu bar: how categories are shown. “None” turns the bubble off.")
        bubble.setAccessibilityLabel(tr("Bulle au survol", "Hover bubble"))
        put(bubble, in: bubblePage, 176, 48, 160, 26)
        section(tr("Infos, de haut en bas", "Items, from top to bottom"), in: bubblePage, 92)
        followBar.title = tr("Suivre la barre", "Follow the bar")
        followBar.bezelStyle = .rounded
        followBar.controlSize = .small
        followBar.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        followBar.toolTip = tr("Reprend l'ordre des infos dans la barre des menus", "Goes back to the order of the menu bar")
        followBar.target = self; followBar.action = #selector(followBarClicked)
        followBar.sizeToFit()
        put(followBar, in: bubblePage, sheetW - 16 - followBar.frame.width, 88, followBar.frame.width, followBar.frame.height)
        bubbleList.onToggle = { [unowned self] m, on in self.config.bubbleMetrics = on ? self.config.bubbleMetrics + [m] : self.config.bubbleMetrics.filter { $0 != m } }
        bubbleList.onCount = { [unowned self] m, n in self.config.setBubbleCount(n, m) }
        bubbleList.onReorder = { [unowned self] o in if o != self.config.bubbleOrder { self.config.bubbleOrder = o } }
        put(bubbleList, in: bubblePage, 12, 116, sheetW - 24, CGFloat(Metric.allCases.count) * BubbleList.row)
        let tip = text(tr("Glisse une ligne pour changer sa place. La case la montre dans la bulle.", "Drag a row to move it. The checkbox shows it in the bubble."), 11, .regular, .secondaryLabelColor)
        put(tip, in: bubblePage, 18, 116 + CGFloat(config.available.count) * BubbleList.row + 8, sheetW - 36, 16)

        put(general, in: page, sheetX, y, sheetW, height)
        put(text(tr("Général", "General"), 16, .semibold), in: general, 18, 14, sheetW - 36, 22)
        var top: CGFloat = 48
        let controlX: CGFloat = 176
        func setting(_ name: String, _ control: NSControl, _ action: Selector, _ w: CGFloat = 160, help: String? = nil) {
            put(text(name, 13), in: general, 18, top + 4, controlX - 24, 18)
            control.target = self; control.action = action
            control.toolTip = help
            control.setAccessibilityLabel(name)
            put(control, in: general, controlX, top, w, 26)
            top += 34
        }
        language.addItems(withTitles: Language.allCases.map(\.title))
        setting(tr("Langue", "Language"), language, #selector(languageChanged), help: tr("« Automatique » suit la langue du Mac.", "“Automatic” follows your Mac’s language."))
        look.addItems(withTitles: Look.allCases.map(\.title))
        setting(tr("Thème de l'interface", "Interface theme"), look, #selector(lookChanged), help: tr("Panneau, bulle et fenêtres. « Automatique » suit macOS. La barre des menus garde toujours le thème de macOS.", "Panel, bubble and windows. “Automatic” follows macOS. The menu bar always keeps the macOS theme."))
        rate.addItems(withTitles: [tr("1 seconde", "1 second"), tr("2 secondes", "2 seconds"), tr("5 secondes", "5 seconds")])
        setting(tr("Rafraîchissement", "Refresh"), rate, #selector(rateChanged))

        top += 10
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
        NSColorPanel.shared.showsAlpha = true
        well.target = self; well.action = #selector(wellChanged)
        well.toolTip = tr("Choisir une autre couleur", "Choose another color")
        well.setAccessibilityLabel(tr("Couleur de fond des icônes", "Icon background color"))
        put(well, in: general, controlX + 168, top + 1, 40, 24)
        setting(tr("Fond des icônes", "Icon background"), backdrop, #selector(backdropChanged))
        spacing.minValue = Double(Config.gaps.lowerBound)
        spacing.maxValue = Double(Config.gaps.upperBound)
        spacing.trackFillColor = Ember.accent(0.4)
        spacingValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        spacingValue.textColor = .secondaryLabelColor
        put(spacingValue, in: general, controlX + 170, top + 5, 60, 17)
        setting(tr("Séparation", "Spacing"), spacing, #selector(spacingChanged), help: tr("Écart entre les infos de la barre. 16 points : écart habituel de macOS. Le mode compact garde son propre écart.", "Gap between items in the bar. 16 points is the usual macOS gap. Compact mode keeps its own gap."))
        compact.onToggle = { [unowned self] on in self.config.compact = on }
        compact.toolTip = tr("Un seul fond pour toutes les infos et débits abrégés (« 12 M » pour 12 Mo/s).",
                             "A single background for all items and short speeds (“12 M” for 12 MB/s).")
        put(compact, in: general, 14, top, compact.intrinsicContentSize.width, 26)
        dividers.onToggle = { [unowned self] on in self.config.dividers = on }
        dividers.toolTip = tr("Trait fin entre les infos, en mode compact", "Thin line between items, in compact mode")
        put(dividers, in: general, controlX - 4, top, dividers.intrinsicContentSize.width, 26)
        top += 34
        separate.onToggle = { [unowned self] on in self.config.separate = on }
        separate.toolTip = tr("Une icône par info : ⌘ + glisser la déplace où tu veux dans la barre des menus, même entre les icônes d'autres apps. Prend plus de place : macOS impose au moins 16 points d'écart.",
                              "One icon per item: ⌘-drag moves it anywhere in the menu bar, even between other apps' icons. Takes more room: macOS requires a gap of at least 16 points.")
        put(separate, in: general, 14, top, separate.intrinsicContentSize.width, 26)
        top += 34
        perScreen.onToggle = { [unowned self] on in self.config.setPerScreen(on, self.display()) }
        perScreen.toolTip = tr("Contenu de la barre, libellés, graphes, séparation, mode compact et infos séparées : Braise retient ces réglages pour chaque écran, et change toute seule avec l'écran principal. Le reste est commun à tous.",
                               "Bar content, labels, graphs, spacing, compact mode and separate items: Braise remembers these settings for each display, and switches by itself with the main display. Everything else is shared.")
        put(perScreen, in: general, 14, top, perScreen.intrinsicContentSize.width, 26)
        top += 25
        screenName.font = .systemFont(ofSize: 11)
        screenName.textColor = .secondaryLabelColor
        screenName.lineBreakMode = .byTruncatingTail
        put(screenName, in: general, 41, top, sheetW - 59, 16)
        top += 23
        mainOnly.onToggle = { [unowned self] on in self.config.mainOnly = on }
        mainOnly.toolTip = tr("Quand macOS montre la barre des menus sur plusieurs écrans, Braise reste vide sur les autres. macOS y garde sa place réservée.",
                              "When macOS shows the menu bar on several displays, Braise stays blank on the others. macOS still keeps its space there.")
        put(mainOnly, in: general, 14, top, mainOnly.intrinsicContentSize.width, 26)
        top += 34

        top += 10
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
        for (w, x, name) in [(calm, controlX + 168, tr("Calme", "Calm")), (busy, controlX + 214, tr("Chargé", "Busy"))] {
            w.target = self; w.action = #selector(paletteWellChanged)
            w.toolTip = name
            w.setAccessibilityLabel(tr("Couleur des graphes : ", "Graph color: ") + name.lowercased())
            put(w, in: general, x, top + 1, 40, 24)
        }
        setting(tr("Couleur des graphes", "Graph colors"), palette, #selector(paletteChanged))

        top += 10
        login.onToggle = { [unowned self] on in self.setLogin(on) }
        put(login, in: general, 14, top, login.intrinsicContentSize.width, 26)
        y += height + 18

        page.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        window.setContentSize(page.frame.size)
        window.contentView = page
    }

    private(set) var page = SettingsPage.general
    var selection: Slot? { page.slot }
    func select(_ p: SettingsPage) {
        window.makeFirstResponder(nil)   // valide une saisie en cours
        page = p
        for r in rows { r.sheet.isHidden = r.slot != p.slot }
        bubblePage.isHidden = p != .bubble
        general.isHidden = p != .general
        for c in cells { c.isOn = c.page == p }
    }
    /// Montre la fiche d'une info ; nil = réglages généraux.
    func select(_ s: Slot?) { select(s.map(SettingsPage.item) ?? .general) }
    private func move(_ step: Int) {
        guard let i = cells.firstIndex(where: { $0.page == page }), cells.indices.contains(i + step) else { return }
        select(cells[i + step].page)
        window.makeFirstResponder(cells[i + step])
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

    /// Son libellé ou sa valeur sont dans la barre, sous son nom ou dans l'info automatique.
    private func inBar(_ m: Metric) -> Bool {
        config.bar.contains { s in (s == .metric(m) || s == .auto && AutoPicker.watched.contains(m)) && !config.parts(s).isDisjoint(with: [.label, .value]) }
    }

    /// Recopie la configuration dans les contrôles.
    func sync() {
        let bar = config.bar, panel = config.panel
        for r in rows {
            let on = bar.contains(r.slot)
            r.bar.state = on ? .on : .off
            r.bar.isEnabled = config.has(r.slot) && !(on && bar.count == 1)   // au moins une icône
            r.bar.toolTip = on && bar.count == 1 ? tr("Il faut garder au moins une icône", "At least one icon must stay") : nil
            if let p = r.panel { p.state = r.slot.metric.map(panel.contains) == true ? .on : .off }
            if let a = r.alert, let m = r.slot.metric {
                a.state = config.alerts.contains(m) ? .on : .off
                let tile = panel.contains(m)
                a.isEnabled = config.has(r.slot) && (inBar(m) || tile)
                if let u = r.rule {
                    u.side.selectItem(at: config.alertAbove(m) ? 1 : 0)
                    if u.level.currentEditor() == nil { u.level.stringValue = m.alert.text(config.alertLevel(m)) }
                    u.step.doubleValue = config.alertLevel(m)
                    let live = a.isEnabled && a.state == .on
                    if u.delay.currentEditor() == nil { u.delay.stringValue = "\(config.alertDelay(m)) s" }
                    u.delayStep.integerValue = config.alertDelay(m)
                    u.pace.selectItem(at: Pace.allCases.firstIndex(of: config.alertPace(m)) ?? 1)
                    u.inPanel.state = config.alertInPanel(m) ? .on : .off
                    for c in [u.side, u.level, u.step, u.delay, u.delayStep, u.pace] as [NSControl] { c.isEnabled = live }
                    u.inPanel.isEnabled = live && tile
                    for t in [u.level, u.delay] + u.labels { t.textColor = live ? .labelColor : .tertiaryLabelColor }
                }
            }
            let parts = config.parts(r.slot), symbol = config.icon(r.slot, r.slot.metric ?? .cpu)
            r.icon.selectItem(at: r.slot == .auto ? (symbol == nil ? 0 : 1) : (r.slot.metric?.icons.firstIndex { $0.symbol == symbol }.map { $0 + 1 } ?? 0))
            r.icon.isEnabled = on && parts.contains(.label)
            r.graphWidth.selectItem(at: [4, 8, 12].firstIndex(of: config.columns(r.slot)) ?? 1)
            r.density.selectItem(at: config.density(r.slot).rawValue)
            r.graphWidth.isEnabled = on && parts.contains(.columns)
            r.density.isEnabled = r.graphWidth.isEnabled || r.slot.metric.map { panel.contains($0) && ![.disk, .battery, .wifi, .backup].contains($0) } == true   // la tuile suit aussi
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
        language.selectItem(at: Language.allCases.firstIndex(of: config.language) ?? 0)
        look.selectItem(at: Look.allCases.firstIndex(of: config.look) ?? 0)
        link.selectItem(at: LinkMode.allCases.firstIndex(of: config.link) ?? 0)
        let key = config.palette ?? Ember.themes[0].name, p = Ember.palette(key)
        palette.selectItem(at: Ember.themes.firstIndex { $0.name == key } ?? Ember.themes.count)
        for (w, c) in [(calm, p[0]), (busy, p[2])] where Ember.hex(w.color) != Ember.hex(c) { w.color = c }
        spacing.minValue = Double(config.spacings.lowerBound)
        if Int(spacing.doubleValue.rounded()) != config.spacing { spacing.doubleValue = Double(config.spacing) }
        spacingValue.stringValue = "\(config.spacing) pt"
        compact.state = config.compact ? .on : .off
        bubble.selectItem(at: BubbleStyle.allCases.firstIndex(of: config.bubble) ?? 0)
        bubbleList.show(config.bubbleOrder, on: config.bubbleMetrics, apps: config.bubbleCount, active: config.bubble != .off)
        followBar.isEnabled = config.bubbleSorted && config.bubble != .off
        dividers.state = config.dividers ? .on : .off
        dividers.isEnabled = config.compact && config.grouped
        separate.state = config.separate ? .on : .off
        mainOnly.state = config.mainOnly ? .on : .off
        perScreen.state = config.perScreen ? .on : .off
        let screen = display()?.name ?? "–"
        screenName.stringValue = config.perScreen ? tr("Réglages de la barre pour : ", "Bar settings for: ") + screen : tr("Écran principal : ", "Main display: ") + screen
        preview.movable = !config.separate
        preview.toolTip = config.separate ? tr("⌘ + glisser une info dans la barre des menus pour la déplacer", "⌘-drag an item in the menu bar to move it")
            : tr("Glisse une valeur pour changer sa place dans la barre", "Drag a value to change its place in the bar")
        if let h = config.background {
            backdrop.selectItem(at: (Ember.backgrounds.firstIndex { $0.hex == h } ?? Ember.backgrounds.count) + 1)
            if Ember.hex(well.color) != h, let c = Ember.color(hex: h) { well.color = c }
        } else {
            backdrop.selectItem(at: 0)
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func update(readings: [Metric: Reading], history: [Metric: [Double]], split: [Ember.Split], auto: Metric, bar: [Slot], images: [NSImage], pictures: [Slot: NSImage]) {
        for c in cells { if let s = c.page.slot { c.show(pictures[s], shown: config.bar.contains(s)) } }
        for r in rows where config.has(r.slot) {
            let m = r.slot.metric ?? auto
            r.live.history = history[m] ?? []
            r.live.inverted = m.lowIsHot
            r.live.density = config.density(r.slot)
            r.live.split = m == .band ? split : nil
            r.live.needsDisplay = true
            let shown = r.slot == .auto ? m.title : readings[m]?.display(m) ?? "–"
            guard m == .band else { r.value.stringValue = shown; continue }
            let line = NSMutableAttributedString()
            for l in shown.components(separatedBy: "\n") {
                if line.length > 0 { line.append(styled("  ", 14)) }
                line.append(styled(l, 14, .medium, Ember.lineColor(l) ?? .secondaryLabelColor))
            }
            line.addAttribute(.paragraphStyle, value: { let p = NSMutableParagraphStyle(); p.alignment = .right; return p }(),
                              range: NSRange(location: 0, length: line.length))
            r.value.attributedStringValue = line
        }
        preview.show(bar, images, gap: CGFloat(config.spacing), shared: config.compact && config.grouped, dividers: config.dividers, backdrop: config.background.flatMap(Ember.color(hex:)))
        let room = NSScreen.screens.first.map { $0.auxiliaryTopRightArea?.width ?? $0.frame.width / 2 } ?? 700
        let wide = preview.total > room * 0.6
        hint.stringValue = (config.perScreen ? (display()?.name).map { $0 + " · " } ?? "" : "") + tr("Place occupée dans la barre : \(Int(preview.total)) points.", "Space used in the menu bar: \(Int(preview.total)) points.")
            + (config.separate ? (wide ? tr(" macOS risque de masquer des icônes.", " macOS may hide some icons.") : "")
                + tr(" Pour déplacer une info : ⌘ + glisser dans la barre des menus.", " To move an item, ⌘-drag it in the menu bar.")
                : !wide ? (config.bar.count > 1 ? tr(" Glisse les valeurs ci-dessus pour changer leur ordre.", " Drag the values above to reorder them.") : "") : config.grouped ? tr(" macOS risque de masquer toute l'icône groupée, faute de place.", " macOS may hide the whole grouped icon for lack of room.")
                : tr(" macOS risque de masquer des icônes, faute de place.", " macOS may hide some icons for lack of room."))
        hint.textColor = wide ? Ember.accent(0.6) : .secondaryLabelColor
    }

    @objc private func rateChanged() { config.interval = [1.0, 2.0, 5.0][rate.indexOfSelectedItem] }
    @objc private func languageChanged() { config.language = Language.allCases[language.indexOfSelectedItem] }
    @objc private func lookChanged() { config.look = Look.allCases[look.indexOfSelectedItem] }
    func chooseLook(_ l: Look) { look.selectItem(withTitle: l.title); look.sendAction(look.action, to: look.target) }
    @objc private func followBarClicked() { config.followBar() }
    /// Pour l'autotest : choisit dans la vraie liste.
    func chooseBubbleCount(_ m: Metric, _ n: Int) {
        select(.bubble)
        guard let p = bubbleList.count(m) else { return }
        p.selectItem(at: n - Config.bubbleApps.lowerBound); p.sendAction(p.action, to: p.target)
    }
    func bubbleFollowsBar() { select(.bubble); followBar.performClick(nil) }
    @objc private func bubbleChanged() { config.bubble = BubbleStyle.allCases[bubble.indexOfSelectedItem] }
    func chooseBubble(_ b: BubbleStyle) { bubble.selectItem(withTitle: b.title); bubble.sendAction(bubble.action, to: bubble.target) }
    func toggleDividers() { select(nil); dividers.performClick(nil) }
    func toggleMainOnly() { select(nil); mainOnly.performClick(nil) }
    func togglePerScreen() { select(nil); perScreen.performClick(nil) }
    func toggleSeparate() { select(nil); separate.performClick(nil) }
    func toggleCompact() { select(nil); compact.performClick(nil) }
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
    @objc private func widthChanged(_ p: NSPopUpButton) {
        if let s = p.identifier.flatMap({ Slot(key: $0.rawValue) }) { config.setColumns([4, 8, 12][p.indexOfSelectedItem], s) }
    }
    @objc private func densityChanged(_ p: NSPopUpButton) {
        if let s = p.identifier.flatMap({ Slot(key: $0.rawValue) }) { config.setDensity(Density(rawValue: p.indexOfSelectedItem) ?? .normal, s) }
    }
    func chooseDensity(_ s: Slot, _ d: Density) {
        guard let p = open(s)?.density else { return }
        p.selectItem(at: d.rawValue); p.sendAction(p.action, to: p.target)
    }
    @objc private func backdropChanged() {
        let i = backdrop.indexOfSelectedItem - 1
        if i < 0 { config.background = nil }
        else if i < Ember.backgrounds.count { config.background = Ember.backgrounds[i].hex }
        else { well.activate(true); wellChanged() }   // ouvre le nuancier de macOS
    }
    @objc private func spacingChanged() {
        let v = Int(spacing.doubleValue.rounded())
        if v != config.spacing { config.spacing = v }
    }
    /// Ligne d'où vient un contrôle d'alerte.
    private func alertRow(_ c: NSControl) -> (Metric, AlertRule)? {
        rows.lazy.compactMap { r in r.rule.flatMap { a in r.slot.metric.map { ($0, a) } } }.first { $0.1.owns(c) }
    }
    @objc private func alertSideChanged(_ c: NSPopUpButton) {
        guard let (m, a) = alertRow(c) else { return }
        config.setAlertAbove(a.side.indexOfSelectedItem == 1, m)
    }
    @objc private func alertStepped(_ c: NSStepper) {
        guard let (m, a) = alertRow(c) else { return }
        a.level.abortEditing()
        config.setAlertLevel(c.doubleValue, m)
    }
    @objc private func alertTyped(_ c: NSTextField) {
        guard let (m, _) = alertRow(c) else { return }
        let v = m.alert.parse(c.stringValue) ?? config.alertLevel(m)   // une saisie invalide est ignorée
        c.stringValue = m.alert.text(v)
        if v != config.alertLevel(m) { config.setAlertLevel(v, m) }
    }
    @objc private func paceChanged(_ c: NSPopUpButton) {
        if let (m, _) = alertRow(c) { config.setAlertPace(Pace.allCases[c.indexOfSelectedItem], m) }
    }
    @objc private func delayStepped(_ c: NSStepper) {
        guard let (m, a) = alertRow(c) else { return }
        a.delay.abortEditing()
        config.setAlertDelay(c.integerValue, m)
    }
    @objc private func delayTyped(_ c: NSTextField) {
        guard let (m, _) = alertRow(c) else { return }
        // « 30 », « 30 s » ou « 2 min » ; une saisie invalide est ignorée.
        let t = c.stringValue.trimmingCharacters(in: .whitespaces).lowercased(), digits = t.prefix { $0.isASCII && $0.isNumber }
        let minutes = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).hasPrefix("m")
        let v = Int(digits).map { min(Config.alertDelays.upperBound, min($0, 100_000) * (minutes ? 60 : 1)) } ?? config.alertDelay(m)
        c.stringValue = "\(v) s"
        if v != config.alertDelay(m) { config.setAlertDelay(v, m) }
    }
    /// Pour l'autotest : règle le sens et saisit le seuil dans les vrais contrôles.
    func setAlert(_ m: Metric, above: Bool, _ typed: String) {
        guard let a = open(.metric(m))?.rule else { return }
        a.side.selectItem(at: above ? 1 : 0); a.side.sendAction(a.side.action, to: a.side.target)
        a.level.stringValue = typed; a.level.sendAction(a.level.action, to: a.level.target)
    }
    func alertText(_ m: Metric) -> String? { rows.first { $0.slot == .metric(m) }?.rule?.level.stringValue }
    func choosePace(_ m: Metric, _ p: Pace) {
        guard let c = open(.metric(m))?.rule?.pace else { return }
        c.selectItem(withTitle: p.title); c.sendAction(c.action, to: c.target)
    }
    func setDelay(_ m: Metric, _ typed: String) {
        guard let c = open(.metric(m))?.rule?.delay else { return }
        c.stringValue = typed; c.sendAction(c.action, to: c.target)
    }
    func toggleAlertInPanel(_ m: Metric) { open(.metric(m))?.rule?.inPanel.performClick(nil) }
    @discardableResult
    func toggleAlert(_ m: Metric) -> Bool {
        guard let a = open(.metric(m))?.alert else { return false }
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
            a.window.appearance = config.look.appearance
            a.messageText = on ? tr("macOS refuse l'ouverture au démarrage", "macOS refused to open Braise at login") : tr("macOS refuse de retirer l'ouverture au démarrage", "macOS refused to stop opening Braise at login")
            a.informativeText = tr("Une autre copie de Braise est peut-être déjà inscrite. Retire « Braise » de la liste des éléments d'ouverture, puis réessaie.\n\n(\(error.localizedDescription))", "Another copy of Braise may already be registered. Remove “Braise” from the login items list, then try again.\n\n(\(error.localizedDescription))")
            a.addButton(withTitle: tr("Ouvrir la liste", "Open the list"))
            a.addButton(withTitle: tr("Annuler", "Cancel"))
            if a.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
        sync()
    }
    /// Pour l'autotest : ouvre la fiche en cliquant dans la liste, puis actionne la vraie case.
    private func open(_ s: Slot) -> Row? {
        cells.first { $0.page == .item(s) }?.performClick(nil)
        return rows.first { $0.slot == s && !$0.sheet.isHidden }
    }
    func cell(_ s: Slot) -> ItemCell? { cells.first { $0.page == .item(s) } }
    var openSheets: Int { rows.filter { !$0.sheet.isHidden }.count + [general, bubblePage].filter { !$0.isHidden }.count }
    func toggle(_ s: Slot) { open(s)?.bar.performClick(nil) }
    func togglePart(_ s: Slot, _ p: Parts) { open(s)?.parts.first { $0.0 == p }?.1.performClick(nil) }
    @discardableResult
    func toggleBubble(_ m: Metric) -> Bool {
        cells.first { $0.page == .bubble }?.performClick(nil)
        guard page == .bubble, let b = bubbleList.check(m) else { return false }
        b.performClick(nil)
        return true
    }
    func togglePanel(_ m: Metric) { open(.metric(m))?.panel?.performClick(nil) }
}
