import AppKit

/// Une icône de la barre des menus : une mesure précise, ou celle que choisit le mode automatique.
enum Slot: Hashable {
    case auto, metric(Metric)
    static let all: [Slot] = [.auto] + Metric.allCases.map { .metric($0) }
    var key: String { if case .metric(let m) = self { return m.rawValue } else { return "auto" } }
    var metric: Metric? { if case .metric(let m) = self { return m } else { return nil } }
    var title: String { metric?.title ?? tr("Automatique", "Automatic") }
    init?(key: String) {
        if key == "auto" { self = .auto } else if let m = Metric(rawValue: key) { self = .metric(m) } else { return nil }
    }
}

struct Parts: OptionSet {
    let rawValue: Int
    static let label = Parts(rawValue: 1), columns = Parts(rawValue: 2), value = Parts(rawValue: 4)
    static let all: Parts = [.label, .columns, .value]
    /// Disposition : la valeur passe sous le libellé.
    static let stacked = Parts(rawValue: 8)
    /// Chiffres colorés selon leur niveau, dans la barre et dans la tuile du panneau.
    static let tinted = Parts(rawValue: 16)
    var content: Parts { intersection(.all) }
    func isStacked(_ m: Metric) -> Bool { m.canStack && isSuperset(of: [.label, .value, .stacked]) }
}

/// Thème de l'interface ; `system` suit macOS.
enum Look: String, CaseIterable {
    case system, dark, light
    var title: String {
        switch self {
        case .system: return tr("Automatique", "Automatic")
        case .dark: return tr("Sombre", "Dark")
        case .light: return tr("Clair", "Light")
        }
    }
    var appearance: NSAppearance? { self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}

/// Finesse des colonnes : à largeur égale, un graphe plus dense montre un historique plus long.
enum Density: Int, CaseIterable {
    case normal, high, max
    var title: String { [tr("Normale", "Normal"), tr("Élevée", "High"), tr("Maximale", "Maximum")][rawValue] }
    var bar: CGFloat { [3, 2, 1][rawValue] }
    var gap: CGFloat { [2, 1, 1][rawValue] }
    func count(in width: CGFloat) -> Int { Swift.max(1, Int((width + gap) / (bar + gap))) }
    func width(_ count: Int) -> CGFloat { CGFloat(count) * (bar + gap) - gap }
    /// Relevés à conserver pour remplir le plus grand graphe (tuile du panneau) à la densité maximale.
    static let samples = 60
}

/// Rythme du clignotement : secondes allumées entre deux extinctions, toujours de 300 ms.
enum Pace: Double, CaseIterable {
    static let off = 0.3
    case slow = 2, normal = 1, fast = 0.5
    var title: String {
        switch self {
        case .slow: return tr("Lent (2 s)", "Slow (2 s)")
        case .normal: return tr("Normal (1 s)", "Normal (1 s)")
        case .fast: return tr("Rapide (0,5 s)", "Fast (0.5 s)")
        }
    }
}

final class Config {
    let store: UserDefaults
    private(set) var available: Set<Metric>
    var onChange: (() -> Void)?

    init(store: UserDefaults, available: Set<Metric>) {
        self.store = store
        self.available = available
    }
    func has(_ s: Slot) -> Bool { s.metric.map(available.contains) ?? true }
    private func set(_ v: Any?, _ k: String) { store.set(v, forKey: k); onChange?() }
    /// Un capteur muet au lancement a fini par répondre.
    func found(_ m: Set<Metric>) { available.formUnion(m) }
    /// Infos demandées dans la barre mais que ce Mac ne donne pas pour l'instant.
    var awaited: Set<Metric> { Set((store.stringArray(forKey: "bar") ?? []).compactMap(Metric.init)).subtracting(available) }
    /// Enregistre une liste d'infos sans oublier celles qui sont absentes pour l'instant : elles gardent leur place après leur voisine.
    private func setList(_ new: [String], _ k: String, default all: [String] = []) {
        let old = store.stringArray(forKey: k) ?? all
        var out = new
        for (i, x) in old.enumerated() where !out.contains(x) {
            guard let m = Metric(rawValue: x), !available.contains(m) else { continue }
            let before = old[..<i].last(where: out.contains).flatMap(out.firstIndex)
            out.insert(x, at: before.map { $0 + 1 } ?? 0)
        }
        set(out, k)
    }

    /// De gauche à droite, dans l'ordre choisi. Jamais vide : sans icône, l'app deviendrait inaccessible.
    var bar: [Slot] {
        get {
            // « mode » : réglage de la version précédente.
            let keys = store.stringArray(forKey: "bar") ?? [store.string(forKey: "mode") ?? "auto"]
            var on: [Slot] = []
            for s in keys.compactMap(Slot.init(key:)) where has(s) && !on.contains(s) { on.append(s) }
            return on.isEmpty ? [.auto] : on
        }
        set { setList(newValue.map(\.key), "bar") }
    }
    var panel: [Metric] {
        get {
            let keys = store.stringArray(forKey: "panel")
            return Metric.allCases.filter { available.contains($0) && (keys?.contains($0.rawValue) ?? true) }
        }
        set { setList(newValue.map(\.rawValue), "panel", default: Metric.allCases.map(\.rawValue)) }
    }
    func parts(_ s: Slot) -> Parts {
        if s == .metric(.wifi), store.object(forKey: "parts.wifi") == nil { return .label }   // l'icône dit déjà tout
        if s == .metric(.backup), store.object(forKey: "parts.backup") == nil { return [.label, .value] }   // trop lent pour un graphe
        let p = Parts(rawValue: store.integer(forKey: "parts." + s.key)).intersection([.all, .stacked, .tinted])
        return p.content.isEmpty ? p.union(.all) : p
    }
    func setParts(_ p: Parts, _ s: Slot) { set(p.rawValue, "parts." + s.key) }
    /// Symbole qui remplace le libellé de `s` quand il montre `m` ; nil = texte.
    func icon(_ s: Slot, _ m: Metric) -> String? {
        guard let v = store.string(forKey: "icon." + s.key) else { return s == .metric(.wifi) ? "wifi" : s == .metric(.backup) ? m.icons[0].symbol : nil }
        return s == .auto ? (v.isEmpty ? nil : m.icons[0].symbol) : m.icons.first { $0.symbol == v }?.symbol
    }
    /// Vide = texte ; pour le mode Automatique, « auto » = l'icône de la mesure affichée.
    func setIcon(_ v: String, _ s: Slot) { set(v, "icon." + s.key) }
    /// Largeur et finesse du graphe, propres à chaque info ; à défaut, le réglage commun des versions précédentes.
    func columns(_ s: Slot) -> Int {
        let c = store.object(forKey: "columns." + s.key) as? Int ?? store.integer(forKey: "columns")
        return [4, 8, 12].contains(c) ? c : 8
    }
    func setColumns(_ v: Int, _ s: Slot) { set(v, "columns." + s.key) }
    func density(_ s: Slot) -> Density {
        Density(rawValue: store.object(forKey: "density." + s.key) as? Int ?? store.integer(forKey: "density")) ?? .normal
    }
    func setDensity(_ v: Density, _ s: Slot) { set(v.rawValue, "density." + s.key) }
    /// Couleurs des graphes : nom d'un thème, ou « calme-chargé » en RRVVBBAA. nil = Braise.
    var palette: String? {
        get { store.string(forKey: "palette") }
        set { set(newValue, "palette") }
    }
    var language: Language {
        get { Language.saved(in: store) }
        set { set(newValue.rawValue, "language") }
    }
    /// Thème du panneau, de la bulle et des fenêtres. La barre des menus garde celui de macOS, sinon elle deviendrait illisible.
    var look: Look {
        get { store.string(forKey: "look").flatMap(Look.init) ?? .system }
        set { set(newValue.rawValue, "look") }
    }
    /// Barre des menus sur plusieurs écrans : Braise reste vide ailleurs que sur le principal.
    var mainOnly: Bool {
        get { store.bool(forKey: "mainOnly") }
        set { set(newValue, "mainOnly") }
    }
    var link: LinkMode {
        get { store.string(forKey: "link").flatMap(LinkMode.init) ?? .off }
        set { set(newValue.rawValue, "link") }
    }
    var interval: Double {
        get { let v = store.double(forKey: "interval"); return v > 0 ? v : 2 }
        set { set(newValue, "interval") }
    }
    /// Écart que macOS met entre deux icônes : on peut l'agrandir, pas le réduire.
    static let systemGap = 16
    static let gaps = 0...40
    var gap: Int {
        get { (store.object(forKey: "gap") as? Int).map { min(Self.gaps.upperBound, max(Self.gaps.lowerBound, $0)) } ?? Self.systemGap }
        set { set(newValue, "gap") }
    }
    /// Plus serré que macOS ne le permet : toutes les infos partagent une seule icône.
    var grouped: Bool { !separate && (compact || gap < Self.systemGap) && bar.count > 1 }
    /// Une icône macOS par info, que l'on place une à une dans la barre avec ⌘ + glisser. `bar` garde l'ordre des autres modes.
    var separate: Bool {
        get { store.bool(forKey: "separate") }
        set { set(newValue, "separate") }
    }
    /// Un seul fond pour toutes les infos, séparées par un trait, et des textes plus courts.
    var compact: Bool {
        get { store.bool(forKey: "compact") }
        set { set(newValue, "compact") }
    }
    /// Mode compact : trait fin entre les infos.
    var dividers: Bool {
        get { store.object(forKey: "dividers") as? Bool ?? true }
        set { set(newValue, "dividers") }
    }
    var bubble: BubbleStyle {
        get { store.string(forKey: "bubble").flatMap(BubbleStyle.init) ?? .both }
        set { set(newValue.rawValue, "bubble") }
    }
    private static let bubbleDefault = ["cpu", "ram", "band", "wifi"]
    /// Nombre d'applis montrées dans la bulle, pour les infos qui en ont.
    static let bubbleApps = 1...5
    func bubbleCount(_ m: Metric) -> Int {
        guard m.hasApps, let n = store.object(forKey: "bubble.apps." + m.rawValue) as? Int else { return 1 }
        return min(Self.bubbleApps.upperBound, max(Self.bubbleApps.lowerBound, n))
    }
    func setBubbleCount(_ n: Int, _ m: Metric) { set(n, "bubble.apps." + m.rawValue) }
    /// Ordre choisi pour toutes les infos, présentes ou non dans la bulle ; à défaut, celui de la barre, puis les autres.
    var bubbleOrder: [Metric] {
        get {
            let first = bubbleSorted ? (store.stringArray(forKey: "bubble.order") ?? []).compactMap(Metric.init) : bar.compactMap(\.metric)
            var out: [Metric] = []
            for m in first + Metric.allCases where available.contains(m) && !out.contains(m) { out.append(m) }
            return out
        }
        set { setList(newValue.map(\.rawValue), "bubble.order") }
    }
    /// Vrai si l'ordre a été choisi à la main ; il ne suit alors plus la barre.
    var bubbleSorted: Bool { store.object(forKey: "bubble.order") != nil }
    func followBar() { set(nil, "bubble.order") }
    /// Lignes de la bulle, dans l'ordre.
    var bubbleMetrics: [Metric] {
        get {
            let keys = store.stringArray(forKey: "bubble.metrics") ?? Self.bubbleDefault
            return bubbleOrder.filter { keys.contains($0.rawValue) }
        }
        set { setList(newValue.map(\.rawValue), "bubble.metrics", default: Self.bubbleDefault) }
    }
    /// Alerte : mesures dont le libellé et la valeur clignotent dans la barre, sous ou sur un seuil propre à chacune, dans son unité.
    var alerts: [Metric] {
        get {
            let keys = store.stringArray(forKey: "alerts") ?? []
            return Metric.allCases.filter { available.contains($0) && keys.contains($0.rawValue) }
        }
        set { setList(newValue.map(\.rawValue), "alerts") }
    }
    /// Stockage : clé à part, car la version 1.5 y gardait un pourcentage utilisé.
    private func alertKey(_ what: String, _ m: Metric) -> String { "alert.\(what)." + (m == .disk ? "disk.free" : m.rawValue) }
    private func levelKey(_ m: Metric) -> String { alertKey("level", m) + (m == .wifi ? ".dbm" : "") }
    /// Au départ : « sous » quand c'est le manque qui inquiète (batterie, Wi-Fi, espace libre), « sur » sinon.
    func alertAbove(_ m: Metric) -> Bool { store.object(forKey: alertKey("above", m)) as? Bool ?? !(m.lowIsHot || m == .disk) }
    func alertLevel(_ m: Metric) -> Double {
        // La version 1.6 gardait le seuil du Wi-Fi en pourcentage de réception : 0 % = -100 dBm, 100 % = -50 dBm.
        if m == .wifi, store.object(forKey: levelKey(m)) == nil, let old = store.object(forKey: "alert.level.wifi") as? Double { return m.alert.clamp((old / 2 - 100).rounded()) }
        return (store.object(forKey: levelKey(m)) as? Double).map(m.alert.clamp) ?? (alertAbove(m) ? m.alert.high : m.alert.low)
    }
    func setAlertAbove(_ v: Bool, _ m: Metric) { set(v, alertKey("above", m)) }
    func setAlertLevel(_ v: Double, _ m: Metric) { set(v, levelKey(m)) }
    func alertPace(_ m: Metric) -> Pace {
        Pace(rawValue: store.object(forKey: alertKey("pace", m)) as? Double ?? store.double(forKey: "alert.pace")) ?? .normal
    }
    func setAlertPace(_ v: Pace, _ m: Metric) { set(v.rawValue, alertKey("pace", m)) }
    /// Secondes à passer sous ou sur le seuil avant de clignoter.
    static let alertDelays = 0...3600
    func alertDelay(_ m: Metric) -> Int { min(Self.alertDelays.upperBound, max(0, store.integer(forKey: alertKey("delay", m)))) }
    func setAlertDelay(_ v: Int, _ m: Metric) { set(v, alertKey("delay", m)) }
    /// Pastille clignotante sur la tuile du panneau.
    func alertInPanel(_ m: Metric) -> Bool { store.bool(forKey: alertKey("panel", m)) }
    func setAlertInPanel(_ v: Bool, _ m: Metric) { set(v, alertKey("panel", m)) }
    /// Compare la valeur affichée : 20 % n'est ni sous 20 %, ni sur 20 %. Jamais d'alerte pour une batterie en charge.
    func isAlert(_ m: Metric, _ r: Reading?) -> Bool {
        guard let r, !r.charging, alerts.contains(m) else { return false }
        let v = m.alert.value(r.watched ?? r.raw)
        return alertAbove(m) ? v > alertLevel(m) : v < alertLevel(m)
    }
    static let compactGap = 9
    /// Écarts possibles dans le mode en cours : macOS ne resserre pas des icônes séparées.
    var spacings: ClosedRange<Int> { separate ? Self.systemGap...Self.gaps.upperBound : Self.gaps }
    /// Écart réellement appliqué entre les infos. Le mode compact et les infos séparées ont chacun le leur.
    var spacing: Int {
        get {
            guard separate || compact && grouped else { return gap }
            let v = store.object(forKey: separate ? "gap.separate" : "gap.compact") as? Int ?? (separate ? Self.systemGap : Self.compactGap)
            return min(spacings.upperBound, max(spacings.lowerBound, v))
        }
        set { if separate { set(newValue, "gap.separate") } else if compact, grouped { set(newValue, "gap.compact") } else { gap = newValue } }
    }
    /// Fond des icônes, en RRVVBBAA ; nil = aucun.
    var background: String? {
        get { store.string(forKey: "background") }
        set { set(newValue, "background") }
    }
}
