import AppKit

enum Ember {
    typealias Palette = [NSColor]   // calme, soutenu, chargé
    static let themes: [(name: String, hex: [String])] = [
        ("Braise", ["FAB83DFF", "F57329FF", "DB263DFF"]),
        ("Océan", ["5CD6E0FF", "2E9BE6FF", "5B6CF5FF"]),
        ("Forêt", ["B8D94AFF", "4DB85CFF", "1FA08CFF"]),
        ("Aurore", ["F58AB8FF", "B65CE0FF", "8A5CF0FF"]),
        ("Cerise", ["F9A8A8FF", "EF5B7BFF", "B81D5BFF"])]
    private static let english = ["Braise": "Ember", "Océan": "Ocean", "Forêt": "Forest", "Aurore": "Aurora", "Cerise": "Cherry",
                                  "Prune": "Plum", "Nuit": "Night", "Ardoise": "Slate", "Sable": "Sand", "Blanc": "White"]
    /// Nom affiché d'un thème ou d'un fond ; le nom français sert de clé dans les réglages.
    static func title(_ name: String) -> String { tr(name, english[name] ?? name) }
    static let ember = themes[0].hex.compactMap(color(hex:))
    /// Couleurs des graphes ; l'interface (cases, curseur) garde celles de Braise.
    static var palette = ember

    /// Mélange en sRVB : `blended` passe par un autre espace et décale les couleurs vives.
    private static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return a }
        let f = { (x: CGFloat, y: CGFloat) in x + (y - x) * t }
        return NSColor(srgbRed: f(a.redComponent, b.redComponent), green: f(a.greenComponent, b.greenComponent),
                       blue: f(a.blueComponent, b.blueComponent), alpha: f(a.alphaComponent, b.alphaComponent))
    }
    static func palette(_ key: String?) -> Palette {
        guard let key else { return ember }
        if let t = themes.first(where: { $0.name == key }) { return t.hex.compactMap(color(hex:)) }
        let ends = key.split(separator: "-").compactMap { color(hex: String($0)) }
        return ends.count == 2 ? [ends[0], mix(ends[0], ends[1], 0.5), ends[1]] : ember
    }
    static func color(_ v: Double, in p: Palette? = nil) -> NSColor {
        let p = p ?? palette, v = min(1, max(0, v)) * 2
        let i = v < 1 ? 0 : 1
        return mix(p[i], p[i + 1], CGFloat(v - Double(i)))
    }
    static func accent(_ v: Double) -> NSColor { color(v, in: ember) }

    private static func luminance(_ c: NSColor) -> CGFloat {
        let f = { (x: CGFloat) -> CGFloat in x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
    }
    static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let (x, y) = (luminance(a.usingColorSpace(.sRGB)!), luminance(b.usingColorSpace(.sRGB)!))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    // Les fonds les moins favorables parmi ceux proposés : Sable en clair, Ardoise en sombre.
    static let paper = color(hex: "F3E3C8FF")!, slate = color(hex: "3A414DFF")!

    /// Couleur du thème pour un texte : foncée ou éclaircie juste ce qu'il faut pour rester lisible.
    static func ink(_ level: Double) -> NSColor {
        let base = color(level)
        func readable(on ground: NSColor, toward end: NSColor) -> NSColor {
            var t: CGFloat = 0
            while t < 1, contrast(mix(base, end, t), ground) < 4 { t += 0.05 }
            return mix(base, end, min(1, t))
        }
        return adaptive(readable(on: paper, toward: .black), readable(on: slate, toward: .white))
    }
    /// Une couleur par ligne de valeur ; vide tant qu'il n'y a pas de mesure.
    static func inks(_ m: Metric, _ history: [Double], _ split: [Split]) -> [NSColor] {
        if m == .band { return split.last.map { [ink($0.down), ink($0.up)] } ?? [] }
        return history.last.map { [ink(m.lowIsHot ? 1 - $0 : $0)] } ?? []
    }
    /// Texte d'une valeur. Les flèches de la bande passante gardent leur couleur : elles disent le sens.
    static func number(_ line: String, _ font: NSFont, _ ink: NSColor?) -> NSAttributedString {
        let arrow = lineColor(line)
        let s = NSMutableAttributedString(string: line, attributes: [.font: font, .foregroundColor: arrow ?? .labelColor])
        if let ink {
            let from = arrow == nil ? 0 : 1
            s.addAttribute(.foregroundColor, value: ink, range: NSRange(location: from, length: s.length - from))
        }
        return s
    }

    static func dotColor(_ q: Quality) -> NSColor {
        switch q {
        case .unknown: return .systemGray
        case .good: return adaptive(NSColor(srgbRed: 0.10, green: 0.62, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.27, green: 0.85, blue: 0.42, alpha: 1))
        case .fair: return adaptive(NSColor(srgbRed: 0.85, green: 0.62, blue: 0.00, alpha: 1), NSColor(srgbRed: 1.00, green: 0.84, blue: 0.20, alpha: 1))
        case .poor: return adaptive(NSColor(srgbRed: 0.82, green: 0.10, blue: 0.14, alpha: 1), NSColor(srgbRed: 1.00, green: 0.30, blue: 0.30, alpha: 1))
        }
    }
    static func dot(_ q: Quality, at c: NSPoint, size: CGFloat = 7) {
        dotColor(q).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)).fill()
    }

    private static func adaptive(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
    /// Bleu et orange : distincts aussi pour les daltoniens, et lisibles sur fond clair ou sombre.
    static let down = adaptive(NSColor(srgbRed: 0.00, green: 0.40, blue: 0.85, alpha: 1), NSColor(srgbRed: 0.35, green: 0.76, blue: 1.00, alpha: 1))
    static let up = adaptive(NSColor(srgbRed: 0.78, green: 0.32, blue: 0.00, alpha: 1), NSColor(srgbRed: 1.00, green: 0.62, blue: 0.22, alpha: 1))

    static func lineColor(_ line: String) -> NSColor? { line.hasPrefix("↓") ? down : line.hasPrefix("↑") ? up : nil }

    typealias Split = (down: Double, up: Double)
    /// Descendant au-dessus de la ligne médiane, montant en dessous.
    static func splitColumns(_ values: [Split], count: Int, in r: NSRect, gap: CGFloat = 2) {
        let w = (r.width - gap * CGFloat(count - 1)) / CGFloat(count), half = (r.height - 1) / 2
        let shown = Array(repeating: Split(0, 0), count: max(0, count - values.count)) + values.suffix(count)
        for (i, v) in shown.enumerated() {
            let x = r.minX + CGFloat(i) * (w + gap)
            for (level, color, isDown) in [(v.down, down, true), (v.up, up, false)] {
                let h = max(min(w, half) * 0.6, 1.2, half * CGFloat(level))
                let c = NSRect(x: x, y: isDown ? r.midY + 0.5 : r.midY - 0.5 - h, width: w, height: h)
                color.withAlphaComponent(level < 0.03 ? 0.4 : 1).setFill()
                let k = min(w, h) / 2
                NSBezierPath(roundedRect: c, xRadius: k, yRadius: k).fill()
            }
        }
    }

    /// Barre de remplissage (stockage), aux couleurs du thème, avec ses valeurs écrites dedans.
    static func gauge(_ v: Double, in r: NSRect, _ texts: [(text: String, align: NSTextAlignment)], size: CGFloat) {
        let k = r.height / 2, v = min(1, max(0, v))
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: r, xRadius: k, yRadius: k).fill()
        let full = NSRect(x: r.minX, y: r.minY, width: max(r.height, r.width * CGFloat(v)), height: r.height)
        let fill = NSBezierPath(roundedRect: full, xRadius: k, yRadius: k)
        NSGradient(starting: color(0), ending: color(v))?.draw(in: fill, angle: 0)
        // Noir ou blanc sur la partie remplie, selon ce qui se lit le mieux sur tout le dégradé.
        let worst = { (c: NSColor) in min(contrast(c, color(0)), contrast(c, color(v / 2)), contrast(c, color(v))) }
        let over: NSColor = worst(.black) >= worst(.white) ? .black : .white
        func write(_ c: NSColor) {
            for (t, align) in texts {
                let s = styled(t, size, .semibold, c), w = s.size()
                let x = align == .left ? r.minX + k * 0.8 : align == .right ? r.maxX - k * 0.8 - w.width : r.midX - w.width / 2
                s.draw(at: NSPoint(x: x, y: r.midY - w.height / 2))
            }
        }
        // Un texte à cheval sur la limite change de couleur à cet endroit.
        for (path, c) in [(fill, over), ({ let p = NSBezierPath(rect: r); p.append(fill); p.windingRule = .evenOdd; return p }(), NSColor.labelColor)] {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            write(c)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Une batterie, remplie selon la charge : plus elle est vide, plus la couleur est vive. Éclair si elle se recharge.
    static func battery(_ v: Double, charging: Bool, _ label: String, in r: NSRect) {
        let v = min(1, max(0, v)), tint = color(1 - v)
        let shell = NSRect(x: r.minX, y: r.minY, width: r.width - 6, height: r.height).insetBy(dx: 0.75, dy: 0.75)
        let outline = NSBezierPath(roundedRect: shell, xRadius: 8, yRadius: 8)
        outline.lineWidth = 1.5
        NSColor.labelColor.withAlphaComponent(0.45).set()
        outline.stroke()
        NSBezierPath(roundedRect: NSRect(x: r.maxX - 4, y: r.midY - 5, width: 3.5, height: 10), xRadius: 1.75, yRadius: 1.75).fill()
        let room = shell.insetBy(dx: 2.75, dy: 2.75), inside = NSBezierPath(roundedRect: room, xRadius: 5.5, yRadius: 5.5)
        // Coupé net à droite : la limite indique la charge exacte.
        let level = NSRect(x: room.minX, y: room.minY, width: room.width * CGFloat(v), height: room.height)
        let text = NSMutableAttributedString(attributedString: styled(label, 13, .semibold))
        let bolt = charging ? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) : nil
        let boltW = bolt.map { $0.size.width + 4 } ?? 0, size = text.size(), x = room.midX - (size.width + boltW) / 2
        func write(_ c: NSColor) {
            if let b = bolt?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [c]))) {
                b.draw(in: NSRect(x: x, y: room.midY - b.size.height / 2, width: b.size.width, height: b.size.height))
            }
            text.addAttribute(.foregroundColor, value: c, range: NSRange(location: 0, length: text.length))
            text.draw(at: NSPoint(x: x + boltW, y: room.midY - size.height / 2))
        }
        let rest = NSRect(x: level.maxX, y: room.minY, width: room.maxX - level.maxX, height: room.height)
        for (part, filled) in [(level, true), (rest, false)] {
            NSGraphicsContext.saveGraphicsState()
            inside.addClip()
            NSBezierPath(rect: part).addClip()
            if filled { tint.setFill(); part.fill() }
            write(!filled ? .labelColor : contrast(.black, tint) >= contrast(.white, tint) ? .black : .white)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Colonnes arrondies, la plus récente à droite.
    static func columns(_ values: [Double], count: Int, in r: NSRect, gap: CGFloat = 2, inverted: Bool = false) {
        let w = (r.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let shown = Array(repeating: -1, count: max(0, count - values.count)) + values.suffix(count)
        for (i, v) in shown.enumerated() {
            let h = max(w, 2, r.height * CGFloat(v))   // 2 : une colonne très fine reste visible au repos
            let c = NSRect(x: r.minX + CGFloat(i) * (w + gap), y: r.minY, width: w, height: h)
            let idle = v < (inverted ? 0 : 0.03)
            (idle ? NSColor.labelColor.withAlphaComponent(0.25) : color(inverted ? 1 - v : v)).setFill()
            NSBezierPath(roundedRect: c, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }

    /// Dessine un texte dans une largeur réservée ; une valeur hors norme est réduite au lieu d'élargir la barre.
    private static func fit(_ s: NSAttributedString, width: CGFloat, x: (CGFloat) -> CGFloat, y: (CGFloat) -> CGFloat) {
        var text = s
        if s.size().width > width, let f = s.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
            let small = NSMutableAttributedString(attributedString: s)
            small.addAttribute(.font, value: f.withSize(f.pointSize * width / s.size().width), range: NSRange(location: 0, length: s.length))
            text = small
        }
        let size = text.size()
        text.draw(at: NSPoint(x: x(size.width), y: y(size.height)))
    }

    /// Ondes Wi-Fi : un point et trois arcs, allumés selon la réception ; barrées si non connecté.
    static func waves(_ level: Double?, in r: NSRect, color: NSColor) {
        let k = r.height / 12.2, c = NSPoint(x: r.midX, y: r.minY + 1.4 * k)
        let lit = level.flatMap(SystemSampler.arcs), dim = color.withAlphaComponent(0.28)
        (lit == nil ? dim : color).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 1.4 * k, y: c.y - 1.4 * k, width: 2.8 * k, height: 2.8 * k)).fill()
        for i in 1...3 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: (0.9 + 3 * CGFloat(i)) * k, startAngle: 45, endAngle: 135)
            arc.lineWidth = 1.7 * k
            (i <= lit ?? 0 ? color : dim).setStroke()
            arc.stroke()
        }
        if level != nil, lit == nil {
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: r.midX - 5 * k, y: r.minY + 0.8 * k))
            bar.line(to: NSPoint(x: r.midX + 5 * k, y: r.maxY - 0.8 * k))
            bar.lineWidth = 1.5 * k
            bar.lineCapStyle = .round
            color.setStroke()
            bar.stroke()
        }
    }

    /// Libellé d'une mesure, en texte ou en icône : sa taille, et de quoi le dessiner depuis son coin bas gauche.
    private static func badge(_ m: Metric, icon: String?, font: NSFont, height: CGFloat, level: Double?, ink: NSColor?, color: NSColor = .labelColor) -> (size: NSSize, draw: (NSPoint) -> Void) {
        if icon == "wifi" {
            let size = NSSize(width: ceil(height * 1.34), height: height)
            return (size, { waves(level, in: NSRect(origin: $0, size: size), color: ink ?? .labelColor) })
        }
        if let icon, let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: height, weight: .semibold)) {
            // Même hauteur pour tous, sauf les symboles très larges, limités en largeur.
            let k = min(height / symbol.size.height, height * 1.5 / symbol.size.width)
            let size = NSSize(width: symbol.size.width * k, height: symbol.size.height * k)
            return (NSSize(width: ceil(size.width), height: height), { p in
                let r = NSRect(x: p.x, y: p.y + (height - size.height) / 2, width: size.width, height: size.height)
                guard let c = NSGraphicsContext.current?.cgContext else { return }
                c.beginTransparencyLayer(auxiliaryInfo: nil)   // la teinte ne touche que le symbole, pas le fond
                symbol.draw(in: r)
                color.setFill()
                r.insetBy(dx: -1, dy: -1).fill(using: .sourceAtop)
                c.endTransparencyLayer()
            })
        }
        let text = NSAttributedString(string: m.short, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        return (text.size(), { text.draw(at: $0) })
    }

    /// Batterie en charge : une pile verte avec un éclair, à la place du libellé choisi.
    private static func chargeBadge(height: CGFloat) -> (size: NSSize, draw: (NSPoint) -> Void) {
        badge(.battery, icon: "battery.100.bolt", font: .systemFont(ofSize: 9), height: height, level: nil, ink: nil, color: .systemGreen)
    }

    /// Clignotement : éteint, la place reste réservée.
    static func faded(_ on: Bool, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        if on { NSGraphicsContext.current?.cgContext.setAlpha(0) }
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// La largeur ne dépend que des réglages, jamais de la valeur : la barre des menus ne bouge pas.
    /// `minWidth` : place commune à toutes les mesures que le mode Automatique peut montrer.
    static func statusImage(_ m: Metric, history: [Double], value: String, minWidth: CGFloat = 0, split: [Split] = [], parts: Parts = .all, count: Int = 8,
                            density: Density = .normal, link: Quality? = nil, charging: Bool = false, icon: String? = nil, compact: Bool = false, dim: Bool = false) -> NSImage {
        let widest = compact ? m.widestCompact : m.widest, value = compact ? Metric.abridged(value) : value
        // `count` fixe la largeur du graphe ; la densité, le nombre réel de colonnes dans cette largeur.
        let bars = density.count(in: CGFloat(count * 5 - 2)), graphW = density.width(bars)
        let big: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                  .foregroundColor: NSColor.labelColor]
        let gap: CGFloat = 5
        let inks = parts.contains(.tinted) ? inks(m, history, split) : []
        if parts.isStacked(m) {
            let usual = badge(m, icon: icon, font: .systemFont(ofSize: 8, weight: .bold), height: 9.5, level: history.last, ink: inks.first)
            let plugged = m == .battery ? chargeBadge(height: 9.5) : usual, top = charging ? plugged : usual
            let low: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                                                      .foregroundColor: NSColor.labelColor]
            let colsW = parts.contains(.columns) ? graphW : 0, side = colsW > 0 ? gap + colsW : 0
            let labelW = top.size.width
            let textW = max(ceil(max(usual.size.width, plugged.size.width, (widest as NSString).size(withAttributes: low).width)), minWidth - side)
            let img = NSImage(size: NSSize(width: textW + side, height: 22), flipped: false) { _ in
                // Centrés : la place libre se répartit des deux côtés.
                faded(dim) {
                    top.draw(NSPoint(x: (textW - labelW) / 2, y: icon == nil && !charging ? 12 : 12.5))
                    fit(number(value, low[.font] as! NSFont, inks.first), width: textW, x: { (textW - $0) / 2 }, y: { _ in 0 })
                }
                if colsW > 0 {
                    columns(history, count: bars, in: NSRect(x: textW + gap, y: 3, width: colsW, height: 16), gap: density.gap, inverted: m.lowIsHot)
                }
                return true
            }
            img.isTemplate = false
            return img
        }
        // Deux lignes (bande passante) : police réduite, chaque ligne alignée à droite.
        let twoLines = widest.contains("\n")
        let lineStyle = twoLines ? [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
                                    .foregroundColor: NSColor.labelColor] : big
        let usual = badge(m, icon: icon, font: .systemFont(ofSize: 9, weight: .bold), height: 13, level: history.last, ink: inks.first)
        // La place des deux libellés, avec ou sans charge, est réservée d'avance.
        let plugged = m == .battery ? chargeBadge(height: 13) : usual, label = charging ? plugged : usual
        let labelW = parts.contains(.label) ? max(icon == nil ? 20 : 0, ceil(max(usual.size.width, plugged.size.width))) : 0
        let colsW = parts.contains(.columns) ? graphW : 0
        let textW = ceil((widest as NSString).size(withAttributes: lineStyle).width)
        let quality = m == .band ? link : nil, dotW: CGFloat = quality == nil ? 0 : 11
        let valueW = parts.contains(.value) ? textW + dotW : 0
        let widths = [labelW, colsW, valueW].filter { $0 > 0 }
        let total = max(minWidth, widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1)))
        let img = NSImage(size: NSSize(width: max(total, 1), height: 18), flipped: false) { _ in
            var x: CGFloat = 0
            if labelW > 0 { faded(dim) { label.draw(NSPoint(x: m == .battery && icon != nil ? (labelW - label.size.width) / 2 : 0, y: icon == nil && !charging ? 3.5 : 2.5)) }; x = labelW + gap }
            if colsW > 0 {
                let area = NSRect(x: x, y: 2, width: colsW, height: 14)
                if m == .band { splitColumns(split, count: bars, in: area, gap: density.gap) }
                else { columns(history, count: bars, in: area, gap: density.gap, inverted: m.lowIsHot) }
            }
            if valueW > 0 {
                if let quality { dot(quality, at: NSPoint(x: total - valueW + 3.5, y: 9)) }
                // Sans libellé, un petit éclair précède la valeur, dans la place qu'elle laisse libre.
                let bolt = charging && labelW == 0 ? badge(m, icon: "bolt.fill", font: .systemFont(ofSize: 9), height: 9, level: nil, ink: nil, color: .systemGreen) : nil
                if let bolt { bolt.draw(NSPoint(x: total - valueW, y: 4.5)) }
                let lines = value.components(separatedBy: "\n")
                for (i, l) in lines.enumerated() {
                    var text = number(l, lineStyle[.font] as! NSFont, i < inks.count ? inks[i] : nil), room = textW - (bolt.map { $0.size.width + 1 } ?? 0)
                    let y = { (h: CGFloat) -> CGFloat in lines.count == 1 ? (18 - h) / 2 : (i == 0 ? 8 : -1) }
                    if lineColor(l) != nil, text.length > 2 {   // flèche fixe à gauche, nombre calé à droite
                        let arrow = text.attributedSubstring(from: NSRange(location: 0, length: 2))
                        faded(dim) { arrow.draw(at: NSPoint(x: total - textW, y: y(arrow.size().height))) }
                        room -= arrow.size().width
                        text = text.attributedSubstring(from: NSRange(location: 2, length: text.length - 2))
                    }
                    faded(dim) { fit(text, width: room, x: { total - $0 }, y: y) }
                }
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    static let backgrounds: [(name: String, hex: String)] = [
        ("Prune", "45203AFF"), ("Nuit", "16294DFF"), ("Forêt", "173D30FF"), ("Ardoise", "3A414DFF"), ("Sable", "F3E3C8FF"), ("Blanc", "FFFFFFFF")]

    static func color(hex: String) -> NSColor? {
        guard hex.count == 8, let v = UInt32(hex, radix: 16) else { return nil }
        let c = { (shift: UInt32) in CGFloat((v >> shift) & 255) / 255 }
        return NSColor(srgbRed: c(24), green: c(16), blue: c(8), alpha: c(0))
    }
    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
            .map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }

    /// Apparence du texte posé sur ce fond ; nil si presque transparent : la barre des menus décide du contraste.
    static func look(on color: NSColor) -> NSAppearance? {
        guard let c = color.usingColorSpace(.sRGB), c.alphaComponent >= 0.5 else { return nil }
        return NSAppearance(named: 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.55 ? .aqua : .darkAqua)
    }
    /// Trait fin entre deux infos, en mode compact.
    static func divider(x: CGFloat, midY: CGFloat) {
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSRect(x: x - 0.5, y: midY - 6, width: 1, height: 12).fill()
    }

    /// Pose l'icône sur une pastille arrondie ; le texte passe en clair ou en foncé selon la couleur.
    static func pill(_ inner: NSImage, _ color: NSColor?) -> NSImage {
        guard let c = color?.usingColorSpace(.sRGB) else { return inner }
        let side: CGFloat = 8
        let img = NSImage(size: NSSize(width: inner.size.width + 2 * side, height: 24), flipped: false) { r in
            c.setFill()
            NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
            let draw = { inner.draw(in: NSRect(x: side, y: (r.height - inner.size.height) / 2, width: inner.size.width, height: inner.size.height)) }
            if let look = look(on: c) { look.performAsCurrentDrawingAppearance(draw) } else { draw() }
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Aligne plusieurs icônes en une seule image ; renvoie aussi la zone de chacune.
    static func row(_ images: [NSImage], gap: CGFloat, dividers: Bool = false) -> (image: NSImage, frames: [NSRect]) {
        let height = images.map(\.size.height).max() ?? 18
        var frames: [NSRect] = [], x: CGFloat = 0
        for i in images {
            frames.append(NSRect(x: x, y: (height - i.size.height) / 2, width: i.size.width, height: i.size.height))
            x += i.size.width + gap
        }
        let img = NSImage(size: NSSize(width: max(1, x - gap), height: height), flipped: false) { _ in
            for (i, f) in zip(images, frames) { i.draw(in: f) }
            if dividers { for f in frames.dropLast() { divider(x: f.maxX + gap / 2, midY: height / 2) } }
            return true
        }
        img.isTemplate = false
        return (img, frames)
    }

    static func appIcon(_ px: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: px, height: px), flipped: false) { r in
            let b = r.insetBy(dx: px * 0.09, dy: px * 0.09)
            NSGradient(starting: NSColor(srgbRed: 0.27, green: 0.11, blue: 0.22, alpha: 1),
                       ending: NSColor(srgbRed: 0.13, green: 0.05, blue: 0.13, alpha: 1))!
                .draw(in: NSBezierPath(roundedRect: b, xRadius: px * 0.19, yRadius: px * 0.19), angle: -90)
            columns([0.35, 0.6, 1.0, 0.75, 0.45], count: 5,
                    in: b.insetBy(dx: px * 0.15, dy: px * 0.18), gap: px * 0.03)
            return true
        }
    }
}

func pngData(_ img: NSImage, scale: CGFloat = 1) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(img.size.width * scale),
                               pixelsHigh: Int(img.size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = img.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(origin: .zero, size: img.size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
