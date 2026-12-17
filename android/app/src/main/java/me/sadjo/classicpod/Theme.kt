package me.sadjo.classicpod

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import me.sadjo.classicpod.core.AppSettings
import me.sadjo.classicpod.core.Palette
import me.sadjo.classicpod.core.ScreenStyle
import me.sadjo.classicpod.core.ScreenTheme
import me.sadjo.classicpod.core.SourceKind

/** Couleur depuis « #rrggbb ». */
fun hexColor(hex: String): Color {
    val v = hex.trimStart('#').toLongOrNull(16) ?: 0
    return Color(red = ((v shr 16) and 0xff).toInt(), green = ((v shr 8) and 0xff).toInt(), blue = (v and 0xff).toInt())
}

/** Mélange linéaire avec une autre couleur (0 = this, 1 = other). */
fun Color.mix(other: Color, t: Float): Color = lerp(this, other, t)

/** Couleur claire (pour choisir le logo blanc ou noir). */
val Color.isLight: Boolean get() = 0.299f * red + 0.587f * green + 0.114f * blue > 0.55f

/** Couleurs effectives de l'appareil et de l'écran, calculées depuis les réglages (port de Theme.swift). */
class Theme(val settings: AppSettings, systemDark: Boolean) {
    val dark: Boolean = when (settings.theme) { ScreenTheme.sombre -> true; ScreenTheme.clair -> false; ScreenTheme.auto -> systemDark }
    val classic: Boolean get() = settings.style == ScreenStyle.classique
    /** Facteur de taille du texte de l'écran (Réglages → Apparence → Taille du texte). */
    val scale: Float get() = settings.textSize.scale.toFloat()
    /** Lignes visibles dans une liste. */
    val visibleRows: Int get() = (if (classic) 8 else 7) - settings.textSize.fewerRows

    // Appareil
    private val body = Palette.bodies.getOrNull(settings.body) ?: Palette.bodies[0]
    val bodyTop = hexColor(body.top)
    val bodyBottom = hexColor(body.bottom)
    private val wheelSpec = Palette.wheels.getOrNull(settings.wheel) ?: Palette.wheels[0]
    val wheel = hexColor(wheelSpec.fill)
    val wheelRing = hexColor(wheelSpec.ring)
    val wheelInk = hexColor(wheelSpec.ink)

    // Écran
    val accent = hexColor(settings.accentHex)
    val screenBackground: Color =
        if (classic) (if (dark) hexColor("#24262b") else hexColor("#eff0f3")) else (if (dark) hexColor("#121417") else hexColor("#f4f1ea"))
    val listTop: Color = if (classic) (if (dark) hexColor("#2a2d33") else hexColor("#f6f6f8")) else screenBackground
    val barBackground: Color =
        if (classic) (if (dark) hexColor("#1c1e22") else Color.White) else (if (dark) hexColor("#24272c") else hexColor("#ebe6db"))
    val ink: Color = if (dark) hexColor("#ececee") else hexColor("#141416")
    val muted: Color = if (dark) hexColor("#8a8d94") else hexColor("#6f6a60")
    val line: Color = if (dark) Color.White.copy(alpha = 0.07f) else Color.Black.copy(alpha = 0.09f)
    val chip: Color = if (dark) Color.White.copy(alpha = 0.12f) else Color.Black.copy(alpha = 0.08f)

    // Sélection
    val selectionBackground: Color =
        if (classic) (if (dark) accent.mix(hexColor("#1a1c20"), 0.78f) else accent.mix(Color.White, 0.82f)) else accent
    val selectionInk: Color =
        if (classic) (if (dark) accent.mix(Color.White, 0.18f) else accent.mix(Color.Black, 0.15f)) else Color.White

    @Suppress("unused") val lightScreen: Boolean get() = screenBackground.luminance() > 0.5f
}

/** Étiquette de la source d'un titre : couleurs du service. */
fun sourceColors(k: SourceKind): Pair<Color, Color> = when (k) {
    SourceKind.audioStation -> hexColor("8EE07A") to hexColor("143D0C")     // vert clair
    SourceKind.subsonic -> hexColor("F08A24") to Color.White                // orange
    SourceKind.spotify -> hexColor("13723A") to Color.White                 // vert foncé
    SourceKind.jellyfin -> hexColor("2F7BEA") to Color.White                // bleu
    SourceKind.local -> hexColor("6B6F7A") to Color.White                   // gris
}
