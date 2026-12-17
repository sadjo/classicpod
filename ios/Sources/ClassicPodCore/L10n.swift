import Foundation

// Traductions de l'app. Clé = texte français (langue source) ; « {0} », « {1} »… = valeurs insérées dans l'ordre des
// arguments (la traduction peut les déplacer). Catalogue commun iPhone / Android : i18n/en.json, fichiers de chaque
// plateforme générés par scripts/traductions.py (iPhone : Resources/en.lproj/Localizable.strings).

/// Texte traduit dans la langue de l'interface (français si la traduction manque).
public func tr(_ key: String, _ args: Any...) -> String {
    var s = L10n.lookup(key)
    for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: "\(a)") }
    return s
}

public enum L10n {
    /// Recherche d'une traduction (Localizable.strings de la langue choisie par iOS ; sous Linux : le texte français).
    nonisolated(unsafe) public static var lookup: (String) -> String = { key in
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
    /// Langue de l'interface : « fr » ou « en » (choisie par iOS d'après les langues du téléphone ou le réglage de l'app).
    public static var language: String { Bundle.main.preferredLocalizations.first ?? "fr" }
}
