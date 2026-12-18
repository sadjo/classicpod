package me.sadjo.classicpod

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.ArtistItem
import me.sadjo.classicpod.core.AudioStationSource
import me.sadjo.classicpod.core.GenreItem
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.MusicSource
import me.sadjo.classicpod.core.PlaylistItem
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.Track
import java.io.File
import java.security.MessageDigest
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.cancellation.CancellationException
import kotlin.coroutines.coroutineContext

// Données des écrans gardées en mémoire et sur le téléphone (cache/ecrans) : un écran déjà vu s'affiche tout de suite
// avec sa dernière version connue, puis se met à jour en arrière-plan. Port de DataCache.swift.

class DataCache(context: Context) {
    class Entry(val text: String, val date: Long)
    private val memory = HashMap<String, Entry>()
    private val dir = File(context.cacheDir, "ecrans").apply { mkdirs() }

    private fun file(key: String) = File(dir, MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).joinToString("") { "%02x".format(it) })

    fun get(key: String): Entry? {
        memory[key]?.let { return it }
        val f = file(key)
        if (!f.exists()) return null
        val e = runCatching { Entry(f.readText(), f.lastModified()) }.getOrNull() ?: return null
        memory[key] = e
        return e
    }

    suspend fun set(key: String, text: String) {
        memory[key] = Entry(text, System.currentTimeMillis())
        val f = file(key)
        withContext(Dispatchers.IO) { runCatching { f.writeText(text) } }
    }

    fun clear() {
        memory.clear()
        dir.listFiles()?.forEach { it.delete() }
    }
}

/**
 * Mode de chargement en cours (valeur du contexte de la coroutine) :
 * - cacheFirst : premier affichage d'un écran, la version en cache suffit (une mise à jour suivra) ;
 * - prefetch : chargement anticipé (ligne survolée), rien à faire si le cache a moins d'une minute.
 * `stale` est levé quand la version en cache affichée mérite une mise à jour.
 */
class LoadFlags(val cacheFirst: Boolean = false, val prefetch: Boolean = false) : AbstractCoroutineContextElement(Key) {
    companion object Key : CoroutineContext.Key<LoadFlags>
    @Volatile var stale = false
}

/** Donnée d'écran avec cache (la clé commence par l'identifiant de la connexion). */
suspend fun <T> AppModel.cached(key: String, ser: KSerializer<T>, fetch: suspend () -> T): T {
    val flags = coroutineContext[LoadFlags]
    // « Mes fichiers » : listes calculées sur le téléphone, toujours à jour (pas de cache).
    if (connections.any { it.kind == SourceKind.local && key.startsWith(it.cacheKey + "|") }) return fetch()
    // Spotify : quota de requêtes par compte et par jour ; ses listes changent peu : gardées une heure.
    val spotify = connections.any { it.kind == SourceKind.spotify && key.startsWith(it.cacheKey + "|") }
    var kept: T? = null
    dataCache.get(key)?.let { e ->
        val v = runCatching { Http.json.decodeFromString(ser, e.text) }.getOrNull() ?: return@let
        kept = v
        val age = System.currentTimeMillis() - e.date
        if (flags?.prefetch == true && age < 60_000) return v
        if (spotify && age < 3_600_000) return v
        if (flags?.cacheFirst == true) {
            if (age > 15_000) flags.stale = true       // moins de 15 s (ex. chargé à l'avance) : à jour
            return v
        }
    }
    val v = try { fetch() } catch (e: SourceError.Message) {
        // Quota de Spotify dépassé : dernière version gardée plutôt qu'une erreur.
        if (spotify && SpotifySource.isQuotaMessage(e.text)) kept?.let { return it }
        throw e
    }
    dataCache.set(key, withContext(Dispatchers.Default) { Http.json.encodeToString(ser, v) })
    return v
}

/** Charge à l'avance (en arrière-plan) la donnée d'un écran que l'on va peut-être ouvrir. */
fun AppModel.warm(op: suspend () -> Unit) {
    scope.launch(LoadFlags(prefetch = true)) { runCatching { op() } }
}

/**
 * Appel à une connexion (hors du fil principal) ; session refusée → connexion à refaire.
 * Erreur réseau : une seconde tentative 0,8 s plus tard, puis erreur.
 */
suspend fun <T> AppModel.call(c: Connection, op: suspend (MusicSource) -> T): T {
    val prefetch = coroutineContext[LoadFlags]?.prefetch == true
    suspend fun once(): T = withContext(Dispatchers.Default) { op(c.source) }
    return try {
        once()
    } catch (e: CancellationException) {
        throw e
    } catch (e: SourceError.NeedsLogin) {
        sessionLost(c); throw e
    } catch (e: SourceError) {
        if (!e.isNetwork || prefetch) throw e
        delay(800)
        try {
            once().also { if (c.health != Health.Ok) c.health = Health.Ok }
        } catch (e2: SourceError.NeedsLogin) { sessionLost(c); throw e2 }
    }
}

private val artistsSer = ListSerializer(ArtistItem.serializer())
private val albumsSer = ListSerializer(AlbumItem.serializer())
private val tracksSer = ListSerializer(Track.serializer())
private val genresSer = ListSerializer(GenreItem.serializer())
private val playlistsSer = ListSerializer(PlaylistItem.serializer())

// MARK: - Données d'une connexion (mêmes fonctions pour tous les services)

suspend fun AppModel.dArtists(c: Connection) = cached("${c.cacheKey}|artists", artistsSer) { call(c) { it.artists() } }

suspend fun AppModel.dAlbums(c: Connection, artist: ArtistItem? = null, genre: GenreItem? = null) =
    cached("${c.cacheKey}|albums|${artist?.id?.raw ?: ""}|${genre?.id?.raw ?: ""}", albumsSer) { call(c) { it.albums(artist, genre) } }

suspend fun AppModel.dAlbumTracks(c: Connection, al: AlbumItem) =
    cached("${c.cacheKey}|album|${al.id.raw}", tracksSer) { call(c) { it.tracks(al) } }

suspend fun AppModel.dTracks(c: Connection, artist: ArtistItem? = null, genre: GenreItem? = null) =
    cached("${c.cacheKey}|tracks|${artist?.id?.raw ?: ""}|${genre?.id?.raw ?: ""}", tracksSer) { call(c) { it.tracks(artist, genre) } }

suspend fun AppModel.dGenres(c: Connection) = cached("${c.cacheKey}|genres", genresSer) { call(c) { it.genres() } }

suspend fun AppModel.dPlaylists(c: Connection) = cached("${c.cacheKey}|playlists", playlistsSer) { call(c) { it.playlists() } }

suspend fun AppModel.dPlaylistTracks(c: Connection, p: PlaylistItem) =
    cached("${c.cacheKey}|playlist|${p.id.raw}", tracksSer) { call(c) { it.tracks(p) } }

/** Ouvre les connexions HTTPS (démarrage, retour au premier plan) : la première requête n'attend plus la poignée de main. */
fun AppModel.warmConnections() {
    checkAll()
    offline.resume()                       // titres « Sur le téléphone » encore à télécharger
    checkFavorites()                       // favoris disparus ou renumérotés
    for (c in connections.filter { it.connected && it.kind != SourceKind.local }) {
        (c.source as? AudioStationSource)?.let { src -> scope.launch(Dispatchers.IO) { src.client.warmUp() } }
        warm { dPlaylists(c) }
    }
}
