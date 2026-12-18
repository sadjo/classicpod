package me.sadjo.classicpod

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.ItemID
import me.sadjo.classicpod.core.OfflineIndex
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.StreamSource
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.await
import me.sadjo.classicpod.core.formatDuration
import me.sadjo.classicpod.core.tr
import okhttp3.Request
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.coroutines.cancellation.CancellationException

// « Sur le téléphone » : titres gardés pour l'écoute hors ligne (dossier privé de l'app, exclu des sauvegardes).
// Téléchargements un par un, à la qualité choisie ; en 4G / 5G seulement si c'est autorisé. Spotify n'est pas concerné
// (contenu protégé : l'écoute hors ligne se fait dans l'app Spotify). Port de OfflineStore.swift et OfflineScreens.swift.

class OfflineStore(context: Context, private val scope: CoroutineScope) {
    var index by mutableStateOf(OfflineIndex()); private set
    /** Titre en cours de téléchargement. */
    var downloading by mutableStateOf<Track?>(null); private set
    /** Progression du titre en cours (0…1) et nombre de titres terminés depuis le début de la série. */
    var progress by mutableStateOf(0.0); private set
    var doneInRun by mutableStateOf(0); private set
    /** Téléchargements en pause (réseau absent, 4G / 5G non autorisée) : raison affichée. */
    var pausedReason by mutableStateOf<String?>(null); private set
    /** Titres en échec pendant cette session (réessayés au prochain lancement ou par « Reprendre »). */
    val failed = mutableStateMapOf<String, String>()

    /** Adresse du flux à télécharger (fournie par l'app : connexion du titre, qualité hors ligne). */
    var fetch: suspend (Track) -> StreamSource = { throw SourceError.Unsupported }
    /** Nouvel identifiant d'un titre renuméroté par le serveur : recherche par le contenu. */
    var resolve: suspend (Track) -> Track? = { null }
    private val resolved = mutableSetOf<String>()
    /** Raison d'attendre (null = on peut télécharger). */
    var blocker: () -> String? = { null }
    /** Prévenu à chaque changement visible (rafraîchissement des menus). */
    var onChange: () -> Unit = {}
    private var worker: Job? = null
    private val dir = File(context.filesDir, "HorsLigne").apply { mkdirs() }
    private val indexFile = File(dir, "index.json")
    private val http = Http.client.newBuilder().readTimeout(60, TimeUnit.SECONDS).build()

    init {
        var idx = OfflineIndex.decode(runCatching { indexFile.readText() }.getOrNull())
        // Fichier disparu : titre de nouveau à télécharger.
        val missing = idx.entries.filter { (_, e) -> e.file != null && !File(dir, e.file!!).exists() }
        if (missing.isNotEmpty()) idx = idx.copy(entries = idx.entries + missing.mapValues { it.value.copy(file = null, size = 0) })
        index = idx
    }

    // MARK: - Lecture

    /** Fichier local d'un titre gardé (retrouvé par son contenu s'il a été renuméroté : il adopte le nouvel identifiant). */
    fun file(t: Track): File? {
        val key = index.entryKey(t) ?: return null
        val f = index.entries[key]?.file ?: return null
        if (key != t.id.key) index.adopt(t)?.let { index = it; save() }
        return File(dir, f)
    }

    fun isKept(t: Track): Boolean = index.entryKey(t)?.let { index.entries[it]?.file } != null
    fun isWanted(t: Track): Boolean = index.entryKey(t) != null

    /** Album ou playlist gardé, retrouvé par son nom s'il a été renuméroté (il adopte le nouvel identifiant). */
    fun group(id: ItemID, kind: OfflineIndex.Group.Kind, title: String): OfflineIndex.Group? {
        val had = index.group(id) != null
        val (idx, g) = index.adoptGroup(id, kind, title)
        if (g != null && !had) { index = idx; save() }
        return g
    }

    /** Album ou playlist gardé (même retrouvé par son nom), sans rien modifier : utilisable pendant l'affichage. */
    fun hasGroup(id: ItemID, kind: OfflineIndex.Group.Kind, title: String): Boolean =
        index.groups.any { it.id == id || (it.id.source == id.source && it.kind == kind && it.title.lowercase() == title.lowercase()) }

    val pendingCount: Int get() = index.pending.size

    // MARK: - Garder / retirer

    fun keep(tracks: List<Track>, group: OfflineIndex.Group? = null) {
        index = index.keep(tracks, group).first
        save(); onChange()
        resume()
    }

    fun remove(t: Track) {
        index.adopt(t)?.let { index = it }
        apply(index.removeTrack(t.id))
    }
    fun removeGroup(id: ItemID) = apply(index.removeGroup(id))
    fun removeSource(sourceID: String) = apply(index.removeSource(sourceID))
    fun removeAll() {
        worker?.cancel(); worker = null; downloading = null
        failed.clear()
        apply(index.removeAll())
    }

    private fun apply(r: Pair<OfflineIndex, List<String>>) {
        index = r.first
        r.second.forEach { File(dir, it).delete() }
        save(); onChange()
    }

    private fun save() {
        val text = index.encode()
        scope.launch(Dispatchers.IO) { runCatching { File(dir, "index.tmp").apply { writeText(text) }.renameTo(indexFile) } }
    }

    // MARK: - Téléchargements

    /** Lance (ou relance) la file : à l'ouverture, au retour du réseau, après « Garder ». */
    fun resume(retryFailed: Boolean = false) {
        if (retryFailed) failed.clear()
        if (worker?.isActive == true) return
        doneInRun = 0
        worker = scope.launch {
            try { work() } finally { worker = null; downloading = null; onChange() }
        }
    }

    private suspend fun work() {
        var limited = 0                                     // « trop de demandes » de suite
        while (coroutineScopeActive()) {
            val t = index.pending.firstOrNull { failed[it.id.key] == null } ?: run { pausedReason = null; return }
            blocker()?.let { pausedReason = it; onChange(); return }
            pausedReason = null
            downloading = t; progress = 0.0; onChange()
            var wait = 0L
            try {
                val (name, size) = download(t)
                if (index.isWanted(t.id)) index = index.completed(t.id, name, size)
                else File(dir, name).delete()               // retiré pendant le téléchargement
                doneInRun++; limited = 0
            } catch (e: CancellationException) {
                throw e
            } catch (e: SourceError.Unsupported) {
                index = index.drop(t.id)                    // format non téléchargeable (Spotify)
            } catch (e: SourceError.Unavailable) {
                index = index.drop(t.id)
            } catch (e: SourceError.RateLimited) {
                if (limited >= 3) { failed[t.id.key] = e.message ?: tr("trop de demandes") } else {
                    // Le service ralentit : on attend (1, 2 puis 4 min) et on reprend le même titre.
                    limited++
                    val minutes = 1 shl (limited - 1)
                    pausedReason = tr("le service limite les téléchargements : reprise dans {0} min", minutes)
                    wait = 60_000L * minutes
                }
            } catch (e: Exception) {
                if (t.id.key !in resolved) {
                    // Peut-être renuméroté par le serveur (fichiers déplacés) : recherche par le contenu, puis nouvel essai.
                    resolved += t.id.key
                    val r = resolve(t)
                    val adopted = if (r != null && r.id != t.id) index.adopt(r) else null
                    if (adopted != null) index = adopted else failed[t.id.key] = e.message ?: e.toString()
                } else failed[t.id.key] = e.message ?: e.toString()
            }
            downloading = null
            save(); onChange()
            if (wait > 0) delay(wait)
        }
    }

    private suspend fun coroutineScopeActive() = kotlin.coroutines.coroutineContext.isActive

    /** Titres en échec (encore voulus) avec la raison. */
    val failures: List<Pair<Track, String>> get() = index.pending.mapNotNull { t -> failed[t.id.key]?.let { t to it } }

    /** Télécharge un titre ; renvoie le nom du fichier et sa taille. */
    private suspend fun download(t: Track): Pair<String, Long> = when (val src = fetch(t)) {
        is StreamSource.Http -> {
            val b = Request.Builder().url(src.url)
            src.headers.forEach { (k, v) -> b.header(k, v) }
            val resp = try { http.newCall(b.build()).await() } catch (e: CancellationException) { throw e } catch (e: Exception) { throw SourceError.network(e) }
            resp.use { r ->
                SourceError.http(r.code)?.let { throw it }
                val body = r.body ?: throw SourceError.Message(tr("réponse vide"))
                val name = OfflineIndex.fileName(t.id, OfflineIndex.ext(r.header("Content-Type"), r.request.url.pathSegments.lastOrNull()))
                val target = File(dir, name)
                val total = body.contentLength()
                withContext(Dispatchers.IO) {
                    val tmp = File(dir, "$name.part")
                    body.byteStream().use { input ->
                        tmp.outputStream().use { out ->
                            val buf = ByteArray(64 * 1024)
                            var done = 0L
                            var lastReport = 0L
                            while (true) {
                                if (!isActive) throw CancellationException()
                                val n = input.read(buf)
                                if (n < 0) break
                                out.write(buf, 0, n)
                                done += n
                                if (total > 0 && done - lastReport > 256 * 1024) {
                                    lastReport = done
                                    val p = done.toDouble() / total
                                    withContext(Dispatchers.Main) { progress = p }
                                }
                            }
                        }
                    }
                    target.delete()
                    if (!tmp.renameTo(target)) throw SourceError.Message(tr("fichier non enregistré"))
                }
                name to target.length()
            }
        }
        is StreamSource.File -> {
            val from = File(src.path)
            val name = OfflineIndex.fileName(t.id, from.extension.ifEmpty { "mp3" })
            withContext(Dispatchers.IO) { from.copyTo(File(dir, name), overwrite = true) }
            name to File(dir, name).length()
        }
        is StreamSource.Remote, is StreamSource.Content -> throw SourceError.Unsupported
    }
}

// MARK: - Écrans « Sur le téléphone »

/** Ligne d'accueil « Sur le téléphone » (si des titres sont gardés ou en cours). */
fun AppModel.offlineHomeItem(): MenuItem? {
    if (offline.index.isEmpty) return null
    val kept = offline.index.keptTracks.size
    val d = offline.downloading
    val why = offline.pausedReason
    val sub = when {
        d != null -> tr("téléchargement {0}/{1} · {2}", offline.doneInRun + 1, offline.doneInRun + offline.pendingCount, d.displayTitle)
        why != null && offline.pendingCount > 0 -> tr("{0} en attente · {1}", offline.pendingCount, why)
        else -> if (kept > 1) tr("{0} titres · {1}", kept, formatBytes(offline.index.totalSize)) else tr("{0} titre · {1}", kept, formatBytes(offline.index.totalSize))
    }
    return MenuItem(tr("Sur le téléphone"), sub, chevron = true, icon = MenuIcon.Source(SourceKind.local), action = { push(offlineScreen()) })
}

fun AppModel.offlineScreen() = Screen(tr("Sur le téléphone"), build = {
    val idx = offline.index
    val tracks = idx.keptTracks
    val items = mutableListOf<MenuItem>()
    val d = offline.downloading
    if (d != null) {
        items += MenuItem("↓ ${d.displayTitle}", tr("téléchargement · encore {0} titre(s)", offline.pendingCount),
            if (offline.progress > 0) "${(offline.progress * 100).toInt()} %" else null)
    } else if (offline.pendingCount > 0) {
        val failed = offline.failures.size
        items += MenuItem(tr("{0} titre(s) en attente", offline.pendingCount),
            offline.pausedReason ?: if (failed > 0) tr("{0} en échec · appui court : réessayer", failed) else null,
            action = { offline.resume(retryFailed = true); top.refresh() })
    }
    if (offline.failures.isNotEmpty()) {
        items += MenuItem(tr("Échecs"), tr("raison de chaque échec"), "${offline.failures.size}", chevron = true, action = { push(offlineFailuresScreen()) })
    }
    if (tracks.isNotEmpty()) items += MenuItem(tr("⤮ Aléatoire"), detail = "${tracks.size}", action = { playAndShow(tracks.shuffled(), 0) })
    val albums = idx.groups.filter { it.kind == OfflineIndex.Group.Kind.album }.sortedBy { it.title.lowercase() }
    val playlists = idx.groups.filter { it.kind == OfflineIndex.Group.Kind.playlist }.sortedBy { it.title.lowercase() }
    if (albums.isNotEmpty()) items += MenuItem(tr("Albums"), detail = "${albums.size}", chevron = true, action = { push(offlineGroupsScreen(tr("Albums"), albums)) })
    if (playlists.isNotEmpty()) items += MenuItem(tr("Playlists"), detail = "${playlists.size}", chevron = true, action = { push(offlineGroupsScreen(tr("Playlists"), playlists)) })
    if (tracks.isNotEmpty()) items += MenuItem(tr("Morceaux"), detail = "${tracks.size}", chevron = true, action = { push(offlineTracksScreen(tr("Morceaux"), tracks)) })
    items += MenuItem(tr("Espace utilisé"), detail = formatBytes(idx.totalSize))
    items += MenuItem(tr("Tout retirer du téléphone"), tr("confirmation demandée"), action = {
        push(Screen(tr("Tout retirer ?"), build = {
            listOf(
                MenuItem(tr("Annuler"), action = { pop() }),
                MenuItem(tr("Retirer les {0} titres", idx.entries.size), action = { offline.removeAll(); popToRoot(); show(tr("Plus aucun titre sur le téléphone")) }),
            )
        }))
    })
    items
})

/** Titres en échec, avec la raison donnée par le service (début en sous-titre, texte complet à l'appui). */
fun AppModel.offlineFailuresScreen() = Screen(tr("Échecs"), build = {
    val list = offline.failures
    if (list.isEmpty()) listOf(MenuItem(tr("Plus aucun échec"))) else
        listOf(MenuItem(tr("Tout réessayer"), detail = "${list.size}", action = { offline.resume(retryFailed = true); pop() })) +
            list.map { (t, reason) ->
                MenuItem(t.displayTitle, reason, chevron = true, action = {
                    push(guideScreen(tr("Échec"), listOf(GuidePage(GuideSymbol.Warning, t.displayTitle, listOf(t.artist, reason).filter { it.isNotEmpty() })),
                        finishLabel = tr("Retour")) { pop() })
                })
            }
})

fun AppModel.offlineGroupsScreen(title: String, groups: List<OfflineIndex.Group>) = Screen(title, build = {
    groups.mapNotNull { g ->
        if (offline.index.group(g.id) == null) return@mapNotNull null        // retiré entre-temps
        val n = offline.index.tracks(g).size
        MenuItem(g.title, g.subtitle.ifEmpty { null }, if (n < g.trackKeys.size) "$n/${g.trackKeys.size}" else "$n", chevron = true, cover = g.cover,
            action = { push(offlineTracksScreen(g.title, offline.index.tracks(g))) }, longAction = { push(offlineGroupActions(g)) })
    }
})

fun AppModel.offlineTracksScreen(title: String, tracks: List<Track>) = Screen(title, build = {
    listOf(
        MenuItem(tr("▶ Tout lire"), detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
        MenuItem(tr("⤮ Aléatoire"), action = { playAndShow(tracks.shuffled(), 0) }),
    ) + tracks.mapIndexed { i, t ->
        MenuItem(t.displayTitle, t.artist, formatDuration(t.duration.toDouble()), action = { playAndShow(tracks, i) },
            longAction = { push(trackActionsScreen(t)) })
    }
})

fun AppModel.offlineGroupActions(g: OfflineIndex.Group) = Screen(g.title, build = {
    listOf(
        MenuItem(tr("▶ Lire"), action = { pop(); playAndShow(offline.index.tracks(g), 0) }),
        MenuItem(tr("✕ Retirer du téléphone"), action = { offline.removeGroup(g.id); pop(); show(tr("« {0} » retiré du téléphone", g.title)) }),
        MenuItem(tr("Annuler"), action = { pop() }),
    )
})

// MARK: - Actions (appui long)

/** « Garder sur le téléphone » / « Retirer du téléphone » pour un titre (pas Spotify). */
fun AppModel.offlineTrackAction(t: Track): MenuItem? {
    // Spotify : contenu protégé ; « Mes fichiers » : déjà sur le téléphone.
    if (connection(t.id.source)?.kind.let { it == SourceKind.spotify || it == SourceKind.local }) return null
    if (offline.isWanted(t)) {
        return MenuItem(tr("✕ Retirer du téléphone"), if (offline.isKept(t)) null else tr("téléchargement en attente"),
            action = { offline.remove(t); pop(); show(tr("Titre retiré du téléphone")) })
    }
    return MenuItem(tr("↓ Garder sur le téléphone"), tr("écoute sans réseau"), action = { keepOnPhone(listOf(t)); pop() })
}

/** Album ou playlist entier. */
fun AppModel.offlineGroupAction(c: Connection, id: ItemID, kind: OfflineIndex.Group.Kind, title: String, subtitle: String,
                                cover: CoverRef?, tracks: suspend () -> List<Track>): MenuItem? {
    if (c.kind == SourceKind.spotify || c.kind == SourceKind.local) return null
    if (offline.group(id, kind, title) != null) {
        return MenuItem(tr("✕ Retirer du téléphone"), action = { offline.removeGroup(id); pop(); show(tr("« {0} » retiré du téléphone", title)) })
    }
    return MenuItem(tr("↓ Garder sur le téléphone"), tr("écoute sans réseau"), action = {
        pop()
        scope.launch {
            try {
                val list = tracks()
                keepOnPhone(list, OfflineIndex.Group(id, kind, title, subtitle, cover, list.map { it.id.key }))
            } catch (e: Exception) { show(e.message ?: e.toString()) }
        }
    })
}

fun AppModel.keepOnPhone(tracks: List<Track>, group: OfflineIndex.Group? = null) {
    offline.keep(tracks, group)
    covers.prefetch((listOf(group?.cover) + tracks.map { it.cover }).filterNotNull())   // pochettes en cache pour le hors-ligne
    val n = tracks.size
    var msg = if (n == 1) tr("Titre gardé sur le téléphone") else tr("{0} titres gardés sur le téléphone", n)
    (offline.pausedReason ?: offline.blocker())?.let { msg += " ($it)" }
    show(msg)
}
