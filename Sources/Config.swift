import Foundation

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

/// Rythme du clignotement : durée d'un cycle complet, en secondes.
enum Pace: Double, CaseIterable {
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
    let available: Set<Metric>
    var onChange: (() -> Void)?

    init(store: UserDefaults, available: Set<Metric>) {
        self.store = store
        self.available = available
    }
    func has(_ s: Slot) -> Bool { s.metric.map(available.contains) ?? true }
    private func set(_ v: Any?, _ k: String) { store.set(v, forKey: k); onChange?() }

    /// De gauche à droite, dans l'ordre choisi. Jamais vide : sans icône, l'app deviendrait inaccessible.
    var bar: [Slot] {
        get {
            // « mode » : réglage de la version précédente.
            let keys = store.stringArray(forKey: "bar") ?? [store.string(forKey: "mode") ?? "auto"]
            var on: [Slot] = []
            for s in keys.compactMap(Slot.init(key:)) where has(s) && !on.contains(s) { on.append(s) }
            return on.isEmpty ? [.auto] : on
        }
        set { set(newValue.map(\.key), "bar") }
    }
    var panel: [Metric] {
        get {
            let keys = store.stringArray(forKey: "panel")
            return Metric.allCases.filter { available.contains($0) && (keys?.contains($0.rawValue) ?? true) }
        }
        set { set(newValue.map(\.rawValue), "panel") }
    }
    func parts(_ s: Slot) -> Parts {
        if s == .metric(.wifi), store.object(forKey: "parts.wifi") == nil { return .label }   // l'icône dit déjà tout
        let p = Parts(rawValue: store.integer(forKey: "parts." + s.key)).intersection([.all, .stacked, .tinted])
        return p.content.isEmpty ? p.union(.all) : p
    }
    func setParts(_ p: Parts, _ s: Slot) { set(p.rawValue, "parts." + s.key) }
    /// Symbole qui remplace le libellé de `s` quand il montre `m` ; nil = texte.
    func icon(_ s: Slot, _ m: Metric) -> String? {
        guard let v = store.string(forKey: "icon." + s.key) else { return s == .metric(.wifi) ? "wifi" : nil }
        return s == .auto ? (v.isEmpty ? nil : m.icons[0].symbol) : m.icons.first { $0.symbol == v }?.symbol
    }
    /// Vide = texte ; pour le mode Automatique, « auto » = l'icône de la mesure affichée.
    func setIcon(_ v: String, _ s: Slot) { set(v, "icon." + s.key) }
    var columns: Int {
        get { let c = store.integer(forKey: "columns"); return [4, 8, 12].contains(c) ? c : 8 }
        set { set(newValue, "columns") }
    }
    var density: Density {
        get { Density(rawValue: store.integer(forKey: "density")) ?? .normal }
        set { set(newValue.rawValue, "density") }
    }
    /// Couleurs des graphes : nom d'un thème, ou « calme-chargé » en RRVVBBAA. nil = Braise.
    var palette: String? {
        get { store.string(forKey: "palette") }
        set { set(newValue, "palette") }
    }
    var language: Language {
        get { Language.saved(in: store) }
        set { set(newValue.rawValue, "language") }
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
    var grouped: Bool { (compact || gap < Self.systemGap) && bar.count > 1 }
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
    /// Lignes de la bulle : d'abord dans l'ordre de la barre, puis les autres.
    var bubbleMetrics: [Metric] {
        get {
            let keys = store.stringArray(forKey: "bubble.metrics") ?? ["cpu", "ram", "band", "wifi"]
            let on = Metric.allCases.filter { $0.hasBubble && available.contains($0) && keys.contains($0.rawValue) }
            let first = bar.compactMap(\.metric).filter(on.contains)
            return first + on.filter { !first.contains($0) }
        }
        set { set(newValue.map(\.rawValue), "bubble.metrics") }
    }
    /// Attention : mesures dont le libellé et la valeur clignotent dans la barre, sous ou sur un seuil propre à chacune.
    var alerts: [Metric] {
        get {
            let keys = store.stringArray(forKey: "alerts") ?? []
            return Metric.allCases.filter { $0.hasPercent && available.contains($0) && keys.contains($0.rawValue) }
        }
        set { set(newValue.map(\.rawValue), "alerts") }
    }
    static let alertLevels = 0...100
    /// Au départ : sous 20 % quand c'est le manque qui inquiète (batterie, Wi-Fi), sur 80 % sinon.
    func alertAbove(_ m: Metric) -> Bool { store.object(forKey: "alert.above." + m.rawValue) as? Bool ?? !m.lowIsHot }
    func alertLevel(_ m: Metric) -> Int {
        (store.object(forKey: "alert.level." + m.rawValue) as? Int).map { min(Self.alertLevels.upperBound, max(Self.alertLevels.lowerBound, $0)) } ?? (alertAbove(m) ? 80 : 20)
    }
    func setAlertAbove(_ v: Bool, _ m: Metric) { set(v, "alert.above." + m.rawValue) }
    func setAlertLevel(_ v: Int, _ m: Metric) { set(v, "alert.level." + m.rawValue) }
    var alertPace: Pace {
        get { Pace(rawValue: store.double(forKey: "alert.pace")) ?? .normal }
        set { set(newValue.rawValue, "alert.pace") }
    }
    /// Compare le pourcentage affiché : 20 % n'est ni sous 20 %, ni sur 20 %.
    func isAlert(_ m: Metric, _ r: Reading?) -> Bool {
        guard let r, alerts.contains(m) else { return false }
        let v = Int((r.raw * 100).rounded())
        return alertAbove(m) ? v > alertLevel(m) : v < alertLevel(m)
    }
    static let compactGap = 9
    /// Écart réellement appliqué entre les infos.
    var spacing: Int { compact && grouped ? Self.compactGap : gap }
    /// Fond des icônes, en RRVVBBAA ; nil = aucun.
    var background: String? {
        get { store.string(forKey: "background") }
        set { set(newValue, "background") }
    }
}
