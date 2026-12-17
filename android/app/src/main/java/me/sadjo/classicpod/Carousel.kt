package me.sadjo.classicpod

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import me.sadjo.classicpod.core.CarouselStyle
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.tr
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * Carrousel des albums ou des artistes : molette (crans, vibrations) ou balayage gauche/droite (continu).
 * Styles (Apparence → Carrousel) : Diapositive, 3D (pochettes inclinées avec reflet), Fondu, Grille. Port de Carousel.swift.
 */
@Composable
fun CarouselView(model: AppModel, screen: Screen, theme: Theme) {
    // Spotify : grille seulement (pochettes à plat, ni inclinées, ni reflétées, ni superposées : règles de Spotify).
    if (model.settings.carouselStyle == CarouselStyle.grille || model.isSpotify(screen.sourceID)) GridCarouselView(model, screen, theme)
    else FlowCarousel(model, screen, theme)
}

@Composable
private fun FlowCarousel(model: AppModel, screen: Screen, theme: Theme) {
    val style = model.settings.carouselStyle
    val flick = rememberFlick()
    val scrubbing = remember { mutableStateOf<String?>(null) }
    val density = LocalDensity.current
    val sel = screen.selection
    LaunchedEffect(sel) { prefetchAround(model, screen, sel, 8, 12) }

    BoxWithConstraints(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(theme.listTop, theme.screenBackground)))) {
        val idx = screen.letterIndex
        // Place réservée sous les pochettes : titre, sous-titre, « n sur m » et règle ; les pochettes prennent le reste.
        val ruler = if (idx.isUseful) 24.dp else 0.dp
        val texts = ((16 + 13 + 11) * 1.25f * theme.scale + 10).dp
        val zone = maxOf(80.dp, minOf(maxHeight * 0.74f, maxHeight - texts - ruler))
        val side = minOf(maxWidth * (if (style == CarouselStyle.troisD) 0.5f else 0.58f), zone * 0.84f)
        val stepPx = with(density) { maxOf(side * 0.55f, 50.dp).toPx() }
        val count = screen.items.size

        Column(Modifier.fillMaxSize()
            .pointerInput(Unit) { detectTapGestures { model.select() } }
            .flickGesture(flick, true, { stepPx }, { screen.items.size - 1 }, { screen.selection }) { screen.selection = it }) {
            Box(Modifier.fillMaxWidth().height(zone).clipToBounds(), contentAlignment = Alignment.Center) {
                if (style == CarouselStyle.fondu) {
                    AnimatedContent(sel, transitionSpec = { fadeIn(tween(300)) togetherWith fadeOut(tween(300)) }, label = "fondu") { i ->
                        screen.items.getOrNull(i)?.cover?.let { key ->
                            CoverImage(model, key, Modifier.size(side).shadow(8.dp, RoundedCornerShape(6.dp))
                                .offset { IntOffset((-flick.frac * with(density) { side.toPx() } * 0.3f).roundToInt(), 0) })
                        }
                    }
                } else {
                    for (i in maxOf(0, sel - 5)..minOf(count - 1, sel + 5)) key(screen.items[i].id) {
                        val cover = screen.items[i].cover
                        // Position animée (molette) ou suivie au doigt (glissade).
                        val target = (i - sel).toFloat() - flick.frac
                        val rel by animateFloatAsState(target, if (flick.active) tween(0) else spring(0.86f, 400f), label = "pochette")
                        if (cover != null) FlowCover(model, cover, side, rel, style)
                    }
                }
            }
            Column(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center) {
                val item = screen.items.getOrNull(sel)
                Text(item?.title ?: "", color = theme.ink, fontSize = (16 * theme.scale).sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(item?.subtitle ?: " ", color = theme.muted, fontSize = (13 * theme.scale).sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(tr("{0} sur {1}", sel + 1, count), color = theme.muted, fontSize = (11 * theme.scale).sp)
            }
            if (idx.isUseful) {
                AlphabetBar(false, idx, idx.letterOf[sel], theme, scrubbing,
                    Modifier.padding(horizontal = 6.dp).padding(bottom = 4.dp).fillMaxWidth().height(18.dp)) { screen.selection = it }
            }
        }
        LetterBubble(scrubbing.value, theme, Modifier.align(Alignment.Center).offset(y = -maxHeight * 0.12f))
    }
}

/** Placement continu d'une pochette selon sa distance (fractionnaire) à la position courante. */
@Composable
private fun FlowCover(model: AppModel, key: CoverRef, side: Dp, rel: Float, style: CarouselStyle) {
    val density = LocalDensity.current
    val sidePx = with(density) { side.toPx() }
    val a = abs(rel)
    val sign = if (rel < 0) -1f else 1f
    val near = minOf(a, 1f)                                   // 0 au centre, 1 dès la première voisine
    when (style) {
        CarouselStyle.diapositive -> CoverImage(model, key, Modifier.zIndex(-a).size(side).graphicsLayer {
            translationX = rel * sidePx * 0.95f
            scaleX = 1 - 0.2f * near; scaleY = scaleX
            alpha = if (a > 2.5f) 0f else 1 - 0.25f * near
        }.shadow(6.dp, RoundedCornerShape(6.dp)))
        CarouselStyle.troisD -> {
            // De face au centre ; inclinées et empilées sur les côtés, avec reflet.
            val x = sign * (sidePx * 0.66f * near + maxOf(a - 1, 0f) * sidePx * 0.24f)
            Box(Modifier.zIndex(-a).graphicsLayer {
                translationX = x; translationY = sidePx * 0.08f
                rotationY = -sign * 62 * near
                cameraDistance = 4f * density.density
                scaleX = 1 - 0.1f * near; scaleY = scaleX
                alpha = if (a > 4.5f) 0f else 1f
            }) { ReflectedCover(model, key, side) }
        }
        else -> {}
    }
}

/** Pochette avec reflet en dessous (style 3D). */
@Composable
private fun ReflectedCover(model: AppModel, key: CoverRef, side: Dp) {
    Column(Modifier.offset(y = side * 0.17f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        CoverImage(model, key, Modifier.size(side), corner = 2.dp)
        Box(Modifier.width(side).height(side * 0.32f).clipToBounds()) {
            CoverImage(model, key, Modifier.size(side)
                .graphicsLayer { scaleY = -1f; compositingStrategy = CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    // Reflet : le haut (bas de la pochette retournée) à 35 %, qui s'efface vers le bas.
                    drawRect(Brush.verticalGradient(listOf(Color.Transparent, Color.Transparent, Color.Black.copy(alpha = 0.35f)),
                        startY = 0f, endY = size.height), blendMode = BlendMode.DstIn)
                }, corner = 2.dp)
        }
    }
}

private fun prefetchAround(model: AppModel, screen: Screen, sel: Int, before: Int, after: Int) {
    val n = screen.items.size
    if (n == 0) return
    for (i in maxOf(0, sel - before)..minOf(n - 1, sel + after)) screen.items[i].cover?.let { model.covers.request(it) }
}

/**
 * Style « Grille » : deux colonnes (plus en paysage) ; un cran de molette = vignette suivante ; balayage haut/bas
 * continu (une unité = une ligne). Première ligne calée en haut, dernière en bas.
 */
@Composable
private fun GridCarouselView(model: AppModel, screen: Screen, theme: Theme) {
    val flick = rememberFlick()
    val scrubbing = remember { mutableStateOf<String?>(null) }
    val density = LocalDensity.current
    val sel = screen.selection
    LaunchedEffect(sel) { prefetchAround(model, screen, sel, 12, 24) }
    BoxWithConstraints(Modifier.fillMaxSize().clipToBounds().background(Brush.verticalGradient(listOf(theme.listTop, theme.screenBackground)))) {
        val idx = screen.letterIndex
        val bar = if (idx.isUseful) 18.dp else 0.dp
        val pad = 10.dp
        val cols = maxOf(2, ceil(((maxWidth - bar - pad) / (maxHeight * 0.6f + pad))).toInt())
        val cell = (maxWidth - bar - pad * (cols + 1)) / cols
        val gapName = 10.dp
        val inset = 14.dp
        val rowH = cell + gapName + (16 * theme.scale).dp + pad + 6.dp
        val rowPx = with(density) { rowH.toPx() }
        val count = screen.items.size
        val rows = (count + cols - 1) / cols
        val selRow = sel / cols
        val spotify = model.isSpotify(screen.sourceID)
        val hPx = with(density) { maxHeight.toPx() }
        val insetPx = with(density) { inset.toPx() }
        val contentPx = rows * rowPx + insetPx * 2
        val rowPos by animateFloatAsState(selRow + flick.frac, if (flick.active) tween(0) else spring(0.86f, 400f), label = "grille")
        val centered = hPx / 2 - rowPx / 2 - rowPos * rowPx - insetPx
        val lowest = minOf(0f, hPx - contentPx)
        val top = maxOf(minOf(centered, 0f), lowest)
        val around = ceil(hPx / rowPx / 2).toInt() + 2

        Box(Modifier.fillMaxSize().flickGesture(flick, false, { rowPx }, { maxOf(rows - 1, 0) }, { screen.selection / cols }) { r ->
            screen.selection = minOf(r * cols + screen.selection % cols, screen.items.size - 1)
        }) {
            val first = maxOf(0, (selRow - around) * cols)
            val last = minOf(count - 1, (selRow + around) * cols + cols - 1)
            for (i in first..last) {
                val item = screen.items[i]
                val isSel = i == sel
                val x = with(density) { (pad + (cell + pad) * (i % cols)).toPx() }
                val y = top + insetPx + (i / cols) * rowPx
                Column(Modifier.offset { IntOffset(x.roundToInt(), y.roundToInt()) }.width(cell)
                    .graphicsLayer { scaleX = if (isSel) 1f else 0.94f; scaleY = scaleX }
                    .pointerInput(i) { detectTapGestures(onTap = { screen.selection = i; model.select() }, onLongPress = { screen.selection = i; model.longPress() }) },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(gapName)) {
                    item.cover?.let { key ->
                        // Sélection : cadre autour de la pochette (jamais par-dessus pour Spotify).
                        val frame = if (!isSel) Modifier else if (spotify) Modifier.padding(0.dp).border(3.dp, theme.accent, RoundedCornerShape(7.dp)).padding(4.dp)
                                    else Modifier.border(3.dp, theme.accent, RoundedCornerShape(6.dp))
                        Box(frame) {
                            CoverImage(model, key, Modifier.size(cell).shadow(if (isSel) 6.dp else 2.dp, RoundedCornerShape(6.dp)),
                                corner = if (spotify) SpotifyBrand.ARTWORK_CORNER.dp else 6.dp)
                        }
                    }
                    Text(item.title, color = if (isSel) theme.accent else theme.ink, fontSize = (12 * theme.scale).sp,
                        fontWeight = if (isSel) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (idx.isUseful) {
            AlphabetBar(true, idx, idx.letterOf[sel], theme, scrubbing,
                Modifier.align(Alignment.CenterEnd).width(18.dp).fillMaxHeight().padding(vertical = 4.dp)) { screen.selection = it }
        }
        LetterBubble(scrubbing.value, theme, Modifier.align(Alignment.Center))
    }
}
