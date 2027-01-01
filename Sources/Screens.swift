import AppKit

/// Écran principal : celui qui porte la barre des menus. `id` le reconnaît d'un branchement à l'autre.
struct Display: Equatable {
    let id: String, name: String
    static var main: Display? {
        let d = CGMainDisplayID()
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(d)?.takeRetainedValue(), let text = CFUUIDCreateString(nil, uuid) as String? else { return nil }
        let name = NSScreen.screens.first?.localizedName ?? ""
        return Display(id: text, name: CGDisplayIsBuiltin(d) != 0 ? tr("Écran intégré", "Built-in display") : name.isEmpty ? tr("Écran externe", "External display") : name)
    }
}

/// Une configuration de la barre par écran. Les réglages en service gardent leurs clés habituelles ; ceux des autres écrans attendent dans « screens ».
extension Config {
    /// Ce qui dépend de la place disponible : le contenu de la barre et sa présentation. Le reste (panneau, alertes, couleurs, langue…) est commun.
    static let screenKeys = ["bar", "mode", "gap", "gap.compact", "gap.separate", "compact", "dividers", "separate", "columns", "density"]
        + Slot.all.flatMap { s in ["parts.", "icon.", "columns.", "density."].map { $0 + s.key } }
    private var saved: [String: [String: Any]] { store.dictionary(forKey: "screens") as? [String: [String: Any]] ?? [:] }

    var perScreen: Bool { store.bool(forKey: "perScreen") }
    private var inUse: [String: Any] { Dictionary(uniqueKeysWithValues: Self.screenKeys.compactMap { k in store.object(forKey: k).map { (k, $0) } }) }
    func setPerScreen(_ on: Bool, _ d: Display?) {
        if !on, perScreen, let now = store.string(forKey: "screen") { store.set(saved.merging([now: inUse]) { $1 }, forKey: "screens") }   // si l'option revient un jour
        store.set(on, forKey: "perScreen")
        // À l'activation, les réglages en service deviennent ceux de cet écran ; ceux des autres sont conservés.
        store.set(d?.id, forKey: "screen")
        onChange?()
    }
    /// L'écran principal est `d` : range la configuration de l'écran précédent et sort la sienne. Un écran inconnu part des réglages en service.
    @discardableResult
    func move(to d: Display) -> Bool {
        guard perScreen, let old = store.string(forKey: "screen") else {
            if perScreen { store.set(d.id, forKey: "screen") }
            return false
        }
        guard old != d.id else { return false }
        var all = saved
        all[old] = inUse
        let mine = all.removeValue(forKey: d.id)   // en service, donc plus dans la réserve
        store.set(all, forKey: "screens")
        store.set(d.id, forKey: "screen")
        if let mine { for k in Self.screenKeys { store.set(mine[k], forKey: k) } }
        onChange?()
        return true
    }
}
