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

object Palette {
    val bodies = listOf(
        BodyColor("Graphite", "#3a3d42", "#1f2124"), BodyColor("Noir", "#232325", "#0b0b0c"),
        BodyColor("Argent", "#e6e7e9", "#b4b7bc"), BodyColor("Blanc", "#fbfbf9", "#dcdcd8"),
        BodyColor("Rouge", "#d23b43", "#8e1a22"), BodyColor("Bleu nuit", "#33487a", "#16213b"),
        BodyColor("Vert sauge", "#a3b8a1", "#6b8170"), BodyColor("Rose poudré", "#efcdc9", "#c79a95"),
        BodyColor("Or", "#ead7ad", "#bb9d66"), BodyColor("Orange", "#f39a4a", "#c8571c"),
        BodyColor("Noir profond", "#0a0a0a", "#000000"),
    )
    val wheels = listOf(
        WheelColor("Blanc", "#f3f3f1", "#d6d6d2", "#a2a2a7", false),
        WheelColor("Gris clair", "#d4d5d8", "#b9babe", "#6f7075", false),
        WheelColor("Argent", "#c3c6ca", "#a3a6ab", "#f4f4f6", false),
        WheelColor("Anthracite", "#2c2e32", "#3e4146", "#d7d8dc", true),
        WheelColor("Noir", "#121314", "#2a2b2e", "#b8b8bd", true),
        WheelColor("Crème", "#efe6d4", "#d8ccb4", "#9a8d74", false),
        WheelColor("Rouge", "#b8262f", "#8f1c24", "#ffd7d9", true),
        WheelColor("Bleu", "#2d4f8f", "#203a6b", "#d3e0ff", true),
        WheelColor("Nuit", "#141517", "#1b1c1f", "#ffffff", true),
    )
    /** 0 = selon le style (bleu en Classique, orange en Moderne). */
    val accents = listOf(
        AccentColor("Selon le style", null), AccentColor("Bleu", "#3d86d8"), AccentColor("Orange", "#e8612c"),
        AccentColor("Rouge", "#d6343c"), AccentColor("Rose", "#e0558f"), AccentColor("Violet", "#8a4fd1"),
        AccentColor("Vert", "#2e9a5b"), AccentColor("Menthe", "#16a796"), AccentColor("Jaune", "#d99a00"),
        AccentColor("Graphite", "#6b7280"),
    )
}

/** Élément suivant d'une liste de valeurs (tourne en boucle). */
inline fun <reified E : Enum<E>> E.nextValue(): E { val a = enumValues<E>(); return a[(ordinal + 1) % a.size] }

@Serializable
enum class ScreenStyle(val label: String) { classique("Classique"), moderne("Moderne") }

@Serializable
enum class ScreenTheme(val label: String) { clair("Clair"), sombre("Sombre"), auto("Auto") }

/** Style du carrousel des albums et des artistes. */
@Serializable
enum class CarouselStyle(val label: String) {
    diapositive("Diapositive"), troisD("3D"), fondu("Fondu"), grille("Grille");
    val next: CarouselStyle get() = nextValue()
}

/** Sensibilité de la molette : angle à parcourir pour un cran. */
@Serializable
enum class WheelSensitivity(val label: String, val degreesPerStep: Double) {
    lente("Lente", 30.0), normale("Normale", 22.0), rapide("Rapide", 15.0);
    val next: WheelSensitivity get() = nextValue()
}

/** Vibrations : aucune, faible, moyenne, forte. */
@Serializable
enum class HapticLevel(val label: String) {
    non("Non"), faible("Faible"), moyenne("Moyenne"), forte("Forte");
    val next: HapticLevel get() = nextValue()
}

/** Taille du texte de l'écran (Réglages → Apparence). */
@Serializable
enum class TextSize(val label: String, val scale: Double, val fewerRows: Int) {
    petit("Petit", 1.0, 0), moyen("Moyen", 1.15, 1), grand("Grand", 1.3, 2);
    val next: TextSize get() = nextValue()
}

@Serializable
enum class PlaylistOrder(val label: String) {
    playlist("De la playlist"), recents("Récents d'abord");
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
