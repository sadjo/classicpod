package me.sadjo.classicpod

import android.content.Context
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.L10n

/**
 * Langue de l'interface : français si le téléphone (ou le réglage de langue de l'app, Android 13+) est en français,
 * anglais sinon. Textes anglais : assets/i18n/en.json (généré depuis i18n/en.json par scripts/traductions.py).
 * Renvoie true si la langue a changé (écrans à reconstruire).
 */
fun applyLanguage(context: Context): Boolean {
    val lang = if (context.resources.configuration.locales[0].language == "fr") "fr" else "en"
    if (lang == L10n.language && (lang == "fr" || L10n.table.isNotEmpty())) return false
    L10n.table = if (lang == "fr") emptyMap() else runCatching {
        val o = Http.json.parseToJsonElement(context.assets.open("i18n/$lang.json").bufferedReader().readText()) as JsonObject
        o.mapValues { it.value.jsonPrimitive.content }
    }.getOrDefault(emptyMap())
    L10n.language = lang
    return true
}
