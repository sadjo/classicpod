package me.sadjo.classicpod

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.tr
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

/**
 * Molette : tourner le doigt fait défiler (un cran tous les 15 à 30°) ; MENU, ◀◀, ▶▶, ▶❚❚ par un appui sur la zone ;
 * bouton central : appui court = valider, appui long (½ s) = actions. Port de ClickWheel.swift.
 */
private enum class Zone { center, menu, next, previous, playPause }

@Composable
fun ClickWheel(model: AppModel, theme: Theme, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    var pressedZone by remember { mutableStateOf<Zone?>(null) }
    var centerDown by remember { mutableStateOf(false) }
    val sensitivity by rememberUpdatedState(model.settings.wheelSensitivity.degreesPerStep)

    BoxWithConstraints(modifier, contentAlignment = Alignment.Center) {
        val d = minOf(maxWidth, maxHeight)
        val density = LocalDensity.current
        val rPx = with(density) { d.toPx() } / 2

        Box(Modifier.size(d).semantics { contentDescription = tr("Molette") }
            .pointerInput(Unit) {
                fun zoneOf(p: Offset): Zone {
                    val dx = p.x - rPx; val dy = p.y - rPx
                    if (hypot(dx, dy) < rPx * 0.38f) return Zone.center
                    return if (abs(dx) > abs(dy)) (if (dx > 0) Zone.next else Zone.previous) else (if (dy > 0) Zone.playPause else Zone.menu)
                }
                fun angle(p: Offset) = Math.toDegrees(atan2((p.y - rPx).toDouble(), (p.x - rPx).toDouble()))

                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val z = zoneOf(down.position)
                    var last = angle(down.position)
                    var accumulated = 0.0
                    var travelled = 0.0
                    var engaged = false        // le défilement ne démarre qu'après un petit angle (zone morte)
                    var longFired = false
                    var longJob: Job? = null
                    if (z == Zone.center) {
                        centerDown = true
                        longJob = scope.launch { delay(500); if (centerDown) { longFired = true; model.longPress() } }
                    } else if (z == Zone.menu || z == Zone.playPause) {
                        // Maintenir MENU : menu principal ; maintenir ▶❚❚ : ouvre « En cours » (sans mettre en pause).
                        longJob = scope.launch {
                            delay(500)
                            if (travelled < 8) { longFired = true; if (z == Zone.menu) model.home() else model.openNowPlaying() }
                        }
                    }
                    while (true) {
                        val ev = awaitPointerEvent()
                        val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                        if (!ch.pressed) break
                        ch.consume()
                        if (z == Zone.center) continue
                        val a = angle(ch.position)
                        var delta = a - last
                        if (delta > 180) delta -= 360
                        if (delta < -180) delta += 360
                        last = a; accumulated += delta; travelled += abs(delta)
                        if (!engaged) {
                            // Zone morte : 6° avant le premier cran, puis on repart de zéro.
                            if (abs(accumulated) < 6) continue
                            engaged = true
                            accumulated = if (accumulated > 0) accumulated - 6 else accumulated + 6
                        }
                        while (accumulated >= sensitivity) { model.scroll(1); accumulated -= sensitivity }
                        while (accumulated <= -sensitivity) { model.scroll(-1); accumulated += sensitivity }
                    }
                    longJob?.cancel()
                    val wasCenter = z == Zone.center
                    centerDown = false
                    if (wasCenter) { if (!longFired) model.select(); return@awaitEachGesture }
                    if (travelled >= 8 || longFired) return@awaitEachGesture
                    pressedZone = z
                    scope.launch { delay(150); pressedZone = null }
                    when (z) {
                        Zone.menu -> model.menu()
                        Zone.playPause -> { model.haptics.click(); model.player.togglePlayPause() }
                        Zone.next -> { model.haptics.click(); model.player.next() }
                        Zone.previous -> { model.haptics.click(); model.player.previous() }
                        Zone.center -> {}
                    }
                }
            }) {
            Canvas(Modifier.fillMaxSize()) {
                val r = size.minDimension / 2
                drawCircle(Brush.radialGradient(listOf(theme.wheel.mix(Color.White, 0.07f), theme.wheel, theme.wheel.mix(Color.Black, 0.1f)),
                    center = Offset(r, r * 0.76f), radius = r), r)
                drawCircle(theme.wheelRing, r - 0.5f, style = Stroke(1.5f))
                // Bouton central de la couleur du corps de l'appareil (même dégradé).
                val cr = r * 0.38f
                drawCircle(Brush.linearGradient(listOf(theme.bodyTop, theme.bodyBottom), Offset(r - cr, r - cr), Offset(r + cr, r + cr)), cr)
                if (centerDown) drawCircle(Color.Black.copy(alpha = 0.12f), cr)
                drawCircle(theme.wheelRing.copy(alpha = if (theme.classic) 0.25f else 1f), cr, style = Stroke(1.5f))
            }
            val off = d / 2 * 0.76f
            val glyph = d * 0.075f
            Text("MENU", color = theme.wheelInk, fontSize = with(density) { (d * 0.06f).toSp() },
                fontWeight = if (theme.classic) FontWeight.Black else FontWeight.SemiBold,
                modifier = Modifier.align(Alignment.Center).offset(y = -off).alpha(if (pressedZone == Zone.menu) 0.45f else 1f))
            WheelGlyph(if (theme.classic) Icons.Filled.FastRewind else Icons.Filled.SkipPrevious, theme, pressedZone == Zone.previous,
                Modifier.align(Alignment.Center).offset(x = -off).size(glyph))
            WheelGlyph(if (theme.classic) Icons.Filled.FastForward else Icons.Filled.SkipNext, theme, pressedZone == Zone.next,
                Modifier.align(Alignment.Center).offset(x = off).size(glyph))
            Row(Modifier.align(Alignment.Center).offset(y = off).alpha(if (pressedZone == Zone.playPause) 0.45f else 1f)) {
                Icon(Icons.Filled.PlayArrow, null, tint = theme.wheelInk, modifier = Modifier.size(glyph * 0.8f))
                Icon(Icons.Filled.Pause, null, tint = theme.wheelInk, modifier = Modifier.size(glyph * 0.8f).offset(x = (-glyph * 0.2f)))
            }
        }
    }
}

@Composable
private fun WheelGlyph(icon: ImageVector, theme: Theme, pressed: Boolean, modifier: Modifier) {
    Icon(icon, null, tint = theme.wheelInk, modifier = modifier.alpha(if (pressed) 0.45f else 1f).semantics { role = Role.Button })
}
