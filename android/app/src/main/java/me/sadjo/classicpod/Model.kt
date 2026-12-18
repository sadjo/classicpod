package me.sadjo.classicpod

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.sadjo.classicpod.core.AppSettings
import me.sadjo.classicpod.core.AudioStationLog
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.OfflineIndex
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.SpotifyLog
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.StreamSource
import me.sadjo.classicpod.core.tr
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException

// Modèle de l'app : pile d'écrans pilotée par la molette (port de ios/Sources/ClassicPod/AppModel.swift).
// Tout se passe sur le fil principal (comme @MainActor) ; les appels réseau sont suspendus, pas bloquants.

/** Icône affichée à droite du titre d'une ligne de liste. */
enum class RowMark { explicit, favorite, phone, pending }

/** Ligne d'un menu. */
class MenuItem(
    val title: String,
    val subtitle: String? = null,
    val detail: String? = null,
    val badge: String? = null,
    /** Icônes à droite du titre (favori, gardé sur le téléphone) : calculées à l'affichage. */
    val marks: (() -> List<RowMark>)? = null,
    val chevron: Boolean = false,
    val swatch: Color? = null,
    /** Pochette (carrousel des albums et des artistes). */
    val cover: CoverRef? = null,
    /** Icône dessinée devant le titre. */
    val icon: MenuIcon? = null,
    /** Ligne d'avertissement ajoutée en tête d'une liste (service injoignable). */
    val banner: Boolean = false,
    val action: (() -> Unit)? = null,
    /** Chargement anticipé de l'écran ouvert par cette ligne (molette arrêtée dessus). */
    val prefetch: (suspend () -> Unit)? = null,
    val longAction: (() -> Unit)? = null,
) {
    val id: String = UUID.randomUUID().toString()
}

/** Un écran de la pile : menu (chargé éventuellement depuis un serveur), « En cours », carrousel ou fiche. */
class Screen(
    title: String,
    val kind: Kind = Kind.menu,
    selection: Int = 0,
    var build: (() -> List<MenuItem>)? = null,
    var loader: (suspend () -> List<MenuItem>)? = null,
) {
    enum class Kind { menu, nowPlaying, carousel, guide }

    val id: String = UUID.randomUUID().toString()
    var title by mutableStateOf(title)
    var items by mutableStateOf<List<MenuItem>>(emptyList())
    /** Pages d'une fiche (guide de première utilisation, aide). */
    var guide: List<GuidePage> = emptyList()
    private var _selection by mutableStateOf(selection)
    var selection: Int
        get() = _selection
        set(v) { if (v != _selection) { _selection = v; selectionChanged?.invoke() } }
    var selectionChanged: (() -> Unit)? = null
    var offset by mutableStateOf(0)
    var loading by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    /** Aperçu pendant le défilement (choix de couleur), et annulation au retour par MENU. */
    var onSelectionChange: ((Int) -> Unit)? = null
    var onCancel: (() -> Unit)? = null
    /** Lignes déplaçables au doigt (ordre des connexions) : appelé au lâcher avec l'ancienne et la nouvelle place. */
    var onMove: ((Int, Int) -> Unit)? = null
    /** Connexion dont l'écran affiche les données (reconnexion en cas de session refusée). */
    var sourceID: String? = null
    /** Menu principal d'une connexion (renommé avec elle). */
    var isSourceRoot = false
    /** Index alphabétique en cache. */
    internal var letterCache: Triple<Int, String?, LetterIndex>? = null

    init { build?.let { items = it() } }

    fun refresh() {
        val b = build ?: return
        items = b()
        selection = selection.coerceIn(0, maxOf(items.size - 1, 0))
    }
}

/** Feuilles de saisie (paramètre : identifiant de la connexion). */
sealed class SheetKind {
    data class Login(val id: String) : SheetKind()
    data class Address(val id: String) : SheetKind()
    data class Search(val id: String) : SheetKind()
    data class Rename(val id: String) : SheetKind()
    data object AddConnection : SheetKind()
    data class SpotifyLogin(val id: String?) : SheetKind()
}

class AppModel(val context: Context) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val prefs = context.getSharedPreferences("classicpod", Context.MODE_PRIVATE)
    val secrets = Secrets(context)

    private var _settings by mutableStateOf(AppSettings.decode(prefs.getString(SETTINGS_KEY, null)))
    var settings: AppSettings
        get() = _settings
        set(v) {
            _settings = v
            prefs.edit().putString(SETTINGS_KEY, v.encode()).apply()
            haptics.level = v.hapticLevel
        }

    /** Modifie les réglages (enregistrés aussitôt). */
    fun updateSettings(f: (AppSettings) -> AppSettings) { settings = f(settings) }

    val stack = mutableStateListOf<Screen>()
    var sheet by mutableStateOf<SheetKind?>(null)
    var toast by mutableStateOf<String?>(null)
    private var toastJob: Job? = null
    val haptics = Haptics(context)
    val network = NetworkWatch(context)
    val battery = BatteryWatch(context)
    val dataCache = DataCache(context)
    val covers = CoverStore(context)
    val offline = OfflineStore(context, scope)
    /** « Mes fichiers » : fichiers copiés dans l'app et dossiers liés. */
    val local = LocalStore(context, scope)
    val player = Player(context, scope)
    /** Transfert Wi-Fi en cours (écran ouvert). */
    var transfer: TransferSession? = null
    /** Écran gardé allumé (transfert Wi-Fi). */
    var keepScreenOn by mutableStateOf(false)
    /** Sélecteurs du système (fournis par l'activité) : fichiers audio, dossier à copier, dossier à lier. */
    var pickAudioFiles: (() -> Unit)? = null
    var pickFolderToCopy: (() -> Unit)? = null
    var pickFolderToLink: (() -> Unit)? = null

    /** Connexions, dans l'ordre de l'accueil. */
    val connections = mutableStateListOf<Connection>()
    /** Raccourcis du menu « Favoris ». */
    val favorites = mutableStateListOf<Favorite>()
    var favoritesCheckedAt = 0L
    private var prefetchJob: Job? = null
    /** Action à reprendre après une connexion (ex. ouvrir un menu). */
    var afterLogin: (() -> Unit)? = null
    /** Connexion Spotify en cours (PKCE) : vérificateur et état attendus au retour de la page de Spotify. */
    var pendingSpotify: PendingSpotify? = null

    val top: Screen get() = stack.last()

    companion object {
        const val SETTINGS_KEY = "classicpod.reglages"
    }

    init {
        haptics.level = settings.hapticLevel
        SpotifyAuth.bundledClientID = BuildConfig.SPOTIFY_CLIENT_ID
        connections.addAll(ConnectionStore.load(prefs).map { Connection(it, this) })
        favorites.addAll(FavoriteStore.load(prefs))
        player.streamURL = { t ->
            // Titre gardé sur le téléphone : fichier local, sans réseau.
            val f = offline.file(t)
            if (f != null) StreamSource.File(f.path) else {
                val c = connection(t.id.source) ?: throw SourceError.Message(tr("Connexion supprimée"))
                val q = if (network.onCellular) settings.cellularQuality else settings.wifiQuality
                try { withContext(Dispatchers.Default) { c.source.stream(t, q) } }
                catch (e: SourceError.NeedsLogin) { sessionLost(c); throw e }
            }
        }
        player.coverFor = { t ->
            val cover = t.cover
            when {
                cover == null -> null
                cover.url != null -> cover.url
                else -> connection(t.id.source)?.source?.let { s -> withContext(Dispatchers.Default) { s.coverURLs(cover).firstOrNull() } }
            }
        }
        covers.source = { id -> connection(id)?.source }
        SpotifyLog.write = { android.util.Log.i("ClassicPod", "SPOTIFY $it") }
        AudioStationLog.write = { android.util.Log.i("ClassicPod", "AUDIOSTATION $it") }
        player.remoteFor = { t -> connection(t.id.source)?.source as? SpotifySource }
        player.sourceName = { t -> connection(t.id.source)?.name ?: "" }
        player.errorNote = { show(it) }
        player.onCellular = { network.onCellular }
        network.onReconnect = { show(tr("Réseau rétabli")); checkAll(); offline.resume(); local.enrich() }
        offline.fetch = { t ->
            val c = connection(t.id.source) ?: throw SourceError.Message(tr("Connexion supprimée"))
            if (c.kind == SourceKind.spotify) throw SourceError.Unsupported
            try { withContext(Dispatchers.Default) { c.source.stream(t, settings.offlineQuality) } }
            catch (e: SourceError.NeedsLogin) { sessionLost(c); throw e }
        }
        offline.resolve = { t ->
            val c = connection(t.id.source)
            val r = c?.let { runCatching { withContext(Dispatchers.Default) { it.source.search(t.title) } }.getOrNull() }
            val sig = OfflineIndex.signature(t)
            r?.tracks?.firstOrNull { it.id != t.id && OfflineIndex.signature(it) == sig }
        }
        offline.blocker = {
            when {
                !network.online -> tr("en attente du réseau")
                network.onCellular && !settings.offlineCellular -> tr("en attente du Wi-Fi (4G / 5G non autorisée)")
                else -> null
            }
        }
        offline.onChange = { refreshAll() }
        local.settings = { settings }
        local.blocker = {
            when {
                !network.online -> tr("en attente du réseau")
                network.onCellular && !settings.offlineCellular -> tr("en attente du Wi-Fi (4G / 5G non autorisée)")
                else -> null
            }
        }
        local.onChange = { refreshAll() }
        local.onLibrary = {
            // Listes ouvertes de « Mes fichiers » rechargées (rescan, infos mises à jour).
            val id = localConnection()?.id
            for (s in stack) if (id != null && s.sourceID == id && s.loader != null) reload(s)
        }
        local.message = { show(it) }
        local.ensureConnection = { ensureLocalConnection() }
        player.restore()
        val home = homeScreen()
        stack.add(home)
        watch(home)
        if (!settings.guideSeen) stack.add(onboardingScreen())          // première utilisation
        // Connexions vérifiées au passage au premier plan (onForeground, appelé aussi au lancement).
    }

    /** Molette (ou doigt) arrêtée 0,3 s sur une ligne : son écran est chargé à l'avance. */
    private fun watch(s: Screen) { s.selectionChanged = { schedulePrefetch(s) } }

    fun schedulePrefetch(s: Screen) {
        prefetchJob?.cancel()
        // Spotify : pas de chargement anticipé (quota de requêtes par compte, vite épuisé).
        if (isSpotify(s.sourceID)) return
        val p = s.items.getOrNull(s.selection)?.prefetch ?: return
        prefetchJob = scope.launch {
            delay(300)
            if (top !== s) return@launch
            withContext(LoadFlags(prefetch = true)) { runCatching { p() } }
        }
    }

    // MARK: - Navigation (molette)

    fun push(s: Screen) {
        // Écran ouvert depuis un écran d'une connexion : même connexion, donc même attribution (logo Spotify).
        if (s.sourceID == null && s.kind != Screen.Kind.nowPlaying) s.sourceID = top.sourceID
        stack.add(s)
        watch(s)
        if (s.kind == Screen.Kind.nowPlaying) player.wheelMode = Player.WheelMode.position   // avancement sélectionné
        if (s.loader != null) scope.launch { load(s) } else schedulePrefetch(s)
    }

    fun pop() {
        if (stack.size <= 1) return
        val s = stack.removeAt(stack.size - 1)
        s.onCancel?.invoke()
        top.refresh()
    }

    fun popToRoot() { while (stack.size > 1) pop() }

    /** Retour sans annulation (choix validé : l'aperçu est gardé). */
    fun popKeeping() {
        if (stack.size <= 1) return
        stack.removeAt(stack.size - 1)
        top.refresh()
    }

    /**
     * Premier passage : version en cache si elle existe (affichage immédiat) ; si elle n'est pas toute récente,
     * second passage par le réseau en arrière-plan, la sélection restant sur la même ligne.
     */
    suspend fun load(s: Screen, fresh: Boolean = false) {
        val loader = s.loader ?: return
        s.loading = s.items.isEmpty(); s.error = null
        val flags = LoadFlags(cacheFirst = !fresh)
        try {
            val items = withContext(flags) { loader() }
            replaceItems(s, items)
            s.loading = false
            schedulePrefetch(s)
            if (flags.stale) {
                try { replaceItems(s, loader()) }
                catch (e: CancellationException) { throw e }
                catch (e: SourceError.NeedsLogin) { connection(s.sourceID)?.let { sessionLost(it) } }
                catch (e: Exception) {
                    // Service injoignable : la version gardée reste affichée, avec un avertissement en tête.
                    val c = connection(s.sourceID)
                    if (c != null && s.items.firstOrNull()?.banner != true) s.items = listOf(staleBanner(c, s)) + s.items
                }
            }
            return
        } catch (e: CancellationException) {
            throw e
        } catch (e: SourceError.NeedsLogin) {
            connection(s.sourceID)?.let { sessionLost(it) }
            s.error = tr("Connexion requise")
        } catch (e: Exception) {
            connection(s.sourceID)?.let { noteFailure(it, s.title, e) }
            s.error = e.message ?: e.toString()
        }
        s.loading = false
    }

    /** Un cran de molette (+1 = sens horaire). */
    fun scroll(delta: Int) {
        val s = top
        if (s.kind == Screen.Kind.nowPlaying) { player.wheel(delta); haptics.tick(); return }
        if (s.items.isEmpty()) return
        val n = (s.selection + delta).coerceIn(0, s.items.size - 1)
        if (n != s.selection) {
            s.selection = n
            s.onSelectionChange?.invoke(n)
            haptics.tick()
        }
    }

    fun select() {
        haptics.click()
        val s = top
        if (s.kind == Screen.Kind.nowPlaying) {
            if (player.current == null) return
            if (player.pendingSkip || player.errorMessage != null) { player.retry(); return }
            val all = Player.WheelMode.entries
            player.wheelMode = all[(player.wheelMode.ordinal + 1) % all.size]
            return
        }
        if (s.error != null && s.items.isEmpty()) {
            val c = connection(s.sourceID)
            if (s.error == tr("Connexion requise") && c != null) requireLogin(c) { reload(s) } else reload(s)
            return
        }
        s.items.getOrNull(s.selection)?.action?.invoke()
    }

    /** Nouvelles lignes ; la sélection reste sur la ligne de même titre si elle existe encore. */
    private fun replaceItems(s: Screen, items: List<MenuItem>) {
        val title = s.items.getOrNull(s.selection)?.title
        val sel = s.selection
        s.items = items
        val i = items.indexOfFirst { it.title == title }
        s.selection = if (title != null && items.getOrNull(sel)?.title != title && i >= 0) i else sel.coerceIn(0, maxOf(items.size - 1, 0))
    }

    fun longPress() {
        haptics.click()
        val s = top
        if (s.kind == Screen.Kind.nowPlaying) { player.current?.let { push(trackActionsScreen(it)) }; return }
        s.items.getOrNull(s.selection)?.longAction?.invoke()
    }

    fun menu() { haptics.click(); pop() }

    /** Retour au menu principal (MENU maintenu). */
    fun home() {
        if (stack.size <= 1) return
        haptics.click()
        popToRoot()
    }

    /** Ouvre « En cours » (bouton ▶❚❚ maintenu, indicateur de lecture de la barre de titre). */
    fun openNowPlaying() {
        if (player.current == null) return
        haptics.click()
        if (top.kind != Screen.Kind.nowPlaying) push(nowPlayingScreen())
    }

    /** Rechargement par le réseau (après une modification, ou pour réessayer). */
    fun reload(s: Screen) { scope.launch { load(s, fresh = true) } }

    // MARK: - Messages

    fun show(message: String) {
        toast = message
        toastJob?.cancel()
        toastJob = scope.launch { delay(2000); if (isActive) toast = null }
    }

    /** Retour au premier plan : connexions rouvertes avant la première action. */
    fun onForeground() {
        warmConnections(); player.resumeAfterSpotify()
        if (localConnection() != null) local.rescan()           // « Mes fichiers » : fichiers ajoutés ou retirés entre-temps
        resumeTransfer()
    }
    fun onBackground() { player.save(); stopTransfer(pause = true) }
}
