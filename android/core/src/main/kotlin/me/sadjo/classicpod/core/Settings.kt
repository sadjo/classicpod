package me.sadjo.classicpod.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import java.security.MessageDigest

// Réglages de l'app (enregistrés en JSON) et palettes de la maquette (maquettes/app-classicpod.html).
// Port de ios/Sources/ClassicPodCore/Settings.swift.

data class BodyColor(val name: String, val top: String, val bottom: String)
data class WheelColor(val name: String, val fill: String, val ring: String, val ink: String, val dark: Boolean)
data class AccentColor(val name: String, val hex: String?)

// Noms des couleurs traduits à l'affichage : listes recalculées à chaque lecture.
object Palette {
    val bodies: List<BodyColor> get() = listOf(
        BodyColor(tr("Graphite"), "#3a3d42", "#1f2124"), BodyColor(tr("Noir"), "#232325", "#0b0b0c"),
        BodyColor(tr("Argent"), "#e6e7e9", "#b4b7bc"), BodyColor(tr("Blanc"), "#fbfbf9", "#dcdcd8"),
        BodyColor(tr("Rouge"), "#d23b43", "#8e1a22"), BodyColor(tr("Bleu nuit"), "#33487a", "#16213b"),
        BodyColor(tr("Vert sauge"), "#a3b8a1", "#6b8170"), BodyColor(tr("Rose poudré"), "#efcdc9", "#c79a95"),
        BodyColor(tr("Or"), "#ead7ad", "#bb9d66"), BodyColor(tr("Orange"), "#f39a4a", "#c8571c"),
        BodyColor(tr("Noir profond"), "#0a0a0a", "#000000"),
    )
    val wheels: List<WheelColor> get() = listOf(
        WheelColor(tr("Blanc"), "#f3f3f1", "#d6d6d2", "#a2a2a7", false),
        WheelColor(tr("Gris clair"), "#d4d5d8", "#b9babe", "#6f7075", false),
        WheelColor(tr("Argent"), "#c3c6ca", "#a3a6ab", "#f4f4f6", false),
        WheelColor(tr("Anthracite"), "#2c2e32", "#3e4146", "#d7d8dc", true),
        WheelColor(tr("Noir"), "#121314", "#2a2b2e", "#b8b8bd", true),
        WheelColor(tr("Crème"), "#efe6d4", "#d8ccb4", "#9a8d74", false),
        WheelColor(tr("Rouge"), "#b8262f", "#8f1c24", "#ffd7d9", true),
        WheelColor(tr("Bleu"), "#2d4f8f", "#203a6b", "#d3e0ff", true),
        WheelColor(tr("Nuit"), "#141517", "#1b1c1f", "#ffffff", true),
    )
    /** 0 = selon le style (bleu en Classique, orange en Moderne). */
    val accents: List<AccentColor> get() = listOf(
        AccentColor(tr("Selon le style"), null), AccentColor(tr("Bleu"), "#3d86d8"), AccentColor(tr("Orange"), "#e8612c"),
        AccentColor(tr("Rouge"), "#d6343c"), AccentColor(tr("Rose"), "#e0558f"), AccentColor(tr("Violet"), "#8a4fd1"),
        AccentColor(tr("Vert"), "#2e9a5b"), AccentColor(tr("Menthe"), "#16a796"), AccentColor(tr("Jaune"), "#d99a00"),
        AccentColor(tr("Graphite"), "#6b7280"),
    )
}

/** Élément suivant d'une liste de valeurs (tourne en boucle). */
inline fun <reified E : Enum<E>> E.nextValue(): E { val a = enumValues<E>(); return a[(ordinal + 1) % a.size] }

@Serializable
enum class ScreenStyle {
    classique, moderne;
    val label: String get() = when (this) { classique -> tr("Classique"); moderne -> tr("Moderne") }
}

@Serializable
enum class ScreenTheme {
    clair, sombre, auto;
    val label: String get() = when (this) { clair -> tr("Clair"); sombre -> tr("Sombre"); auto -> tr("Auto") }
}

/** Style du carrousel des albums et des artistes. */
@Serializable
enum class CarouselStyle {
    diapositive, troisD, fondu, grille;
    val label: String get() = when (this) {
        diapositive -> tr("Diapositive"); troisD -> "3D"; fondu -> tr("Fondu"); grille -> tr("Grille")
    }
    val next: CarouselStyle get() = nextValue()
}

/** Sensibilité de la molette : angle à parcourir pour un cran. */
@Serializable
enum class WheelSensitivity(val degreesPerStep: Double) {
    lente(30.0), normale(22.0), rapide(15.0);
    val label: String get() = when (this) { lente -> tr("Lente"); normale -> tr("Normale"); rapide -> tr("Rapide") }
    val next: WheelSensitivity get() = nextValue()
}

/** Vibrations : aucune, faible, moyenne, forte. */
@Serializable
enum class HapticLevel {
    non, faible, moyenne, forte;
    val label: String get() = when (this) {
        non -> tr("Non"); faible -> tr("Faible"); moyenne -> tr("Moyenne"); forte -> tr("Forte")
    }
    val next: HapticLevel get() = nextValue()
}

/** Taille du texte de l'écran (Réglages → Apparence). */
@Serializable
enum class TextSize(val scale: Double, val fewerRows: Int) {
    petit(1.0, 0), moyen(1.15, 1), grand(1.3, 2);
    val label: String get() = when (this) { petit -> tr("Petit"); moyen -> tr("Moyen"); grand -> tr("Grand") }
    val next: TextSize get() = nextValue()
}

@Serializable
enum class PlaylistOrder {
    playlist, recents;
    val label: String get() = when (this) { playlist -> tr("De la playlist"); recents -> tr("Récents d'abord") }
    val toggled: PlaylistOrder get() = if (this == playlist) recents else playlist
}

@Serializable
data class AppSettings(
    // Qualité
    val wifiQuality: StreamQuality = StreamQuality.original,
    val cellularQuality: StreamQuality = StreamQuality.mp3_320,
    // Sur le téléphone (écoute hors ligne) : qualité des titres gardés, téléchargement autorisé en 4G / 5G.
    val offlineQuality: StreamQuality = StreamQuality.mp3_320,
    val offlineCellular: Boolean = false,
    /** « Mes fichiers » : compléter les infos et les pochettes en ligne (MusicBrainz, Cover Art Archive…). */
    val onlineMetadata: Boolean = true,
    /** Guide de première utilisation déjà vu. */
    val guideSeen: Boolean = false,
    // Apparence
    val style: ScreenStyle = ScreenStyle.classique,
    val theme: ScreenTheme = ScreenTheme.sombre,
    val body: Int = 10,
    val wheel: Int = 8,
    val accent: Int = 0,
    val immersive: Boolean = false,
    val haptics: Boolean = true,
    val hapticLevel: HapticLevel = HapticLevel.moyenne,
    val carouselStyle: CarouselStyle = CarouselStyle.troisD,
    val wheelSensitivity: WheelSensitivity = WheelSensitivity.normale,
    val textSize: TextSize = TextSize.petit,
    // Playlists
    val defaultOrder: PlaylistOrder = PlaylistOrder.playlist,
    /** Ordre choisi par playlist (clé : identifiant), repris à la prochaine ouverture. */
    val playlistOrders: Map<String, PlaylistOrder> = emptyMap(),
) {
    val accentHex: String
        get() = Palette.accents.getOrNull(accent)?.hex ?: if (style == ScreenStyle.classique) "#3d86d8" else "#e8612c"

    /** Ordre effectif d'une playlist. */
    fun order(playlistID: String): PlaylistOrder = playlistOrders[playlistID] ?: defaultOrder

    /** Mémorise l'ordre choisi ; revenir à l'ordre par défaut efface le choix. */
    fun withOrder(order: PlaylistOrder, playlistID: String): AppSettings =
        copy(playlistOrders = if (order == defaultOrder) playlistOrders - playlistID else playlistOrders + (playlistID to order))

    fun encode(): String = Http.json.encodeToString(this)

    companion object {
        /** Décodage tolérant : un champ ajouté plus tard prend sa valeur par défaut ; un champ illisible aussi. */
        fun decode(text: String?): AppSettings {
            if (text.isNullOrBlank()) return AppSettings()
            val obj = parseObject(text)
            val base = runCatching { Http.json.decodeFromJsonElement(serializer(), obj) }.getOrElse {
                // Un champ au mauvais format : on retire les champs un par un jusqu'à ce que le reste se lise.
                var o = obj
                var r: AppSettings? = null
                for (k in obj.keys) {
                    r = runCatching { Http.json.decodeFromJsonElement(serializer(), o) }.getOrNull()
                    if (r != null) break
                    o = JsonObject(o - k)
                }
                r ?: AppSettings()
            }
            // Ancien réglage « Vibrations : Non » repris comme niveau « Non ».
            if (!obj.containsKey("hapticLevel") && (obj["haptics"] as? JsonPrimitive)?.booleanOrNull == false) {
                return base.copy(hapticLevel = HapticLevel.non)
            }
            return base
        }
    }
}

/** MD5 en hexadécimal : jeton d'authentification Subsonic (md5(mot de passe + sel)). */
object MD5 {
    fun hex(s: String): String =
        MessageDigest.getInstance("MD5").digest(s.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
}
