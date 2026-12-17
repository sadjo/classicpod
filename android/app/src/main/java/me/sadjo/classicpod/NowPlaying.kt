package me.sadjo.classicpod

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.material.icons.automirrored.filled.VolumeDown
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.formatDuration
import me.sadjo.classicpod.core.tr
import kotlin.math.abs
import kotlin.math.roundToInt

// « En cours » : pochette, vinyle, titre, position et volume (la barre active suit la molette). Port de Views.swift.

private const val ICON_W = 18
/** Hauteur commune : barre d'avancement, barre de volume, pastilles. */
private val CONTROL_H = 22.dp
private val BAR_INSET = (ICON_W + 8).dp

@Composable
fun NowPlayingView(model: AppModel, theme: Theme) {
    val p = model.player
    val song = p.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        if (song == null) {
            Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(tr("Rien en lecture"), color = theme.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                Text(tr("Choisissez un morceau"), color = theme.muted, fontSize = 15.sp)
            }
            return@BoxWithConstraints
        }
        val w = maxWidth; val h = maxHeight
        if (w > h * 1.3f) {
            // Paysage : pochette et vinyle sur toute la hauteur disponible, texte à droite ; barres et pastilles dessous.
            Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                    val side = maxOf(40.dp, minOf(maxHeight, maxWidth * 0.6f / 1.52f))
                    Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        CoverBlock(model, theme, side)
                        Info(model, theme, song, leading = true, sourceOwnLine = true, titleLines = 2, modifier = Modifier.weight(1f).height(side))
                    }
                }
                Bars(model, theme, gap = 2.dp)
                Chips(model, theme, Modifier.padding(horizontal = BAR_INSET))
            }
        } else {
            val gap = h * 0.025f
            Column(Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(gap, Alignment.CenterVertically)) {
                // Taille réduite si le texte est grand : titre, barres et pastilles restent toujours visibles.
                val texts = (57 * 1.2f * theme.scale + 30).dp
                val rest = 24.dp + h * 0.025f * 5 + texts + 40.dp + CONTROL_H * 2 + 6.dp
                val side = maxOf(60.dp, minOf(h * 0.42f, h - rest, (w - 32.dp) / 1.52f))
                CoverBlock(model, theme, side)
                Info(model, theme, song, modifier = Modifier.fillMaxWidth())
                Bars(model, theme, gap = maxOf(gap - 8.dp, 0.dp))
                Chips(model, theme, Modifier.padding(horizontal = BAR_INSET))
            }
        }
    }
}

/**
 * Pochette décalée à gauche, vinyle qui sort à droite (étiquette = pochette) et tourne pendant la lecture.
 * Spotify (règles de la marque) : pochette jamais posée sur le disque qui tourne, coins de 4 dp, aucun message par-dessus.
 */
@Composable
private fun CoverBlock(model: AppModel, theme: Theme, side: Dp) {
    val p = model.player
    val spotify = model.isSpotify(p.current?.id?.source)
    val remoteArt = rememberRemoteImage(if (spotify && p.errorMessage != null) null else p.coverURL)
    // Sans réseau (titre gardé sur le téléphone) : pochette du cache des pochettes.
    val coverKey = p.current?.cover
    LaunchedEffect(coverKey) { coverKey?.let { model.covers.request(it) } }
    val art = remoteArt ?: if (spotify && p.errorMessage != null) null else coverKey?.let { model.covers.image(it) }
    var drag by remember { mutableFloatStateOf(0f) }
    val dragAnim by animateFloatAsState(drag, label = "glissement")
    Box(Modifier.width(side * 1.52f).height(side)
        .offset { IntOffset(dragAnim.roundToInt(), 0) }
        .pointerInput(Unit) { detectTapGestures { model.haptics.click(); p.togglePlayPause() } }
        .pointerInput(Unit) {
            // Glisser à gauche : suivant ; à droite : précédent.
            var total = 0f
            detectHorizontalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                if (abs(total) > 50.dp.toPx()) { model.haptics.click(); if (total < 0) p.next() else p.previous(restartFirst = false) }
                drag = 0f
            }, onDragCancel = { drag = 0f }) { ch, dx -> ch.consume(); total += dx; drag = total * 0.4f }
        }) {
        // Tourne quand le son sort (Spotify : quand l'app Spotify joue).
        Vinyl(if (spotify) null else art, playing = p.audible || (p.remote != null && p.isPlaying), theme = theme,
            palette = if (spotify) art else null,
            modifier = Modifier.size(side * 0.94f).align(Alignment.Center).offset(x = side * 0.3f))
        Box(Modifier.size(side).align(Alignment.Center).offset(x = -side * 0.22f)
            .shadow(6.dp, RoundedCornerShape(if (spotify) SpotifyBrand.ARTWORK_CORNER.dp else 8.dp))
            .background(theme.screenBackground)
            .clip(RoundedCornerShape(if (spotify) SpotifyBrand.ARTWORK_CORNER.dp else 8.dp)), contentAlignment = Alignment.Center) {
            if (art != null) Image(art, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else {
                Box(Modifier.fillMaxSize().background(theme.chip))
                Icon(Icons.Filled.MusicNote, null, tint = theme.muted, modifier = Modifier.size(40.dp))
            }
        }
        // Titre indisponible : message sur la pochette.
        p.errorMessage?.let { e ->
            Column(Modifier.align(Alignment.BottomCenter).padding(bottom = 6.dp).width(side * 1.5f)
                .background(theme.screenBackground.copy(alpha = 0.94f), RoundedCornerShape(8.dp))
                .border(1.dp, Color.Red.copy(alpha = 0.5f), RoundedCornerShape(8.dp))
                .padding(horizontal = 10.dp, vertical = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(e, color = Color.Red, fontSize = (12 * theme.scale).sp, fontWeight = FontWeight.SemiBold, maxLines = 5, textAlign = TextAlign.Center)
                Text(if (p.pendingSkip) tr("appui central : réessayer · titre suivant dans {0} s", p.skipDelay) else tr("appui central : réessayer"),
                    color = theme.muted, fontSize = (10 * theme.scale).sp, maxLines = 1)
            }
        }
    }
}

/** Titre, artiste, album · source, position dans la file. */
@Composable
private fun Info(model: AppModel, theme: Theme, song: Track, modifier: Modifier, leading: Boolean = false, sourceOwnLine: Boolean = false,
                 titleLines: Int = 1) {
    val p = model.player
    val conn = model.connection(song.id.source)
    val device = if (p.remote != null) p.remoteDevice?.let { tr("sur {0}", it) } else null
    val s = theme.scale
    val align = if (leading) Alignment.Start else Alignment.CenterHorizontally
    val ta = if (leading) TextAlign.Start else TextAlign.Center
    val position: @Composable () -> Unit = {
        val n = p.notice
        // Étape en cours (ouverture de Spotify…) : à la place de la position, en gris, sans alerte.
        if (n != null && p.errorMessage == null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            CircularProgressIndicator(Modifier.size(10.dp), color = theme.muted, strokeWidth = 1.5.dp)
            Text(n, color = theme.muted, fontSize = (12 * s).sp, maxLines = 1)
        } else Text(tr("{0} sur {1}", p.index + 1, p.queue.size), color = theme.muted, fontSize = (12 * s).sp, maxLines = 1)
    }
    val deviceText: @Composable () -> Unit = { device?.let { Text(it, color = theme.muted, fontSize = (12 * s).sp, maxLines = 1) } }
    Column(modifier, horizontalAlignment = align, verticalArrangement = if (sourceOwnLine) Arrangement.SpaceBetween else Arrangement.spacedBy(2.dp)) {
        Text(song.displayTitle, color = theme.ink, fontSize = (18 * s).sp, fontWeight = FontWeight.Bold, maxLines = titleLines,
            overflow = TextOverflow.Ellipsis, textAlign = ta)
        Text(song.artist, color = theme.muted, fontSize = (14 * s).sp, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = ta)
        if (song.album.isNotEmpty()) Text(song.album, color = theme.muted, fontSize = (13 * s).sp, maxLines = titleLines,
            overflow = TextOverflow.Ellipsis, textAlign = ta)
        if (conn != null && conn.kind == SourceKind.spotify && !sourceOwnLine) {
            // Spotify : logo et lien sur leur ligne (jamais tronqués), appareil et position en dessous.
            SourceBadge(model, theme, conn, song, Modifier.padding(top = 3.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { deviceText(); position() }
        } else if (sourceOwnLine) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                conn?.let { SourceBadge(model, theme, it, song) }; deviceText()
            }
            position()
        } else {
            Row(Modifier.padding(top = 3.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                conn?.let { SourceBadge(model, theme, it, song) }; deviceText(); position()
            }
        }
    }
}

/**
 * Source du titre : étiquette colorée, ou pour Spotify son logo officiel, qui mène au titre dans Spotify
 * (« Écouter sur Spotify », ou « Obtenir Spotify gratuitement » si l'app n'est pas installée).
 */
@Composable
private fun SourceBadge(model: AppModel, theme: Theme, conn: Connection, song: Track, modifier: Modifier = Modifier) {
    if (conn.kind == SourceKind.spotify) {
        val installed = model.spotifyInstalled()
        Row(modifier.clickable(remember { MutableInteractionSource() }, null) {
            model.haptics.click()
            model.openURL(if (installed) SpotifyBrand.url("track", song.id.raw) else SpotifyBrand.PLAY_STORE)
        }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SpotifyLogo(dark = !theme.screenBackground.isLight, height = (20 * minOf(theme.scale, 1.15f)).dp)
            Text(if (installed) tr("Écouter sur Spotify ›") else tr("Obtenir Spotify gratuitement ›"), color = theme.muted,
                fontSize = (12 * theme.scale).sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    } else SourceTag(conn.name, conn.kind, theme.scale, modifier)
}

/** Étiquette de la source d'un titre : nom de la connexion sur la couleur du service. */
@Composable
fun SourceTag(name: String, kind: SourceKind, scale: Float, modifier: Modifier = Modifier) {
    val (bg, fg) = sourceColors(kind)
    Text(name, color = fg, fontSize = (11 * scale).sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
        modifier = modifier.background(bg, CircleShape).padding(horizontal = (7 * scale).dp, vertical = (2 * scale).dp))
}

/** Avancement et volume. */
@Composable
private fun Bars(model: AppModel, theme: Theme, gap: Dp) {
    val p = model.player
    // Avancement continu : redessiné à chaque image pendant la lecture (position interpolée).
    var now by remember { mutableLongStateOf(android.os.SystemClock.elapsedRealtime()) }
    LaunchedEffect(p.isPlaying, p.scrubTarget) {
        while (p.isPlaying && p.scrubTarget == null) withFrameMillis { now = android.os.SystemClock.elapsedRealtime() }
    }
    val t = p.displayTime(now)
    Column(verticalArrangement = Arrangement.spacedBy(gap)) {
        Column(Modifier.padding(horizontal = BAR_INSET).alpha(if (p.wheelMode == Player.WheelMode.position) 1f else 0.5f),
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(Modifier.fillMaxWidth()) {
                Text(formatDuration(t), color = theme.muted, fontSize = 12.sp, style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum"))
                Spacer(Modifier.weight(1f))
                Text("−" + formatDuration(maxOf(p.duration - t, 0.0)), color = theme.muted, fontSize = 12.sp, style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum"))
            }
            Bar(if (p.duration > 0) (t / p.duration).toFloat() else 0f, theme, animated = !p.isPlaying || p.scrubTarget != null) { f, done ->
                p.wheelMode = Player.WheelMode.position
                if (done) p.seek(f * p.duration)            // recherche au lâcher (flux réseau)
            }
        }
        Row(Modifier.alpha(if (p.wheelMode == Player.WheelMode.volume) 1f else 0.5f), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.AutoMirrored.Filled.VolumeDown, null, tint = theme.muted, modifier = Modifier.size(ICON_W.dp))
            Bar(p.volume, theme, Modifier.weight(1f)) { f, _ -> p.wheelMode = Player.WheelMode.volume; p.changeVolume(f) }
            Icon(Icons.AutoMirrored.Filled.VolumeUp, null, tint = theme.muted, modifier = Modifier.size(ICON_W.dp))
        }
    }
}

/**
 * Barre d'avancement ou de volume. Tactile : toucher ou glisser règle la valeur ; onScrub(valeur, fini) est appelé
 * pendant le geste et à la fin.
 */
@Composable
fun Bar(value: Float, theme: Theme, modifier: Modifier = Modifier, animated: Boolean = true, onScrub: ((Float, Boolean) -> Unit)? = null) {
    var dragValue by remember { mutableStateOf<Float?>(null) }
    val target = (dragValue ?: value).coerceIn(0f, 1f)
    val v by animateFloatAsState(target, if (dragValue == null && animated) tween(200) else tween(0), label = "barre")
    BoxWithConstraints(modifier.fillMaxWidth().height(CONTROL_H)
        .pointerInput(onScrub != null) {
            if (onScrub == null) return@pointerInput
            fun f(x: Float) = (x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
            awaitEachGesture {
                val down = awaitFirstDown()
                dragValue = f(down.position.x); onScrub(dragValue!!, false)
                while (true) {
                    val ev = awaitPointerEvent()
                    val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                    if (!ch.pressed) { onScrub(f(ch.position.x), true); break }
                    ch.consume()
                    dragValue = f(ch.position.x); onScrub(dragValue!!, false)
                }
                dragValue = null
            }
        }, contentAlignment = Alignment.CenterStart) {
        // Barre fine (6 dp), de même épaisseur active ou non ; zone tactile pleine hauteur.
        Box(Modifier.fillMaxWidth().height(6.dp).clip(CircleShape).background(theme.chip)) {
            Box(Modifier.fillMaxWidth(v).height(6.dp)
                .background(Brush.horizontalGradient(listOf(theme.accent.mix(Color.White, 0.24f), theme.accent))))
        }
    }
}

/** Aléatoire et répétition : sélectionnés par l'appui central, réglés en tournant la molette ; toucher : change la valeur. */
@Composable
private fun Chips(model: AppModel, theme: Theme, modifier: Modifier) {
    val p = model.player
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ModeChip(Icons.Filled.Shuffle, tr("Aléatoire"), if (p.shuffle) tr("Oui") else tr("Non"), p.shuffle, p.wheelMode == Player.WheelMode.shuffle, theme,
            Modifier.weight(1f)) { model.haptics.click(); p.wheelMode = Player.WheelMode.shuffle; p.changeShuffle(!p.shuffle) }
        ModeChip(if (p.repeatMode == Player.RepeatMode.one) Icons.Filled.RepeatOne else Icons.Filled.Repeat, tr("Répétition"), p.repeatMode.label,
            p.repeatMode != Player.RepeatMode.off, p.wheelMode == Player.WheelMode.repeatMode, theme, Modifier.weight(1f)) {
            model.haptics.click(); p.wheelMode = Player.WheelMode.repeatMode
            val all = Player.RepeatMode.entries
            p.setRepeat(all[(p.repeatMode.ordinal + 1) % all.size])
        }
    }
}

/** Pastille d'un mode de lecture. Sélectionnée : fond d'accent, texte blanc. Actif : texte gras. */
@Composable
private fun ModeChip(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, value: String, on: Boolean, focused: Boolean,
                     theme: Theme, modifier: Modifier, tap: () -> Unit) {
    val ink = if (focused) Color.White else if (on) theme.ink else theme.muted
    val weight = if (on) FontWeight.Bold else FontWeight.Normal
    Row(modifier.height(CONTROL_H).clip(CircleShape).background(if (focused) theme.accent else theme.chip)
        .clickable(remember { MutableInteractionSource() }, null, onClick = tap).padding(horizontal = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(14.dp))
        Text("$title $value", color = ink, fontSize = 12.sp, fontWeight = weight, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * Vinyle : sillons, reflet fixe, étiquette ronde = pochette. Tourne à 30 tours/min pendant la lecture et s'arrête sur
 * place à la pause. Sans pochette (Spotify) : étiquette ClassicPod aux couleurs de la pochette.
 */
@Composable
private fun Vinyl(cover: androidx.compose.ui.graphics.ImageBitmap?, playing: Boolean, theme: Theme,
                  palette: androidx.compose.ui.graphics.ImageBitmap?, modifier: Modifier) {
    var angle by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(playing) {
        var last = 0L
        while (playing) withFrameMillis { t -> if (last != 0L) angle = (angle + (t - last) * 0.18f) % 360f; last = t }
    }
    val colors = remember(palette) { palette?.let { runCatching { artworkPalette(it) }.getOrNull() } }
    val density = LocalDensity.current
    BoxWithConstraints(modifier.shadow(5.dp, CircleShape), contentAlignment = Alignment.Center) {
        val d = minOf(maxWidth, maxHeight)
        Box(Modifier.size(d).rotate(angle), contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxSize()) {
                val r = size.minDimension / 2
                drawCircle(Color(0xFF121212), r)
                for (i in 0 until 14) {
                    drawCircle(Color.White.copy(alpha = if (i % 3 == 0) 0.07f else 0.035f), r * (0.96f - i * 0.042f), style = Stroke(1f))
                }
            }
            Box(Modifier.size(d * 0.36f).clip(CircleShape).border(1.dp, Color.Black.copy(alpha = 0.5f), CircleShape), contentAlignment = Alignment.Center) {
                if (cover != null) Image(cover, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                else {
                    Box(Modifier.fillMaxSize().background(colors?.let { Brush.verticalGradient(it) } ?: Brush.verticalGradient(listOf(theme.accent, theme.accent))))
                    Box(Modifier.fillMaxSize().padding(d * 0.035f).border(maxOf(1.dp, d * 0.004f), Color.White.copy(alpha = 0.35f), CircleShape))
                    Text("ClassicPod", color = Color.White.copy(alpha = 0.9f), fontWeight = FontWeight.Black,
                        fontSize = with(density) { maxOf(7.dp, d * 0.032f).toSp() }, modifier = Modifier.offset(y = -d * 0.085f))
                    Box(Modifier.offset(y = d * 0.1f).width(d * 0.012f).height(d * 0.05f).background(Color.White.copy(alpha = 0.8f), CircleShape))
                }
            }
            Box(Modifier.size(d * 0.035f).background(Color.Black, CircleShape))
        }
        // Reflet de la lumière : ne tourne pas avec le disque.
        Canvas(Modifier.size(d)) {
            drawCircle(Brush.linearGradient(listOf(Color.White.copy(alpha = 0.09f), Color.Transparent, Color.Transparent,
                Color.White.copy(alpha = 0.06f)), Offset.Zero, Offset(size.width, size.height)))
        }
    }
}
