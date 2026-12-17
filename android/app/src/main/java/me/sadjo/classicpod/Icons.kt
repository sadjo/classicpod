package me.sadjo.classicpod

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import me.sadjo.classicpod.core.SourceKind
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Icônes des lignes de menu, dessinées dans le style de l'icône du carrousel : traits de 1,6 sur une grille de 24,
 * couleur du texte de la ligne, aplats discrets. Pictogrammes évocateurs (pas les logos officiels des services, sauf
 * Spotify dont l'icône officielle est obligatoire). Port de MenuIcons.swift.
 */
sealed class MenuIcon {
    data object Carousel : MenuIcon()
    data object Star : MenuIcon()
    data object NowPlaying : MenuIcon()
    data object Shuffle : MenuIcon()
    data object Gear : MenuIcon()
    /** Déplacer (ordre des connexions) : deux flèches haut / bas dans une pastille. */
    data object Move : MenuIcon()
    data class Source(val kind: SourceKind) : MenuIcon()
}

@Composable
fun MenuIconView(icon: MenuIcon, ink: Color, fill: Color, modifier: Modifier) {
    if (icon == MenuIcon.Source(SourceKind.spotify)) {
        // Icône officielle de Spotify (jamais redessinée : règles de la marque) ; encre claire = fond sombre : logo blanc.
        SpotifyLogo(dark = ink.isLight, iconOnly = true, modifier = modifier)
        return
    }
    Canvas(modifier) {
        val k = minOf(size.width, size.height) / 24f
        scale(k, k, pivot = Offset.Zero) { drawIcon(icon, ink, fill) }
    }
}

private fun pt(x: Float, y: Float) = Offset(x, y)
private fun DrawScope.rr(x: Float, y: Float, w: Float, h: Float, r: Float, color: Color, stroke: Stroke? = null) {
    if (stroke == null) drawRoundRect(color, Offset(x, y), Size(w, h), CornerRadius(r, r))
    else drawRoundRect(color, Offset(x, y), Size(w, h), CornerRadius(r, r), style = stroke)
}
private fun DrawScope.oval(x: Float, y: Float, w: Float, h: Float, color: Color, stroke: Stroke? = null) {
    if (stroke == null) drawOval(color, Offset(x, y), Size(w, h)) else drawOval(color, Offset(x, y), Size(w, h), style = stroke)
}

private fun DrawScope.drawIcon(icon: MenuIcon, ink: Color, fill: Color) {
    val line = Stroke(1.6f, cap = StrokeCap.Round, join = StrokeJoin.Round)
    val soft = ink.copy(alpha = 0.14f)
    when (icon) {
        MenuIcon.Carousel -> {
            fun card(x: Float, y: Float, w: Float, h: Float, angle: Float, cx: Float, cy: Float, front: Boolean) {
                rotate(angle, Offset(cx, cy)) {
                    rr(x, y, w, h, 1.2f, if (front) fill else soft)
                    rr(x, y, w, h, 1.2f, ink, Stroke(1.6f, join = StrokeJoin.Round))
                }
            }
            card(4f, 7f, 10f, 10f, -14f, 9f, 12f, false)
            card(10f, 7f, 10f, 10f, 14f, 15f, 12f, false)
            card(7f, 6f, 10f, 11f, 0f, 12f, 11.5f, true)
        }
        MenuIcon.Star -> {
            val p = Path()
            for (i in 0 until 10) {
                val r = if (i % 2 == 0) 9.5f else 4f
                val a = (i * PI / 5 - PI / 2).toFloat()
                val x = 12 + r * cos(a); val y = 12.8f + r * sin(a)
                if (i == 0) p.moveTo(x, y) else p.lineTo(x, y)
            }
            p.close()
            drawPath(p, soft); drawPath(p, ink, style = line)
        }
        MenuIcon.NowPlaying -> {
            // Petit baladeur : boîtier, écran, molette.
            rr(6.5f, 2.5f, 11f, 19f, 2.2f, fill); rr(6.5f, 2.5f, 11f, 19f, 2.2f, ink, line)
            rr(8.5f, 4.5f, 7f, 5.5f, 0.8f, soft); rr(8.5f, 4.5f, 7f, 5.5f, 0.8f, ink, Stroke(1.1f))
            oval(8.7f, 12f, 6.6f, 6.6f, ink, line)
            oval(11f, 14.3f, 2f, 2f, ink)
        }
        MenuIcon.Shuffle -> {
            val a = Path().apply { moveTo(3f, 7f); cubicTo(11f, 7f, 11f, 17f, 19f, 17f) }
            val b = Path().apply { moveTo(3f, 17f); cubicTo(11f, 17f, 11f, 7f, 19f, 7f) }
            drawPath(a, ink, style = line); drawPath(b, ink, style = line)
            for (y in listOf(7f, 17f)) {
                drawPath(Path().apply { moveTo(16.5f, y - 2.8f); lineTo(20f, y); lineTo(16.5f, y + 2.8f) }, ink, style = line)
            }
        }
        MenuIcon.Move -> {
            rr(3f, 2.5f, 18f, 19f, 5f, soft)
            for ((x, up) in listOf(9f to true, 15f to false)) {
                drawLine(ink, pt(x, 6f), pt(x, 18f), 1.6f, StrokeCap.Round)
                val tip = if (up) 6f else 18f; val back = if (up) 9.5f else 14.5f
                drawPath(Path().apply { moveTo(x - 3, back); lineTo(x, tip); lineTo(x + 3, back) }, ink, style = line)
            }
        }
        MenuIcon.Gear -> {
            val g = Path()
            val teeth = 8
            for (i in 0 until teeth * 4) {
                val a = (i * 2 * PI / (teeth * 4) - PI / 2).toFloat()
                val r = if (i % 4 == 1 || i % 4 == 2) 10f else 7.6f
                val x = 12 + r * cos(a); val y = 12 + r * sin(a)
                if (i == 0) g.moveTo(x, y) else g.lineTo(x, y)
            }
            g.close()
            drawPath(g, soft); drawPath(g, ink, style = line)
            oval(8.6f, 8.6f, 6.8f, 6.8f, ink, line)
        }
        is MenuIcon.Source -> drawSource(icon.kind, ink, soft, line)
    }
}

private fun DrawScope.drawSource(kind: SourceKind, ink: Color, soft: Color, line: Stroke) {
    when (kind) {
        SourceKind.audioStation -> {
            // Carré blanc et casque.
            rr(2.5f, 2.5f, 19f, 19f, 4.5f, Color.White); rr(2.5f, 2.5f, 19f, 19f, 4.5f, ink, line)
            val dark = Color(0xFF262626)
            drawArc(dark, 180f, 180f, false, Offset(6f, 7.5f), Size(12f, 12f), style = line)
            rr(5.2f, 12.5f, 3.2f, 5.5f, 1.2f, dark); rr(15.6f, 12.5f, 3.2f, 5.5f, 1.2f, dark)
        }
        SourceKind.subsonic -> {
            // Disque : sillons et étiquette.
            oval(3f, 3f, 18f, 18f, soft); oval(3f, 3f, 18f, 18f, ink, line)
            drawArc(ink, 200f, 90f, false, Offset(6f, 6f), Size(12f, 12f), style = Stroke(1.1f, cap = StrokeCap.Round))
            oval(9.5f, 9.5f, 5f, 5f, ink, line)
        }
        SourceKind.jellyfin -> {
            // Triangle arrondi et son cœur.
            val t = Path().apply { moveTo(12f, 3f); lineTo(21.5f, 20f); lineTo(2.5f, 20f); close() }
            drawPath(t, soft); drawPath(t, ink, style = line)
            drawPath(Path().apply { moveTo(12f, 11f); lineTo(15.5f, 17f); lineTo(8.5f, 17f); close() }, ink)
        }
        SourceKind.spotify -> {
            oval(2.5f, 2.5f, 19f, 19f, soft); oval(2.5f, 2.5f, 19f, 19f, ink, line)
            for ((y, w, lw) in listOf(Triple(9f, 11f, 1.9f), Triple(12.3f, 9f, 1.6f), Triple(15.3f, 7f, 1.4f))) {
                drawPath(Path().apply { moveTo(12 - w / 2, y); quadraticTo(12f, y - 2.2f, 12 + w / 2, y + 0.8f) }, ink,
                    style = Stroke(lw, cap = StrokeCap.Round))
            }
        }
        SourceKind.local -> {
            rr(7f, 2.5f, 10f, 19f, 2.5f, soft); rr(7f, 2.5f, 10f, 19f, 2.5f, ink, line)
            rr(10.5f, 4.2f, 3f, 1.2f, 0.6f, ink)
        }
    }
}

/**
 * Logo officiel de Spotify (fichiers du kit de Spotify, non modifiés) : logo complet au moins 70 dp de large, ou icône
 * seule (au moins 21 dp) quand la place manque. Blanc sur fond sombre, noir sur fond clair.
 */
@Composable
fun SpotifyLogo(dark: Boolean, modifier: Modifier = Modifier, height: Dp = 20.dp, iconOnly: Boolean = false) {
    val res = when {
        iconOnly && dark -> R.drawable.spotify_icone_white
        iconOnly -> R.drawable.spotify_icone_black
        dark -> R.drawable.spotify_logo_white
        else -> R.drawable.spotify_logo_black
    }
    val m = if (iconOnly) modifier.size(maxOf(height, 21.dp)) else modifier.height(maxOf(height, 20.dp))
    Image(painterResource(res), null, m.semantics { contentDescription = "Spotify" }, contentScale = ContentScale.Fit)
}

