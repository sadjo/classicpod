package me.sadjo.classicpod

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.ArrowCircleDown
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.tr
import java.text.Normalizer
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.roundToInt

// Liste d'un menu, ligne, défilement au doigt, index alphabétique (port de Views.swift, Carousel.swift, AlphabetIndex.swift).

/**
 * Défilement continu au doigt (sans vibration) : la position suit le doigt, puis glisse sur son élan en ralentissant
 * et se cale sur l'élément le plus proche. Position en « unités » : une pochette (carrousel) ou une ligne (liste, grille).
 */
class Flick(private val scope: CoroutineScope) {
    /** Écart fractionnaire entre la position réelle et l'unité sélectionnée. */
    var frac by mutableFloatStateOf(0f); private set
    /** Geste ou glissade en cours : pas d'animation implicite des positions. */
    var active by mutableStateOf(false); private set
    var dragging = false; private set
    private var startPos = 0.0
    private var unit = 0
    private var job: Job? = null

    fun begin(at: Int) {
        job?.cancel()
        unit = at
        startPos = at + frac.toDouble()
        active = true
        dragging = true
    }

    /** Pendant le geste : position = départ + distance parcourue (en unités), avec un léger débord aux extrémités. */
    fun drag(units: Double, max: Int, apply: (Int) -> Unit) = set((startPos + units).coerceIn(-0.35, max + 0.35), max, apply)

    /**
     * Au lâcher : position d'arrivée calculée dès le départ (élan prolongé, arrondi à l'unité la plus proche), puis
     * glissade en ralentissant (courbe 1-(1-x)³, vitesse initiale = vitesse du doigt si possible).
     */
    fun end(velocity: Double, max: Int, apply: (Int) -> Unit) {
        dragging = false
        val p0 = unit + frac.toDouble()
        val target = (p0 + velocity / 1.6).roundToInt().coerceIn(0, max).toDouble()
        val delta = target - p0
        if (abs(delta) < 0.001) { frac = 0f; active = false; return }
        val duration = (if (abs(velocity) > 0.1) 3 * abs(delta) / abs(velocity) else 0.3).coerceIn(0.25, 2.2)
        job = scope.launch {
            val t0 = System.nanoTime()
            while (true) {
                androidx.compose.runtime.withFrameNanos { }
                val x = minOf((System.nanoTime() - t0) / 1e9 / duration, 1.0)
                set(p0 + delta * (1 - (1 - x).pow(3)), max, apply)
                if (x >= 1) break
            }
            frac = 0f
            active = false
        }
    }

    private fun set(p: Double, max: Int, apply: (Int) -> Unit) {
        val u = p.roundToInt().coerceIn(0, maxOf(max, 0))
        if (u != unit) { unit = u; apply(u) }
        frac = (p - u).toFloat()
    }
}

@Composable
fun rememberFlick(): Flick { val scope = rememberCoroutineScope(); return remember { Flick(scope) } }

/** Glissement vertical (ou horizontal) au doigt, en unités, relayé à un Flick. */
fun Modifier.flickGesture(flick: Flick, horizontal: Boolean, unitPx: () -> Float, max: () -> Int, start: () -> Int, apply: (Int) -> Unit) =
    pointerInput(horizontal) {
        val tracker = VelocityTracker()
        var total = 0f
        val onStart = { _: androidx.compose.ui.geometry.Offset -> tracker.resetTracking(); total = 0f }
        if (horizontal) {
            detectHorizontalDragGestures(
                onDragStart = onStart,
                onDragEnd = {
                    val m = max(); if (m > 0) flick.end(-tracker.calculateVelocity().x / unitPx().toDouble(), m, apply)
                },
                onDragCancel = { if (max() > 0) flick.end(0.0, max(), apply) },
            ) { change, dx ->
                val m = max(); if (m <= 0) return@detectHorizontalDragGestures
                tracker.addPosition(change.uptimeMillis, change.position)
                if (!flick.dragging) flick.begin(start())
                total += dx
                flick.drag(-total / unitPx().toDouble(), m, apply)
            }
        } else {
            detectVerticalDragGestures(
                onDragStart = onStart,
                onDragEnd = {
                    val m = max(); if (m > 0) flick.end(-tracker.calculateVelocity().y / unitPx().toDouble(), m, apply)
                },
                onDragCancel = { if (max() > 0) flick.end(0.0, max(), apply) },
            ) { change, dy ->
                val m = max(); if (m <= 0) return@detectVerticalDragGestures
                tracker.addPosition(change.uptimeMillis, change.position)
                if (!flick.dragging) flick.begin(start())
                total += dy
                flick.drag(-total / unitPx().toDouble(), m, apply)
            }
        }
    }

@Composable
fun MenuListView(model: AppModel, screen: Screen, theme: Theme) {
    val flick = rememberFlick()
    /** Position de la sélection dans la fenêtre au début du geste (la surbrillance reste à la même hauteur). */
    var selRow by remember { mutableIntStateOf(0) }
    val scrubbing = remember { mutableStateOf<String?>(null) }
    /** Déplacement d'une ligne au doigt (écrans avec onMove) : ligne prise et décalage vertical. */
    var moving by remember { mutableStateOf<Pair<Int, Float>?>(null) }
    val density = LocalDensity.current

    BoxWithConstraints(Modifier.fillMaxSize().clipToBounds().background(Brush.verticalGradient(listOf(theme.listTop, theme.screenBackground)))) {
        val hPx = with(density) { maxHeight.toPx() }
        // Moins de lignes si l'écran est bas (paysage) : lignes d'au moins 40 dp à la taille de texte choisie.
        val visible = maxOf(3, minOf(theme.visibleRows, (maxHeight.value / (40 * theme.scale)).toInt()))
        val rowPx = hPx / visible
        val rowH = with(density) { rowPx.toDp() }
        val items = screen.items
        val idx = screen.letterIndex
        val showBar = idx.isUseful && items.size > visible * 2

        if (screen.loading && items.isEmpty()) {
            CircularProgressIndicator(Modifier.align(Alignment.Center).size(28.dp), color = theme.muted, strokeWidth = 2.dp)
        } else if (screen.error != null && items.isEmpty()) {
            Column(Modifier.align(Alignment.Center).padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(screen.error ?: "", color = theme.ink, textAlign = TextAlign.Center)
                Text(tr("appui central : réessayer"), color = theme.muted, fontSize = 12.sp)
            }
        } else {
            // Fenêtre de lignes visibles qui suit la sélection (molette : la surbrillance se déplace, puis la liste).
            var first = screen.offset
            if (screen.selection < first) first = screen.selection
            if (screen.selection >= first + visible) first = screen.selection - visible + 1
            first = first.coerceIn(0, maxOf(0, items.size - visible))
            if (first != screen.offset) SideEffect { screen.offset = first }
            val start = maxOf(first - 1, 0)
            val maxOff = maxOf(items.size - visible, 0)

            Box(Modifier.fillMaxSize().flickGesture(flick, false, { rowPx }, { maxOff },
                start = {
                    // Pendant une glissade, la surbrillance garde sa hauteur.
                    if (!flick.active) selRow = (screen.selection - screen.offset).coerceIn(0, visible - 1)
                    screen.offset
                }) { off ->
                screen.offset = off
                screen.selection = minOf(off + selRow, items.size - 1)
            }) {
                val end = minOf(items.size, start + visible + 2)
                for (i in start until end) {
                    val item = items[i]
                    val m = moving
                    val y = (i - first - flick.frac) * rowPx + moveOffset(m, i, rowPx, items.size)
                    MenuRow(item, selected = (m?.first ?: screen.selection) == i && !flick.active, theme = theme, model = model,
                        modifier = Modifier
                            .zIndex(if (m?.first == i) 1f else 0f)
                            .offset { IntOffset(0, y.roundToInt()) }
                            .height(rowH).fillMaxWidth()
                            .padding(end = if (showBar) 18.dp else 0.dp)
                            .then(if (m?.first == i) Modifier.shadow(6.dp).background(theme.screenBackground) else Modifier)
                            .pointerInput(i, item.id) {
                                detectTapGestures(onTap = { screen.selection = i; model.select() },
                                    onLongPress = if (screen.onMove == null) ({ screen.selection = i; model.longPress() }) else null)
                            }
                            .then(if (screen.onMove != null) Modifier.pointerInput(i, "move") {
                                var dy = 0f
                                detectDragGesturesAfterLongPress(
                                    onDragStart = { dy = 0f; model.haptics.click(); moving = i to 0f },
                                    onDragEnd = {
                                        val to = moveTarget(i, dy, rowPx, items.size)
                                        moving = null
                                        if (to != i) { model.haptics.click(); screen.onMove?.invoke(i, to); screen.selection = to }
                                    },
                                    onDragCancel = { moving = null },
                                ) { change, d -> change.consume(); dy += d.y; moving = i to dy }
                            } else Modifier))
                }
            }
            if (items.size > visible && !showBar) {
                val h = maxHeight * (visible.toFloat() / items.size)
                val y = maxHeight * (first.toFloat() / items.size)
                Box(Modifier.align(Alignment.TopEnd).offset(x = (-2).dp, y = y).width(3.dp).height(maxOf(h, 12.dp))
                    .background(theme.muted.copy(alpha = 0.6f), CircleShape))
            }
            if (showBar) {
                AlphabetBar(vertical = true, index = idx, current = idx.letterOf[screen.selection], theme = theme, scrubbing = scrubbing,
                    modifier = Modifier.align(Alignment.CenterEnd).padding(end = 1.dp, top = 4.dp, bottom = 4.dp).width(18.dp).fillMaxHeight()) {
                    screen.selection = it
                }
            }
        }
        LetterBubble(scrubbing.value, theme, Modifier.align(Alignment.Center))
    }
}

/** Place visée par la ligne déplacée au doigt. */
private fun moveTarget(from: Int, dy: Float, rowPx: Float, count: Int) = (from + (dy / rowPx).roundToInt()).coerceIn(0, count - 1)

/** Décalage d'une ligne pendant un déplacement au doigt : la ligne prise suit le doigt, les autres s'écartent. */
private fun moveOffset(m: Pair<Int, Float>?, i: Int, rowPx: Float, count: Int): Float {
    if (m == null) return 0f
    if (i == m.first) return m.second
    val to = moveTarget(m.first, m.second, rowPx, count)
    if (m.first < to && i > m.first && i <= to) return -rowPx
    if (to < m.first && i >= to && i < m.first) return rowPx
    return 0f
}

@Composable
fun MenuRow(item: MenuItem, selected: Boolean, theme: Theme, model: AppModel, modifier: Modifier) {
    val s = theme.scale
    val ink = if (selected) theme.selectionInk else theme.ink
    val muted = if (selected) theme.selectionInk.copy(alpha = 0.8f) else theme.muted
    /** Couleur de fond de la ligne (pour les icônes posées dessus). */
    val rowFill = if (!selected) theme.listTop else if (theme.classic) theme.selectionBackground else theme.accent
    val bg = when {
        !selected -> Modifier
        theme.classic -> Modifier.background(theme.selectionBackground)
        else -> Modifier.background(Brush.verticalGradient(listOf(theme.accent.mix(Color.White, 0.24f), theme.accent)))
    }
    Box(modifier.then(bg)) {
        if (selected && theme.classic) Box(Modifier.fillMaxHeight().width(3.dp).background(theme.accent))
        Row(Modifier.fillMaxSize().padding(start = 12.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            item.swatch?.let { sw ->
                Box(Modifier.size(15.dp).background(sw, CircleShape).border(1.dp, Color.Black.copy(alpha = 0.25f), CircleShape))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.Center) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    item.icon?.let { MenuIconView(it, ink, rowFill, Modifier.size((21 * s).dp)) }
                    Text(item.title, color = ink, fontSize = (17 * s).sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false))
                    // Favori, gardé sur le téléphone, en attente : juste après le titre.
                    val marks = item.marks?.invoke().orEmpty()
                    if (marks.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy((4 * s).dp), verticalAlignment = Alignment.CenterVertically) {
                        for (m in marks) RowMarkView(m, selected, ink, muted, rowFill, theme)
                    }
                }
                item.subtitle?.let {
                    Text(it, color = muted, fontSize = (11 * s).sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(start = if (item.icon == null) 0.dp else (28 * s).dp))
                }
            }
            item.badge?.let {
                Text(it, color = muted, fontSize = (9 * s).sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.background(if (selected) Color.White.copy(alpha = 0.22f) else theme.chip, RoundedCornerShape(5.dp))
                        .padding(horizontal = 5.dp, vertical = 1.dp))
            }
            item.detail?.let { Text(it, color = muted, fontSize = (14 * s).sp, maxLines = 1) }
            if (item.chevron) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = muted, modifier = Modifier.size((18 * s).dp))
        }
    }
}

@Composable
private fun RowMarkView(m: RowMark, selected: Boolean, ink: Color, muted: Color, rowFill: Color, theme: Theme) {
    val s = theme.scale
    when (m) {
        RowMark.explicit -> Box(Modifier.size((15 * s).dp).background(muted, RoundedCornerShape((2.5 * s).dp)), contentAlignment = Alignment.Center) {
            Text("E", color = if (selected) rowFill else theme.listTop, fontSize = (10 * s).sp, fontWeight = FontWeight.Bold)
        }
        RowMark.favorite -> Icon(Icons.Filled.Star, tr("Favori"), tint = if (selected) ink else hexColor("F5B82E"), modifier = Modifier.size((13 * s).dp))
        RowMark.phone -> Icon(Icons.Filled.PhoneAndroid, tr("Sur le téléphone"), tint = muted, modifier = Modifier.size((13 * s).dp))
        RowMark.pending -> Icon(Icons.Filled.ArrowCircleDown, tr("En attente"), tint = muted, modifier = Modifier.size((13 * s).dp))
    }
}

// MARK: - Index alphabétique

/** Lettre d'index d'un titre : première lettre sans accent, « # » pour les chiffres et symboles. */
fun indexLetter(title: String): String {
    val c = Normalizer.normalize(title, Normalizer.Form.NFD).replace(Regex("\\p{M}"), "").uppercase().firstOrNull { !it.isWhitespace() }
        ?: return "#"
    return if (c in 'A'..'Z') c.toString() else "#"
}

/**
 * Index alphabétique d'une liste : lettres présentes et premier élément de chacune. Seuls les éléments « avec
 * pochette » (artistes, albums) comptent : les lignes d'action (Carrousel…) sont ignorées.
 */
class LetterIndex(items: List<MenuItem>) {
    val letters = mutableListOf<String>()
    val first = HashMap<String, Int>()
    val letterOf = HashMap<Int, String>()

    init {
        items.forEachIndexed { i, it ->
            if (it.cover == null) return@forEachIndexed
            val l = indexLetter(it.title)
            letterOf[i] = l
            if (!first.containsKey(l)) { first[l] = i; letters += l }
        }
        // « # » en tête, puis A…Z (l'ordre du serveur peut placer les chiffres n'importe où).
        letters.sortWith { a, b -> if (a == "#") (if (b == "#") 0 else -1) else if (b == "#") 1 else a.compareTo(b) }
    }

    val isUseful: Boolean get() = letters.size >= 2
}

/** Index alphabétique, recalculé seulement quand la liste change. */
val Screen.letterIndex: LetterIndex
    get() {
        val c = letterCache
        if (c != null && c.first == items.size && c.second == items.firstOrNull()?.id) return c.third
        val idx = LetterIndex(items)
        letterCache = Triple(items.size, items.firstOrNull()?.id, idx)
        return idx
    }

/** Règle alphabétique : la lettre de la sélection est surlignée ; toucher ou glisser le doigt saute à une lettre. */
@Composable
fun AlphabetBar(vertical: Boolean, index: LetterIndex, current: String?, theme: Theme, scrubbing: MutableState<String?>,
                modifier: Modifier, jump: (Int) -> Unit) {
    BoxWithConstraints(modifier.background(theme.screenBackground.copy(alpha = if (scrubbing.value == null) 0.55f else 0.85f), CircleShape)) {
        val n = maxOf(index.letters.size, 1)
        val len = if (vertical) maxHeight else maxWidth
        val cell: Dp = len / n
        val density = LocalDensity.current
        val cellPx = with(density) { cell.toPx() }
        fun at(p: Float) {
            val l = index.letters[(p / cellPx).toInt().coerceIn(0, n - 1)]
            if (l != scrubbing.value) { scrubbing.value = l; index.first[l]?.let(jump) }
        }
        val gesture = Modifier.pointerInput(index.letters) {
            detectDragGestures(onDragStart = { at(if (vertical) it.y else it.x) }, onDragEnd = { scrubbing.value = null },
                onDragCancel = { scrubbing.value = null }) { change, _ -> at(if (vertical) change.position.y else change.position.x) }
        }.pointerInput(index.letters, "tap") {
            detectTapGestures(onPress = { at(if (vertical) it.y else it.x); tryAwaitRelease(); scrubbing.value = null })
        }
        val content: @Composable () -> Unit = {
            for (l in index.letters) {
                val on = l == (scrubbing.value ?: current)
                Box(if (vertical) Modifier.height(cell).fillMaxWidth() else Modifier.width(cell).fillMaxHeight(), contentAlignment = Alignment.Center) {
                    Text(l, color = if (on) theme.accent else theme.muted, fontWeight = if (on) FontWeight.Black else FontWeight.SemiBold,
                        fontSize = with(density) { minOf(cell.toPx() * 0.8f, 12.dp.toPx()).toSp() }, modifier = Modifier.scale(if (on) 1.35f else 1f))
                }
            }
        }
        if (vertical) Column(gesture.fillMaxSize()) { content() } else Row(gesture.fillMaxSize()) { content() }
    }
}

/** Grande lettre affichée au centre pendant qu'on glisse sur la règle. */
@Composable
fun LetterBubble(letter: String?, theme: Theme, modifier: Modifier) {
    if (letter == null) return
    Box(modifier.size(86.dp).shadow(8.dp, RoundedCornerShape(18.dp)).background(theme.accent.copy(alpha = 0.9f), RoundedCornerShape(18.dp)),
        contentAlignment = Alignment.Center) {
        Text(letter, color = Color.White, fontSize = 54.sp, fontWeight = FontWeight.Black)
    }
}

