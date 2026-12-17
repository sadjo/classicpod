package me.sadjo.classicpod.core

import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import kotlin.math.roundToInt

// Connexion Spotify : API web de Spotify avec l'app Spotify de l'éditeur (« Client ID »), connexion OAuth avec PKCE
// (aucun secret dans l'app). Spotify ne fournit pas de flux audio : la lecture est confiée à l'app Spotify officielle,
// pilotée par l'API (Spotify Connect, compte Premium requis) ; ClassicPod affiche l'état.
// Port de ios/Sources/ClassicPodCore/SpotifySource.swift.

/** Jetons OAuth de Spotify (renouvelés automatiquement avec le jeton de rafraîchissement). */
class SpotifyAuth(
    val clientID: String,
    refreshToken: String,
    private val http: OkHttpClient = Http.client,
    /** Appelé quand Spotify renvoie un nouveau jeton de rafraîchissement (à ranger dans le coffre). */
    private val onRefresh: (String) -> Unit = {},
) {
    companion object {
        /** Schéma d'adresse de l'app (même valeur que l'édition App Store) : à déclarer dans les Redirect URI de l'app Spotify. */
        const val APP_SCHEME = "classicpod"
        const val REDIRECT_URI = "$APP_SCHEME://spotify"
        /** Accès « Business » accordé par Spotify (app ouverte à tous les comptes). */
        const val BUSINESS_ACCESS = false
        val scopes = listOf("user-library-read", "user-follow-read", "playlist-read-private", "playlist-read-collaborative",
                            "user-read-playback-state", "user-modify-playback-state", "user-read-private", "app-remote-control")
        /** Client ID de l'app Spotify de l'éditeur (renseigné à la compilation par l'app) ; null si absent. */
        @Volatile var bundledClientID: String? = null
            set(v) { field = v?.trim()?.takeIf { it.length >= 20 } }

        /** Page de connexion de Spotify (défi PKCE S256 calculé par l'app). */
        fun authorizeURL(clientID: String, challenge: String, state: String): String =
            "https://accounts.spotify.com/authorize?" + listOf(
                "client_id" to clientID, "response_type" to "code", "redirect_uri" to REDIRECT_URI,
                "code_challenge_method" to "S256", "code_challenge" to challenge, "state" to state,
                "scope" to scopes.joinToString(" "),
            ).joinToString("&") { (k, v) -> percentEncode(k) + "=" + percentEncode(v) }

        /** Échange le code de retour contre les jetons ; renvoie le jeton de rafraîchissement. */
        suspend fun exchange(code: String, verifier: String, clientID: String, http: OkHttpClient = Http.client): String {
            val j = tokenRequest(mapOf("grant_type" to "authorization_code", "code" to code, "redirect_uri" to REDIRECT_URI,
                                       "client_id" to clientID, "code_verifier" to verifier), http)
            return j.str("refresh_token").ifEmpty { throw SourceError.Message(tr("Spotify n'a pas renvoyé de jeton.")) }
        }

        internal suspend fun tokenRequest(form: Map<String, String>, http: OkHttpClient): JsonObject {
            val req = Request.Builder().url("https://accounts.spotify.com/api/token")
                .post(formEncode(form).toRequestBody("application/x-www-form-urlencoded".toMediaType())).build()
            val res = http.send(req)
            val j = parseObject(res.text)
            if (res.code == 400 || res.code == 401) {
                // invalid_grant : jeton révoqué ou expiré ; invalid_client : Client ID faux.
                if (j.str("error") == "invalid_client") throw SourceError.Message(tr("Client ID Spotify inconnu : vérifiez l'app sur developer.spotify.com."))
                throw SourceError.NeedsLogin
            }
            SourceError.http(res.code)?.let { throw it }
            return j
        }
    }

    @Volatile var refreshToken: String = refreshToken; private set
    private var access: String? = null
    private var expiry = 0L
    private val lock = Mutex()

    /** Jeton d'accès valide (renouvelé une minute avant son expiration). */
    suspend fun token(): String = lock.withLock {
        access?.let { if (System.currentTimeMillis() < expiry - 60_000) return it }
        val j = tokenRequest(mapOf("grant_type" to "refresh_token", "refresh_token" to refreshToken, "client_id" to clientID), http)
        val a = j.str("access_token").ifEmpty { throw SourceError.NeedsLogin }
        access = a
        expiry = System.currentTimeMillis() + (j.int("expires_in") ?: 3600) * 1000L
        val r = j.str("refresh_token")
        if (r.isNotEmpty() && r != refreshToken) { refreshToken = r; onRefresh(r) }
        a
    }
}

/** Journal des échanges avec Spotify (branché par l'app sur son journal). */
object SpotifyLog { @Volatile var write: (String) -> Unit = {} }

class SpotifyNoActiveDevice : Exception() {
    override val message: String get() = tr("Aucun appareil Spotify actif.")
}

/** Client de l'API web de Spotify. */
class SpotifyAPI(val auth: SpotifyAuth, private val http: OkHttpClient = Http.client) {

    /** Requête ; renvoie le JSON (vide pour 204). */
    suspend fun request(path: String, query: Map<String, String> = emptyMap(), method: String = "GET",
                        body: JsonElement? = null, retried: Boolean = false): JsonObject {
        var url = if (path.startsWith("https://")) path else "https://api.spotify.com/v1/$path"
        if (query.isNotEmpty()) {
            url += (if (url.contains('?')) "&" else "?") +
                query.entries.sortedBy { it.key }.joinToString("&") { percentEncode(it.key) + "=" + percentEncode(it.value) }
        }
        val b = Request.Builder().url(url).header("Authorization", "Bearer " + auth.token())
        when {
            body != null -> b.method(method, body.toString().toRequestBody("application/json".toMediaType()))
            method != "GET" -> b.method(method, ByteArray(0).toRequestBody())
        }
        val res = http.send(b.build())
        val code = res.code
        val j = parseObject(res.text)
        if (!path.startsWith("me/player") || method != "GET" || code != 200) {
            SpotifyLog.write("$method ${url.substringBefore('?')} → HTTP $code ${res.text.take(300)}")
        }
        val reason = j.obj("error")?.str("reason")
        if (code == 404 && reason == "NO_ACTIVE_DEVICE") throw SpotifyNoActiveDevice()
        if (code == 403 && reason == "PREMIUM_REQUIRED") throw SourceError.Message(tr("Spotify : la commande de l'app nécessite un compte Premium."))
        if (code == 401) throw SourceError.NeedsLogin
        if (code == 429) {
            // Quota de Spotify : une seule nouvelle tentative après le délai demandé (Retry-After, 5 s au plus).
            val wait = res.header("Retry-After")?.toDoubleOrNull() ?: 2.0
            if (!retried && wait <= 5) {
                delay((maxOf(1.0, wait) * 1000).toLong())
                return request(path, query, method, body, retried = true)
            }
            val d = when {
                wait >= 5400 -> "${(wait / 3600).roundToInt()} h"
                wait >= 120 -> "${(wait / 60).roundToInt()} min"
                else -> "${wait.toInt()} s"
            }
            throw SourceError.Message(if (wait > 5) tr("Spotify limite les requêtes de ClassicPod : réessayez dans {0}.", d)
                                      else tr("Spotify : trop de requêtes, réessayez dans un instant."))
        }
        if (code !in 200..299) {
            val msg = j.obj("error")?.str("message").orEmpty()
            if (code >= 500) throw SourceError.Server(code)
            throw SourceError.Message(tr("Spotify : {0}", msg.ifEmpty { "HTTP $code" }))
        }
        return j
    }

    /** Liste paginée (« items » + « next »), jusqu'à `max` éléments. */
    suspend fun paged(path: String, query: Map<String, String> = emptyMap(), key: String? = null, max: Int = 2000): List<JsonObject> {
        val all = mutableListOf<JsonObject>()
        var next: String? = path
        var q = query
        while (next != null && all.size < max) {
            val n: String = next
            val r = try {
                request(n, q)
            } catch (e: SourceError.Message) {
                if (e.text.contains("Invalid limit") && n == path && q["limit"] != "10") {
                    // Plafond abaissé par Spotify (apps au niveau Personal, 2026) : même demande par pages de 10.
                    SpotifyLog.write("$path : limite ${q["limit"]} refusée, nouvel essai par 10")
                    q = q + ("limit" to "10"); continue
                }
                throw e
            }
            val page = key?.let { r.obj(it) } ?: r
            all += page.objects("items")
            next = page.str("next").ifEmpty { null }
            q = emptyMap()                                       // « next » contient déjà les paramètres
        }
        return all
    }
}

/**
 * Connexion Spotify : artistes suivis, albums enregistrés, titres likés, playlists, recherche.
 * Lecture : StreamSource.Remote (l'app Spotify joue, ClassicPod la pilote).
 */
class SpotifySource(override val id: String, auth: SpotifyAuth) : MusicSource {
    override val kind = SourceKind.spotify
    val api = SpotifyAPI(auth)

    /** Client ID de l'app Spotify utilisée par cette connexion. */
    val clientID: String get() = api.auth.clientID
    suspend fun accessToken(): String = api.auth.token()

    companion object {
        fun image(v: JsonElement?): String? {
            val imgs = v.objects()
            // La plus proche de 300 px (les images sont triées de la plus grande à la plus petite).
            val pick = imgs.firstOrNull { (it.int("width") ?: 640) <= 640 } ?: imgs.firstOrNull()
            return pick?.str("url")?.ifEmpty { null }
        }
        /** Message de quota de requêtes dépassé (textes de request(), dans la langue de l'interface). */
        fun isQuotaMessage(text: String): Boolean {
            if (text == tr("Spotify : trop de requêtes, réessayez dans un instant.")) return true
            val start = tr("Spotify limite les requêtes de ClassicPod : réessayez dans {0}.", "\u0000").substringBefore('\u0000')
            return start.isNotEmpty() && text.startsWith(start)
        }
        val EDITORIAL_MESSAGE: String get() = tr("Playlist créée par Spotify : son contenu n'est pas accessible aux apps tierces (règle de Spotify). Appui long : l'ouvrir dans l'app Spotify.")
    }

    fun artist(a: JsonObject): ArtistItem {
        val name = a.str("name")
        return ArtistItem(ItemID(id, a.str("id")), name, CoverRef(id, CoverRef.Kind.artist, a.str("id"), name, image(a["images"])))
    }

    fun album(a: JsonObject): AlbumItem {
        val title = a.str("name")
        val artist = a.objects("artists").firstOrNull()?.str("name") ?: ""
        return AlbumItem(ItemID(id, a.str("id")), title, artist, a.str("release_date").take(4).toIntOrNull(),
                         CoverRef(id, CoverRef.Kind.album, a.str("id"), title, image(a["images"])))
    }

    /** Titre ; `album` : objet album quand la réponse ne le contient pas (titres d'un album). */
    fun track(t: JsonObject, album: JsonObject? = null): Track {
        val a = t.obj("album") ?: album ?: JsonObject(emptyMap())
        val artists = t.objects("artists").map { it.str("name") }
        return Track(ItemID(id, t.str("id")), t.str("name"), artists.joinToString(", "), a.str("name"), artists.firstOrNull() ?: "",
            t.int("track_number") ?: 0, t.int("disc_number") ?: 0, (t.int("duration_ms") ?: 0) / 1000,
            cover = CoverRef(id, CoverRef.Kind.album, a.str("id"), a.str("name"), image(a["images"])),
            explicit = if (t["explicit"].bool() == true) true else null)
    }

    override suspend fun check() { api.request("me") }

    override suspend fun artists(): List<ArtistItem> {
        // Artistes suivis : pagination par curseur (« after »).
        val all = mutableListOf<ArtistItem>()
        var next: String? = "me/following"
        var q = mapOf("type" to "artist", "limit" to "50")
        while (next != null && all.size < 2000) {
            val r = api.request(next, q).obj("artists") ?: JsonObject(emptyMap())
            all += r.objects("items").map(::artist)
            next = r.str("next").ifEmpty { null }; q = emptyMap()
        }
        return all.sortedLocalized { it.name }
    }

    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?): List<AlbumItem> {
        if (artist != null) {
            // 50 albums au plus (quota de requêtes partagé ; pages de 10 si Spotify refuse 50).
            return api.paged("artists/${artist.id.raw}/albums", mapOf("include_groups" to "album,single,compilation", "limit" to "50"), max = 50)
                .map(::album).sortedByDescending { it.year ?: 0 }
        }
        return api.paged("me/albums", mapOf("limit" to "50")).mapNotNull { it.obj("album")?.let(::album) }.sortedLocalized { it.title }
    }

    override suspend fun tracks(album: AlbumItem): List<Track> {
        val al = api.request("albums/${album.id.raw}")
        val tr = al.obj("tracks")
        val tracks = (tr?.objects("items") ?: emptyList()).map { track(it, al) }.toMutableList()
        tr?.str("next")?.ifEmpty { null }?.let { next -> tracks += api.paged(next).map { track(it, al) } }   // album de plus de 50 titres
        return tracks
    }

    /** Artiste : ses titres trouvés par la recherche de Spotify, 30 au plus ; sans filtre : les titres likés. */
    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track> {
        if (artist != null) {
            val found = mutableListOf<Track>()
            for (offset in 0 until 30 step 10) {
                val r = api.request("search", mapOf("q" to "artist:\"${artist.name}\"", "type" to "track", "limit" to "10",
                                                    "offset" to "$offset")).obj("tracks") ?: JsonObject(emptyMap())
                // Titres de cet artiste seulement (la recherche par nom ramène parfois des homonymes).
                found += r.objects("items").filter { t -> t.objects("artists").any { it.str("id") == artist.id.raw } }.map { track(it) }
                if (r.str("next").isEmpty()) break
            }
            return found
        }
        return api.paged("me/tracks", mapOf("limit" to "50")).mapNotNull { it.obj("track")?.let { t -> track(t) } }
    }

    override suspend fun playlists(): List<PlaylistItem> =
        api.paged("me/playlists", mapOf("limit" to "50"), max = 500).map { p ->
            val name = p.str("name")
            val count = p.obj("tracks")?.int("total") ?: p.obj("items")?.int("total")
            // Playlists créées par Spotify (éditoriales, Daily Mix…) : leur contenu est refusé aux apps tierces.
            val editorial = p.obj("owner")?.str("id") == "spotify"
            PlaylistItem(ItemID(id, p.str("id")), name, count, if (editorial) tr("ÉDITO") else "SPOTIFY", false,
                if (editorial) EDITORIAL_MESSAGE else tr("Playlist Spotify : à modifier dans l'app Spotify"),
                CoverRef(id, CoverRef.Kind.playlist, p.str("id"), name, image(p["images"])))
        }

    override suspend fun tracks(playlist: PlaylistItem): List<Track> = try {
        // Adresse actuelle (2026) ; l'ancienne « /tracks » est refusée aux apps en mode développement.
        try { playlistTracks(playlist, "items") } catch (e: SourceError.Message) {
            if (e.text.contains("HTTP 404") || e.text.contains("Forbidden")) playlistTracks(playlist, "tracks") else throw e
        }
    } catch (e: SourceError.Message) {
        if (playlist.badge == tr("ÉDITO") && (e.text.contains("Forbidden") || e.text.contains("HTTP 40"))) throw SourceError.Message(EDITORIAL_MESSAGE)
        throw e
    }

    private suspend fun playlistTracks(p: PlaylistItem, endpoint: String): List<Track> =
        api.paged("playlists/${p.id.raw}/$endpoint", mapOf("limit" to "100"), max = 3000).mapNotNull { e ->
            val t = e.obj("item") ?: e.obj("track") ?: return@mapNotNull null
            if (t.str("type") == "episode" || t.str("id").isEmpty()) null else track(t)
        }

    override suspend fun search(query: String): SearchResults {
        // Recherche : 10 résultats au plus par type depuis février 2026.
        val r = api.request("search", mapOf("q" to query, "type" to "artist,album,track", "limit" to "10"))
        fun items(k: String) = r.obj(k)?.objects("items") ?: emptyList()
        return SearchResults(items("artists").map(::artist), items("albums").map(::album), items("tracks").map { track(it) })
    }

    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource = StreamSource.Remote("spotify:track:" + track.id.raw)

    override suspend fun coverURLs(cover: CoverRef): List<String> = emptyList()

    // MARK: - Pilotage de l'app Spotify (Spotify Connect)

    /** État de lecture de l'app Spotify. */
    data class PlaybackState(val trackURI: String?, val progress: Double, val duration: Double, val playing: Boolean, val deviceName: String?)

    data class Device(val id: String, val name: String, val type: String, val active: Boolean)

    suspend fun playbackState(): PlaybackState? {
        val r = api.request("me/player")
        if (r.isEmpty()) return null
        val item = r.obj("item") ?: JsonObject(emptyMap())
        return PlaybackState(item.str("uri").ifEmpty { null }, (r.int("progress_ms") ?: 0) / 1000.0,
            (item.int("duration_ms") ?: 0) / 1000.0, r["is_playing"].bool() ?: false, r.obj("device")?.str("name")?.ifEmpty { null })
    }

    /** Appareils Spotify disponibles. */
    suspend fun devices(): List<Device> =
        api.request("me/player/devices").objects("devices").map { Device(it.str("id"), it.str("name"), it.str("type"), it["is_active"].bool() ?: false) }

    /** Lance une liste de titres à partir d'une position, sur l'appareil donné (sinon l'appareil actif). */
    suspend fun play(uris: List<String>, offset: Int, positionMs: Int = 0, device: String? = null) {
        val body = buildJsonObject {
            put("uris", JsonArray(uris.map { JsonPrimitive(it) }))
            put("offset", buildJsonObject { put("position", offset) })
            put("position_ms", positionMs)
        }
        api.request("me/player/play", device?.let { mapOf("device_id" to it) } ?: emptyMap(), "PUT", body)
    }

    /** Bascule la lecture vers un appareil (et la lance). */
    suspend fun transfer(device: String) {
        api.request("me/player", method = "PUT", body = buildJsonObject {
            put("device_ids", JsonArray(listOf(JsonPrimitive(device)))); put("play", true)
        })
    }
    suspend fun resume() { api.request("me/player/play", method = "PUT") }
    suspend fun pause() { api.request("me/player/pause", method = "PUT") }
    suspend fun next() { api.request("me/player/next", method = "POST") }
    suspend fun previous() { api.request("me/player/previous", method = "POST") }
    suspend fun seek(seconds: Double) { api.request("me/player/seek", mapOf("position_ms" to (seconds * 1000).toInt().toString()), "PUT") }
    suspend fun setShuffle(on: Boolean) { api.request("me/player/shuffle", mapOf("state" to on.toString()), "PUT") }
    /** off, context (tout), track (titre). */
    suspend fun setRepeat(mode: String) { api.request("me/player/repeat", mapOf("state" to mode), "PUT") }
}
