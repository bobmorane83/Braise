import AppKit

/// Affichage des catégories dans la bulle ; `off` : pas de bulle.
enum BubbleStyle: String, CaseIterable {
    case off, name, icon, both
    var title: String {
        switch self {
        case .off: return tr("Aucune", "None")
        case .name: return tr("Nom", "Name")
        case .icon: return tr("Icône", "Icon")
        case .both: return tr("Nom et icône", "Name and icon")
        }
    }
}

/// Bulle au survol de la barre : les applis les plus gourmandes de chaque catégorie choisie, ou une précision pour celles qui ne dépendent pas des applis.
/// Dessinée ici, car celles de macOS n'acceptent que du texte. Elle ne prend ni les clics ni le clavier.
final class Bubble {
    struct Row { let title: String, symbol: String, name: String, path: String?, value: String; var mark: String? }   // path : appli ; sinon `mark`, symbole facultatif à sa place. Titre vide : suite de la catégorie du dessus

    private final class Content: NSView {
        var rows: [Row] = [], style = BubbleStyle.both
        private var icons: [String: NSImage] = [:]
        private static var soft: NSColor { .labelColor.withAlphaComponent(0.72) }   // calculée à chaque dessin, pour suivre le thème ; plus lisible que la couleur secondaire sur ce fond
        static let line: CGFloat = 22, pad: CGFloat = 10
        private static let side: CGFloat = 16

        private func name(_ r: Row) -> NSAttributedString { styled(r.title, 11.5, .regular, Self.soft) }
        private func app(_ r: Row) -> NSAttributedString { styled(r.name, 12, .medium) }
        private func value(_ r: Row) -> NSAttributedString { styled(r.value, 12, .medium, Self.soft) }
        private func widest(_ f: (Row) -> NSAttributedString) -> CGFloat { ceil(rows.map { f($0).size().width }.max() ?? 0) }
        private var symbolW: CGFloat { style == .name ? 0 : 24 }
        private var nameW: CGFloat { style == .icon ? 0 : widest(name) + 12 }
        private var iconW: CGFloat { rows.contains { $0.path != nil || $0.mark != nil } ? Self.side + 6 : 0 }   // sans aucune icône, pas de colonne vide
        private var appW: CGFloat { min(180, widest(app)) }   // un nom très long se tronque

        var fitting: NSSize {
            NSSize(width: 2 * Self.pad + symbolW + nameW + iconW + appW + 16 + widest(value), height: 2 * Self.pad - 4 + CGFloat(rows.count) * Self.line)
        }
        override func draw(_ dirtyRect: NSRect) {
            for (i, r) in rows.enumerated() {
                let mid = bounds.height - Self.pad + 2 - (CGFloat(i) + 0.5) * Self.line
                func put(_ s: NSAttributedString, _ x: CGFloat, _ w: CGFloat) {
                    let h = ceil(s.size().height)
                    s.draw(in: NSRect(x: x, y: mid - h / 2, width: w + 1, height: h))
                }
                var x = Self.pad
                func symbol(_ name: String, _ x: CGFloat, _ room: CGFloat) {
                    guard let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                        .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [Self.soft]))) else { return }
                    let k = min(1, room / s.size.width), w = s.size.width * k, h = s.size.height * k
                    s.draw(in: NSRect(x: x + (room - w) / 2, y: mid - h / 2, width: w, height: h))
                }
                if style != .name { symbol(r.symbol, x, 18) }
                x += symbolW
                if style != .icon { put(name(r), x, nameW) }
                x += nameW
                if let path = r.path {
                    let icon = icons[path] ?? NSWorkspace.shared.icon(forFile: path)
                    icons[path] = icon
                    icon.draw(in: NSRect(x: x, y: mid - Self.side / 2, width: Self.side, height: Self.side))
                } else if let mark = r.mark { symbol(mark, x, Self.side) }
                x += iconW
                put(app(r), x, appW)
                let v = value(r), w = ceil(v.size().width)
                put(v, bounds.width - Self.pad - w, w)
            }
        }
    }
    private let content = Content()
    private let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    var view: NSView { window.contentView! }
    var frame: NSRect { window.frame }
    var rows: [Row] { window.isVisible ? content.rows : [] }

    init() {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.state = .active
        // Un masque plutôt qu'un calque arrondi : l'ombre suit alors les coins.
        let mask = NSImage(size: NSSize(width: 21, height: 21), flipped: false) { r in
            NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        mask.resizingMode = .stretch
        glass.maskImage = mask
        glass.addSubview(content)
        window.contentView = glass
    }
    var appearance: NSAppearance? { get { window.appearance } set { window.appearance = newValue } }

    /// Sous le pointeur, juste sous la barre. `bottom` : bas de la barre des menus, en coordonnées d'écran.
    func show(_ rows: [Row], _ style: BubbleStyle, x: CGFloat, bottom: CGFloat, on screen: NSRect) {
        guard !rows.isEmpty else { return hide() }
        let open = window.isVisible
        (content.rows, content.style) = (Self.fit(rows, Int((bottom - 11 - screen.minY - 2 * Content.pad + 4) / Content.line)), style)
        let size = content.fitting
        // Une fois ouverte, elle ne suit pas la souris.
        let left = min(max(open ? window.frame.minX : x - size.width / 2, screen.minX + 6), screen.maxX - size.width - 6)
        window.setFrame(NSRect(x: left, y: bottom - 5 - size.height, width: size.width, height: size.height), display: false)
        content.frame = NSRect(origin: .zero, size: size)
        content.needsDisplay = true
        window.invalidateShadow()
        if !open { window.orderFrontRegardless() }
    }
    /// Écran trop bas pour tout montrer : les applis en plus partent d'abord, de bas en haut.
    static func fit(_ rows: [Row], _ room: Int) -> [Row] {
        var r = rows
        while r.count > max(1, room) { r.remove(at: r.lastIndex { $0.title.isEmpty } ?? r.count - 1) }
        return r
    }
    func hide() { if window.isVisible { window.orderOut(nil) } }
}
