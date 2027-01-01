import AppKit

/// Page « Bulle » des réglages : une ligne par info, dans l'ordre de la bulle. La case l'y met, la ligne se glisse pour changer sa place.
final class BubbleList: NSView {
    static let row: CGFloat = 32
    private(set) var order: [Metric] = []
    private var checks: [Metric: EmberCheck] = [:], counts: [Metric: NSPopUpButton] = [:]
    private var held: (metric: Metric, grab: CGFloat, y: CGFloat)?   // ligne tenue, point de prise, pointeur
    var onReorder: (([Metric]) -> Void)?
    var onToggle: ((Metric, Bool) -> Void)?
    var onCount: ((Metric, Int) -> Void)?
    /// Faux quand la bulle est coupée.
    var active = true { didSet { if active != oldValue { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ new: [Metric], on: [Metric], apps: (Metric) -> Int, active: Bool) {
        self.active = active
        for m in new where checks[m] == nil {
            let c = EmberCheck(m.title, caption: "")
            c.onToggle = { [unowned self] on in self.onToggle?(m, on) }
            // Sans souris : VoiceOver propose ces deux actions sur la case.
            c.setAccessibilityCustomActions([(tr("Monter", "Move up"), -1), (tr("Descendre", "Move down"), 1)].map { name, step in
                NSAccessibilityCustomAction(name: name) { [weak self] in self?.shift(m, step) ?? false }
            })
            addSubview(c)
            checks[m] = c
            guard m.hasApps else { continue }
            let p = NSPopUpButton()
            p.controlSize = .small
            p.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            p.addItems(withTitles: Config.bubbleApps.map { $0 == 1 ? tr("1 appli", "1 app") : tr("\($0) applis", "\($0) apps") })
            p.target = self; p.action = #selector(counted(_:))
            p.toolTip = tr("Nombre d'applis à montrer, les plus gourmandes d'abord", "How many apps to show, heaviest first")
            p.setAccessibilityLabel(m.title + tr(" : nombre d'applis dans la bulle", ": number of apps in the bubble"))
            addSubview(p)
            counts[m] = p
        }
        for (m, p) in counts {
            p.isHidden = !new.contains(m)
            p.isEnabled = active && on.contains(m)
            p.selectItem(at: apps(m) - Config.bubbleApps.lowerBound)
        }
        for (m, c) in checks {
            c.isHidden = !new.contains(m)
            c.state = on.contains(m) ? .on : .off
            c.isEnabled = active
        }
        // Pendant un déplacement, l'ordre reste celui de la souris.
        if held == nil || Set(order) != Set(new) { order = new; held = nil }
        place()
    }
    @objc private func counted(_ p: NSPopUpButton) {
        if let m = counts.first(where: { $0.value === p })?.key { onCount?(m, p.indexOfSelectedItem + Config.bubbleApps.lowerBound) }
    }
    func check(_ m: Metric) -> EmberCheck? { checks[m] }
    func count(_ m: Metric) -> NSPopUpButton? { counts[m] }
    func frame(of m: Metric) -> NSRect? { order.firstIndex(of: m).map { NSRect(x: 0, y: CGFloat($0) * Self.row, width: bounds.width, height: Self.row) } }
    /// Haut de la ligne, telle qu'elle est dessinée.
    private func top(_ m: Metric) -> CGFloat {
        if let h = held, h.metric == m { return min(max(0, h.y - h.grab), CGFloat(order.count - 1) * Self.row) }
        return frame(of: m)?.minY ?? 0
    }
    private func place() {
        for (m, c) in checks { c.frame = NSRect(x: 4, y: top(m) + 3, width: 26, height: 26) }
        for (m, p) in counts { p.frame = NSRect(x: bounds.width - 34 - 86, y: top(m) + 5, width: 86, height: 22) }
        needsDisplay = true
    }
    private func shift(_ m: Metric, _ step: Int) -> Bool {
        guard active, let i = order.firstIndex(of: m), order.indices.contains(i + step) else { return false }
        order.swapAt(i, i + step)
        place()
        onReorder?(order)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        for m in order where m != held?.metric { line(m) }
        guard let h = held, let slot = frame(of: h.metric) else { return }
        // Emplacement où la ligne se posera, puis la ligne tenue par-dessus.
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: slot.insetBy(dx: 0, dy: 1), xRadius: 8, yRadius: 8).fill()
        Ember.accent(0.4).withAlphaComponent(0.30).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: top(h.metric) + 1, width: bounds.width, height: Self.row - 2), xRadius: 8, yRadius: 8).fill()
        line(h.metric)
    }
    private func line(_ m: Metric) {
        let y = top(m), mid = y + Self.row / 2, on = active && checks[m]?.state == .on, ink: NSColor = on ? .labelColor : .secondaryLabelColor
        if let s = NSImage(systemSymbolName: m.icons[0].symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [ink]))) {
            let k = min(1, 18 / s.size.width), w = s.size.width * k, h = s.size.height * k
            s.draw(in: NSRect(x: 34 + (18 - w) / 2, y: mid - h / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let name = styled(m.title, 13, on ? .medium : .regular, ink), nameW = ceil(name.size().width)
        name.draw(at: NSPoint(x: 60, y: mid - name.size().height / 2))
        if !m.hasApps {   // les autres ont leur liste à cette place
            let note = styled(m.bubbleHint, 11, .regular, on ? .secondaryLabelColor : .tertiaryLabelColor), w = min(ceil(note.size().width), bounds.width - 60 - nameW - 48)
            note.draw(in: NSRect(x: bounds.width - 34 - w, y: mid - note.size().height / 2, width: w + 1, height: note.size().height))
        }
        // Poignée.
        NSColor.labelColor.withAlphaComponent(active ? 0.35 : 0.12).setStroke()
        let grip = NSBezierPath()
        for d: CGFloat in [-4, 0, 4] { grip.move(to: NSPoint(x: bounds.width - 22, y: mid + d)); grip.line(to: NSPoint(x: bounds.width - 10, y: mid + d)) }
        grip.lineWidth = 1.5
        grip.lineCapStyle = .round
        grip.stroke()
    }

    override func resetCursorRects() {
        guard active, order.count > 1 else { return }
        addCursorRect(NSRect(x: 32, y: 0, width: bounds.width - 32, height: CGFloat(order.count) * Self.row), cursor: .openHand)
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(nil)
        let y = convert(e.locationInWindow, from: nil).y, i = Int(floor(y / Self.row))
        guard active, order.count > 1, order.indices.contains(i) else { return }
        held = (order[i], y - CGFloat(i) * Self.row, y)
        // Les contrôles de la ligne tenue passent devant les autres.
        for v in [checks[order[i]], counts[order[i]]] as [NSView?] { if let v { addSubview(v) } }
        NSCursor.closedHand.push()
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard var h = held, let from = order.firstIndex(of: h.metric) else { return }
        h.y = convert(e.locationInWindow, from: nil).y
        held = h
        let to = min(order.count - 1, max(0, Int(((h.y - h.grab) / Self.row).rounded())))
        if to != from { order.insert(order.remove(at: from), at: to) }
        place()
    }
    override func mouseUp(with e: NSEvent) {
        guard held != nil else { return }
        held = nil
        NSCursor.pop()
        place()
        onReorder?(order)
    }
}
