import Foundation

enum Language: String, CaseIterable {
    case system, fr, en
    /// Langue de l'interface en ce moment : toujours `.fr` ou `.en`.
    static var current = Language.system.resolved

    /// « Automatique » suit macOS (ou la langue choisie pour Braise dans Réglages Système) ; anglais si ce n'est pas le français.
    var resolved: Language {
        self != .system ? self : Locale.preferredLanguages.first?.hasPrefix("fr") == true ? .fr : .en
    }
    /// Chaque langue garde son propre nom, pour s'y retrouver quand l'autre est affichée.
    var title: String {
        switch self {
        case .system: return tr("Automatique", "Automatic")
        case .fr: return "Français"
        case .en: return "English"
        }
    }
    static func saved(in store: UserDefaults) -> Language { store.string(forKey: "language").flatMap(Language.init) ?? .system }
}

/// Texte dans la langue de l'interface. Les deux versions côte à côte : aucune ne peut manquer.
func tr(_ fr: String, _ en: String) -> String { Language.current == .en ? en : fr }
