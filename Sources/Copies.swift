import AppKit

/// Copies d'une icône que macOS place sur la barre des menus des autres écrans.
/// Interface non documentée : macOS impose la copie et sa largeur, mais son contenu peut être caché. Tout échec laisse l'icône telle quelle.
enum Copies {
    private static func member(_ o: AnyObject, _ name: String) -> AnyObject? {
        guard let v = class_getInstanceVariable(object_getClass(o), name), let type = ivar_getTypeEncoding(v), type.pointee == 64 /* @ : un objet */ else { return nil }
        return object_getIvar(o, v) as AnyObject?
    }
    private static func drawing(in v: NSView) -> NSView? {
        NSStringFromClass(type(of: v)) == "NSStatusItemReplicantView" ? v : v.subviews.lazy.compactMap(drawing).first
    }
    /// Écran de chaque copie, et la vue qui la dessine.
    static func all(of item: NSStatusItem) -> [(screen: String, view: NSView)] {
        let list = member(item, "_replicants"), copies = (list as? NSSet)?.allObjects ?? (list as? NSDictionary)?.allValues ?? (list as? [Any]) ?? []
        let ask = NSSelectorFromString("_displayIdentifier")
        return copies.compactMap { c in
            guard let copy = c as? NSStatusItem, copy.responds(to: ask), let id = copy.perform(ask)?.takeUnretainedValue() as? String,
                  let window = member(copy, "_fWindow") as? NSWindow, let view = window.contentView.flatMap(drawing) else { return nil }
            return (id, view)
        }
    }
    /// Ne laisse visible que la copie de l'écran `main` ; nil = toutes.
    static func show(only main: String?, _ items: [NSStatusItem]) {
        for i in items { for c in all(of: i) {
            let hide = main != nil && c.screen != main
            if c.view.isHidden != hide { c.view.isHidden = hide }
        } }
    }
}
