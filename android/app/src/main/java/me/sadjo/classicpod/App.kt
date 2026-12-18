package me.sadjo.classicpod

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircleOutline
import androidx.compose.material.icons.filled.BatteryChargingFull
import androidx.compose.material.icons.filled.Battery2Bar
import androidx.compose.material.icons.filled.Battery4Bar
import androidx.compose.material.icons.filled.Battery6Bar
import androidx.compose.material.icons.filled.BatteryFull
import androidx.compose.material.icons.filled.CheckCircleOutline
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.FormatListBulleted
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlayCircleOutline
import androidx.compose.material.icons.filled.RadioButtonChecked
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SettingsInputComponent
import androidx.compose.material.icons.filled.Speaker
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material.icons.filled.StarOutline
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.ViewCarousel
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.filled.MedicalServices
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.tr

// Application, activité, service de lecture et fenêtre principale (port de ClassicPodApp et RootView, Views.swift).

class ClassicPodApp : Application() {
    lateinit var model: AppModel; private set

    override fun onCreate() {
        super.onCreate()
        applyLanguage(this)               // avant les premiers textes de l'interface
        ContentAccess.resolver = contentResolver
        model = AppModel(this)
        // Retour au premier plan : connexions rouvertes ; arrière-plan : dernière lecture gardée.
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) = model.onForeground()
            override fun onStop(owner: LifecycleOwner) = model.onBackground()
        })
    }
}

/** Lecture en arrière-plan : notification, écran verrouillé, casque Bluetooth (Media3). */
@androidx.annotation.OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val player = (application as ClassicPodApp).model.player
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            android.app.PendingIntent.getActivity(this, 0, it, android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_UPDATE_CURRENT)
        }
        session = MediaSession.Builder(this, player.sessionPlayer).apply { open?.let { setSessionActivity(it) } }.build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // App balayée hors des récentes : on arrête si rien ne joue.
        val p = session?.player
        if (p == null || !p.playWhenReady || p.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        session?.release()        // le lecteur appartient à l'app (AppModel) : pas libéré ici
        session = null
        super.onDestroy()
    }
}

class MainActivity : ComponentActivity() {
    private val model: AppModel get() = (application as ClassicPodApp).model
    private var controller: ListenableFuture<MediaController>? = null

    // « Mes fichiers » : sélecteurs du système (SAF, aucune permission de stockage).
    private val openAudio = registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris -> model.local.importFiles(uris) }
    private val openFolderToCopy = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri -> uri?.let { model.local.importTree(it) } }
    private val openFolderToLink = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri -> uri?.let { model.local.link(it) } }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        // Langue de l'app changée dans les réglages d'Android pendant que l'app tournait : écrans reconstruits.
        if (applyLanguage(this)) model.refreshAll()
        handle(intent)
        model.pickAudioFiles = { launchPicker { openAudio.launch(arrayOf("audio/*", "application/ogg", "application/x-flac")) } }
        model.pickFolderToCopy = { launchPicker { openFolderToCopy.launch(null) } }
        model.pickFolderToLink = { launchPicker { openFolderToLink.launch(null) } }
        setContent { RootView(model) }
    }

    override fun onStart() {
        super.onStart()
        // Connexion au service de lecture : il reste actif (et passe au premier plan pendant la lecture).
        controller = MediaController.Builder(this, SessionToken(this, ComponentName(this, PlaybackService::class.java))).buildAsync()
    }

    override fun onStop() {
        controller?.let { MediaController.releaseFuture(it) }
        controller = null
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    private fun launchPicker(f: () -> Unit) {
        try { f() } catch (e: android.content.ActivityNotFoundException) { model.show(tr("Sélecteur de fichiers indisponible")) }
    }

    /** Retour de la page de connexion de Spotify (classicpod://spotify?code=…). */
    private fun handle(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme != SpotifyAuth.APP_SCHEME || uri.host != "spotify") return
        lifecycleScope.launch {
            try { model.handleSpotifyCallback(uri) }
            catch (e: Exception) { model.show(e.message ?: e.toString()) }
        }
    }

    /** Mode immersif : barres du système masquées (elles reviennent d'un glissement depuis le bord). */
    fun applyImmersive(on: Boolean) {
        val c = WindowCompat.getInsetsController(window, window.decorView)
        if (on) {
            c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            c.hide(WindowInsetsCompat.Type.systemBars())
        } else c.show(WindowInsetsCompat.Type.systemBars())
    }

    fun setLightBars(light: Boolean) {
        val c = WindowCompat.getInsetsController(window, window.decorView)
        c.isAppearanceLightStatusBars = light
        c.isAppearanceLightNavigationBars = light
    }
}

@Composable
fun RootView(model: AppModel) {
    val theme = Theme(model.settings, isSystemInDarkTheme())
    val immersive = model.settings.immersive
    val activity = androidx.compose.ui.platform.LocalContext.current as? MainActivity
    LaunchedEffect(immersive) { activity?.applyImmersive(immersive) }
    LaunchedEffect(immersive, theme.bodyTop) { activity?.setLightBars(immersive && theme.bodyTop.isLight) }
    // Transfert Wi-Fi : écran gardé allumé tant qu'il est ouvert.
    val keepOn = model.keepScreenOn
    LaunchedEffect(keepOn) {
        val f = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        activity?.window?.let { if (keepOn) it.addFlags(f) else it.clearFlags(f) }
    }
    // Bouton Retour du téléphone : comme MENU (sur l'accueil, l'app passe en arrière-plan).
    BackHandler(enabled = model.stack.size > 1) { model.menu() }

    MaterialTheme(colorScheme = if (theme.dark) darkColorScheme(primary = theme.accent) else lightColorScheme(primary = theme.accent)) {
        val bodyBrush = Brush.linearGradient(listOf(theme.bodyTop, theme.bodyBottom))
        Box(Modifier.fillMaxSize().then(if (immersive) Modifier.background(bodyBrush) else Modifier.background(Color.Black))) {
            BoxWithConstraints(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                val w = maxWidth; val h = maxHeight
                // Diamètre de la molette : 67 % du petit côté, le même en portrait et en paysage, réduit si la hauteur manque.
                val wheel = minOf(w, h) * 0.672f
                if (w > h) {
                    // Paysage : écran à gauche, molette à droite (à portée de pouce).
                    val d = minOf(h * 0.86f, wheel)
                    val pad = if (immersive) 6.dp else 16.dp
                    Row(Modifier.fillMaxSize()
                        .then(if (immersive) Modifier else Modifier.padding(2.dp).clip(RoundedCornerShape(34.dp)).background(bodyBrush))
                        .padding(vertical = if (immersive) 6.dp else 14.dp, horizontal = pad),
                        horizontalArrangement = Arrangement.spacedBy(w * 0.03f), verticalAlignment = Alignment.CenterVertically) {
                        ScreenView(model, theme, Modifier.weight(1f).fillMaxSize())
                        ClickWheel(model, theme, Modifier.size(d))
                    }
                } else {
                    val d = minOf(wheel, h * 0.45f)
                    Column(Modifier.fillMaxSize()
                        .then(if (immersive) Modifier else Modifier.padding(horizontal = 8.dp).padding(top = 2.dp)
                            .clip(RoundedCornerShape(topStart = 34.dp, topEnd = 34.dp, bottomStart = 34.dp, bottomEnd = 34.dp)).background(bodyBrush))
                        .padding(horizontal = w * 0.045f).padding(top = if (immersive) 2.dp else 14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        ScreenView(model, theme, Modifier.weight(1f).fillMaxWidth())
                        ClickWheel(model, theme, Modifier.padding(top = w * 0.055f, bottom = 6.dp).size(d))
                    }
                }
            }
            AnimatedVisibility(model.toast != null, Modifier.align(Alignment.Center).padding(bottom = 120.dp), enter = fadeIn(), exit = fadeOut()) {
                Text(model.toast ?: "", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 24.dp).background(Color.Black.copy(alpha = 0.82f), RoundedCornerShape(10.dp))
                        .padding(horizontal = 14.dp, vertical = 9.dp))
            }
        }
        Sheets(model)
    }
}

/** Écran : barre de titre + liste du menu, ou « En cours », carrousel, fiche. */
@Composable
fun ScreenView(model: AppModel, theme: Theme, modifier: Modifier) {
    val s = model.top
    Column(modifier.clip(RoundedCornerShape(14.dp)).background(theme.screenBackground)
        .border(2.dp, Color.Black.copy(alpha = 0.55f), RoundedCornerShape(14.dp))) {
        TitleBar(model, theme, s.title, model.stack.size > 1)
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when (s.kind) {
                Screen.Kind.nowPlaying -> NowPlayingView(model, theme)
                Screen.Kind.carousel -> CarouselView(model, s, theme)
                Screen.Kind.guide -> GuideView(model, s, theme)
                Screen.Kind.menu -> MenuListView(model, s, theme)
            }
        }
    }
}

@Composable
private fun TitleBar(model: AppModel, theme: Theme, title: String, back: Boolean) {
    val s = theme.scale
    val p = model.player
    Row(Modifier.fillMaxWidth().height((34 * s).dp).background(theme.barBackground).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        // Flèche de retour (style moderne) : un appui revient à l'écran précédent, comme MENU.
        if (!theme.classic) Text(if (back) "‹" else " ", color = theme.muted, fontSize = (16 * s).sp,
            modifier = Modifier.width(16.dp).clickable(remember { MutableInteractionSource() }, null, enabled = back) { model.menu() })
        Text(title, color = theme.ink, fontSize = (16 * s).sp, fontWeight = if (theme.classic) FontWeight.Medium else FontWeight.Bold,
            maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = if (theme.classic) TextAlign.Start else TextAlign.Center,
            modifier = Modifier.weight(1f))
        // Écrans d'une connexion Spotify : logo officiel (attribution exigée par Spotify).
        if (model.isSpotify(model.top.sourceID)) SpotifyLogo(dark = !theme.barBackground.isLight, height = 20.dp)
        // Mode immersif (barre d'état masquée) : niveau de la batterie à côté de l'état de lecture, ou tout à droite
        // s'il n'y a rien en lecture.
        if (model.settings.immersive) BatteryIndicator(model.battery, theme)
        // Titre en cours de chargement : petit indicateur discret.
        if (p.buffering && p.errorMessage == null) CircularProgressIndicator(Modifier.size((11 * s).dp), color = theme.muted, strokeWidth = 1.5.dp)
        // Appui sur l'indicateur de lecture : ouvre « En cours » (zone de toucher agrandie).
        if (p.current != null || !model.settings.immersive) Box(Modifier.size(34.dp).offset(x = 11.dp).clickable(remember { MutableInteractionSource() }, null) { model.openNowPlaying() },
            contentAlignment = Alignment.Center) {
            if (p.current != null) Icon(if (p.isPlaying) Icons.Filled.PlayArrow else Icons.Filled.Pause, tr("En cours"), tint = theme.ink,
                modifier = Modifier.size((14 * s).dp))
        }
    }
    Box(Modifier.fillMaxWidth().height(1.dp).background(theme.line))
}

@Composable
private fun BatteryIndicator(b: BatteryWatch, theme: Theme) {
    if (b.level < 0) return
    val pct = b.level
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        Text("$pct %", color = theme.muted, fontSize = 11.sp, fontWeight = FontWeight.Medium)
        Icon(when {
            b.charging -> Icons.Filled.BatteryChargingFull
            pct > 87 -> Icons.Filled.BatteryFull
            pct > 62 -> Icons.Filled.Battery6Bar
            pct > 37 -> Icons.Filled.Battery4Bar
            else -> Icons.Filled.Battery2Bar
        }, null, tint = if (pct <= 20 && !b.charging) Color.Red else if (b.charging) Color(0xFF34C759) else theme.ink, modifier = Modifier.size(14.dp))
    }
}

private fun GuideSymbol.icon(): ImageVector = when (this) {
    GuideSymbol.Speaker -> Icons.Filled.Speaker
    GuideSymbol.Wheel -> Icons.Filled.RadioButtonChecked
    GuideSymbol.Add -> Icons.Filled.AddCircleOutline
    GuideSymbol.Music -> Icons.Filled.LibraryMusic
    GuideSymbol.Check -> Icons.Filled.CheckCircleOutline
    GuideSymbol.Buttons -> Icons.Filled.SettingsInputComponent
    GuideSymbol.Hand -> Icons.Filled.TouchApp
    GuideSymbol.List -> Icons.Filled.FormatListBulleted
    GuideSymbol.Stack -> Icons.Filled.ViewCarousel
    GuideSymbol.Server -> Icons.Filled.Dns
    GuideSymbol.Sliders -> Icons.Filled.Tune
    GuideSymbol.Radio -> Icons.Filled.Sensors
    GuideSymbol.Warning -> Icons.Filled.WarningAmber
    GuideSymbol.Play -> Icons.Filled.PlayCircleOutline
    GuideSymbol.More -> Icons.Filled.MoreHoriz
    GuideSymbol.Star -> Icons.Filled.StarOutline
    GuideSymbol.Download -> Icons.Filled.Download
    GuideSymbol.Drive -> Icons.Filled.Storage
    GuideSymbol.Gear -> Icons.Filled.Settings
    GuideSymbol.Stethoscope -> Icons.Filled.MedicalServices
}

/** Page de fiche : symbole, titre, texte, points de progression. */
@Composable
fun GuideView(model: AppModel, screen: Screen, theme: Theme) {
    val s = theme.scale
    val i = screen.selection.coerceIn(0, maxOf(screen.guide.size - 1, 0))
    val page = screen.guide.getOrNull(i)
    Column(Modifier.fillMaxSize()
        .pointerInput(Unit) { detectTapGestures { model.select() } }
        .pointerInput(Unit) {
            var total = 0f
            detectHorizontalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                if (kotlin.math.abs(total) > 40.dp.toPx()) {
                    val n = (screen.selection + if (total < 0) 1 else -1).coerceIn(0, screen.guide.size - 1)
                    if (n != screen.selection) { screen.selection = n; model.haptics.tick() }
                }
            }) { _, dx -> total += dx }
        }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy((10 * s).dp)) {
        Spacer(Modifier.weight(1f))
        if (page != null) {
            Box(Modifier.size((64 * s).dp).background(theme.accent.copy(alpha = 0.14f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(page.symbol.icon(), null, tint = theme.accent, modifier = Modifier.size((34 * s).dp))
            }
            Text(page.title, color = theme.ink, fontSize = (19 * s).sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp), verticalArrangement = Arrangement.spacedBy((5 * s).dp)) {
                for (line in page.lines) Text(line, color = theme.ink.copy(alpha = 0.85f), fontSize = (14 * s).sp, lineHeight = (18 * s).sp)
            }
        }
        Spacer(Modifier.weight(1f))
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (k in screen.guide.indices) Box(Modifier.size(7.dp).background(if (k == i) theme.accent else theme.muted.copy(alpha = 0.35f), CircleShape))
        }
        Text(if (i == screen.guide.size - 1) tr("centre : {0}", screen.items.lastOrNull()?.title?.lowercase() ?: tr("terminer"))
             else tr("molette ou glisser : page suivante · centre : continuer"),
            color = theme.muted, fontSize = (11 * s).sp, modifier = Modifier.padding(bottom = 8.dp))
    }
}
