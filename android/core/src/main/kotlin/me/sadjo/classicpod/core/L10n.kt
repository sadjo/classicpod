package me.sadjo.classicpod.core

// Traductions de l'app. Clé = texte français (langue source) ; « {0} », « {1} »… = valeurs insérées dans l'ordre des
// arguments (la traduction peut les déplacer). Catalogue commun iPhone / Android : i18n/en.json, copié par
// scripts/traductions.py dans android/app/src/main/assets/i18n/en.json.

object L10n {
    /** Traductions de la langue de l'interface (vide = français). Chargées par l'app au démarrage. */
    @Volatile var table: Map<String, String> = emptyMap()
    /** Langue de l'interface : « fr » ou « en ». */
    @Volatile var language: String = "fr"
}

/** Texte traduit dans la langue de l'interface (français si la traduction manque). */
fun tr(key: String, vararg args: Any?): String {
    var s = L10n.table[key]?.takeIf { it.isNotEmpty() } ?: key
    args.forEachIndexed { i, a -> s = s.replace("{$i}", a.toString()) }
    return s
}
