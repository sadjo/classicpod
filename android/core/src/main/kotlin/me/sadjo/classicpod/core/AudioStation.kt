package me.sadjo.classicpod.core

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URI

// Client de l'API web de DSM pour Audio Station (https://<NAS>/webapi/…).
// Chemins et versions découverts par SYNO.API.Info ; session « AudioStation » (paramètre _sid).
// Port de ios/Sources/ClassicPodCore/AudioStationClient.swift, Models.swift et AudioStationSource.swift.

/** Journal de diagnostic (erreurs de l'API, sans la session) : branché par l'app sur son journal. */
object AudioStationLog { @Volatile var write: (String) -> Unit = {} }

/** Erreurs d'Audio Station. Message calculé à la lecture (traduit dans la langue de l'interface). */
sealed class AudioStationError : Exception() {
    /** Code de vérification (double authentification) demandé. */
    data object OtpRequired : AudioStationError()
    data object WrongOTP : AudioStationError()
    data object WrongCredentials : AudioStationError()
    data object AccountDisabled : AudioStationError()
    data object PermissionDenied : AudioStationError()
    data object IpBlocked : AudioStationError()
    /** Session expirée ou inconnue : reconnexion nécessaire. */
    data object NotLoggedIn : AudioStationError()
    data object BadAddress : AudioStationError()
    data class Http(val code: Int) : AudioStationError()
    data class Api(val api: String, val code: Int) : AudioStationError()
    data class Decoding(val detail: String) : AudioStationError()

    override val message: String get() = when (this) {
        OtpRequired -> tr("Code de vérification demandé.")
        WrongOTP -> tr("Code de vérification incorrect.")
        WrongCredentials -> tr("Identifiant ou mot de passe incorrect.")
        AccountDisabled -> tr("Ce compte DSM est désactivé.")
        PermissionDenied -> tr("Ce compte n'a pas accès à Audio Station.")
        IpBlocked -> tr("Adresse IP bloquée par DSM (trop d'échecs).")
        NotLoggedIn -> tr("Session expirée : reconnexion nécessaire.")
        BadAddress -> tr("Adresse du serveur invalide.")
        is Http -> tr("Le serveur a répondu HTTP {0}.", code)
        is Api -> tr("Erreur {0} de {1}.", code, api)
        is Decoding -> tr("Réponse inattendue : {0}", detail)
    }

    companion object {
        /** Codes d'erreur de SYNO.API.Auth. */
        fun auth(code: Int): AudioStationError = when (code) {
            400 -> WrongCredentials
            401 -> AccountDisabled
            402 -> PermissionDenied
            403, 406 -> OtpRequired
            404 -> WrongOTP
            407 -> IpBlocked
            else -> Api("SYNO.API.Auth", code)
        }
    }
}

// MARK: - Modèles renvoyés par l'API Audio Station (SYNO.AudioStation.*)

@Serializable
data class Artist(val name: String = "") {
    val displayName: String get() = name.ifEmpty { tr("Artiste inconnu") }
}

@Serializable
data class Genre(val name: String = "") {
    val displayName: String get() = name.ifEmpty { tr("Genre inconnu") }
}

@Serializable
data class Album(
    val name: String = "",
    val artist: String? = null,
    @SerialName("album_artist") val albumArtist: String? = null,
    @SerialName("display_artist") val displayArtist: String? = null,
    val year: Int? = null,
) {
    val displayName: String get() = name.ifEmpty { tr("Album inconnu") }
    /** Artiste à afficher et à utiliser comme filtre « album_artist ». */
    val mainArtist: String get() = listOfNotNull(albumArtist, displayArtist, artist).firstOrNull { it.isNotEmpty() } ?: ""
}

@Serializable
data class SongTag(
    val album: String? = null,
    @SerialName("album_artist") val albumArtist: String? = null,
    val artist: String? = null,
    val genre: String? = null,
    val track: Int? = null,
    val disc: Int? = null,
    val year: Int? = null,
)

@Serializable
data class SongAudio(val duration: Int? = null, val bitrate: Int? = null, val codec: String? = null,
                     val container: String? = null, val filesize: Long? = null)

@Serializable
data class SongRating(val rating: Int? = null)

@Serializable
data class SongAdditional(
    @SerialName("song_tag") val songTag: SongTag? = null,
    @SerialName("song_audio") val songAudio: SongAudio? = null,
    @SerialName("song_rating") val songRating: SongRating? = null,
)

@Serializable
data class Song(val id: String, val title: String = "", val path: String? = null, val additional: SongAdditional? = null) {
    val displayTitle: String
        get() = title.ifEmpty { path?.split('/')?.lastOrNull { it.isNotEmpty() } ?: tr("Sans titre") }
    val artist: String get() = additional?.songTag?.artist ?: additional?.songTag?.albumArtist ?: ""
    val album: String get() = additional?.songTag?.album ?: ""
    val albumArtist: String get() = additional?.songTag?.albumArtist ?: ""
    val track: Int get() = additional?.songTag?.track ?: 0
    val disc: Int get() = additional?.songTag?.disc ?: 0
    val duration: Int get() = additional?.songAudio?.duration ?: 0
    val rating: Int get() = additional?.songRating?.rating ?: 0
}

@Serializable
data class PlaylistAdditional(val songs: List<Song>? = null, @SerialName("songs_total") val songsTotal: Int? = null)

@Serializable
data class Playlist(
    val id: String,
    val name: String = "",
    /** "personal" ou "shared". */
    val library: String? = null,
    /** "normal" ou "smart" (intelligente : non modifiable). */
    val type: String? = null,
    val additional: PlaylistAdditional? = null,
) {
    val isShared: Boolean get() = library == "shared"
    val isSmart: Boolean get() = type == "smart"
    /** Liste prédéfinie d'Audio Station (« Morceaux partagés ») : lisible, mais ni modifiée ni supprimée. */
    val isPredefined: Boolean get() = id == SHARED_SONGS_ID
    val songs: List<Song> get() = additional?.songs ?: emptyList()

    companion object { const val SHARED_SONGS_ID = "playlist_personal_normal/__SYNO_AUDIO_SHARED_SONGS__" }
}

/** Résultat paginé d'une liste. */
data class Page<T>(val items: List<T>, val offset: Int, val total: Int) {
    val hasMore: Boolean get() = offset + items.size < total
}

data class SearchResult(val artists: List<Artist> = emptyList(), val albums: List<Album> = emptyList(), val songs: List<Song> = emptyList())

data class LoginResult(val sid: String, /** Jeton d'appareil (« Se souvenir de ce téléphone »). */ val deviceID: String?)

private val songComparator = compareBy<Song>({ it.disc }, { it.track }, { it.displayTitle })

class AudioStationClient(
    val baseURL: String,
    @Volatile var sid: String? = null,
    /** Bibliothèque interrogée : "all" = personnelle + partagée. */
    @Volatile var library: String = "all",
    private val http: OkHttpClient = Http.client,
) {
    private data class ApiInfo(val path: String, val max: Int)
    @Volatile private var apis: Map<String, ApiInfo> = emptyMap()
    private val discovering = Mutex()

    companion object {
        /**
         * Normalise une adresse saisie : https:// ajouté si absent, barre finale retirée.
         * http:// n'est accepté que pour une adresse locale (192.168.x.x, 10.x.x.x, 172.16-31.x.x, *.local, localhost).
         */
        fun normalize(raw: String): String? {
            var v = raw.trim().trimEnd('/')
            if (v.isEmpty()) return null
            if (!v.lowercase().startsWith("http://") && !v.lowercase().startsWith("https://")) v = "https://$v"
            val uri = runCatching { URI(v) }.getOrNull() ?: return null
            val host = uri.host ?: return null
            if (!host.contains('.') && host != "localhost") return null
            if (uri.scheme.equals("http", true) && !isLocal(host)) return null
            return v
        }

        fun isLocal(host: String): Boolean {
            if (host == "localhost" || host.endsWith(".local")) return true
            val p = host.split('.').mapNotNull { it.toIntOrNull() }
            if (p.size != 4) return false
            return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && p[1] in 16..31)
        }

        const val SONG_ADDITIONAL = "song_tag,song_audio,song_rating"
        val formEncode: (Map<String, String>) -> String = ::formEncode
    }

    // MARK: - Découverte des API

    /** Interroge SYNO.API.Info (public) : chemins et versions de SYNO.API.Auth et SYNO.AudioStation.*. */
    suspend fun discover() {
        if (apis.isNotEmpty()) return
        discovering.withLock {
            if (apis.isNotEmpty()) return
            val url = makeURL("query.cgi", mapOf("api" to "SYNO.API.Info", "version" to "1", "method" to "query",
                                                 "query" to "SYNO.API.Auth,SYNO.AudioStation."))
            val data = fetch(url, "SYNO.API.Info").obj() ?: JsonObject(emptyMap())
            val found = data.mapNotNull { (k, v) ->
                val o = v.obj() ?: return@mapNotNull null
                k to ApiInfo(o.str("path"), o.int("maxVersion") ?: o.int("max_version") ?: 1)
            }.toMap()
            if (found["SYNO.AudioStation.Song"] == null) throw AudioStationError.Decoding(tr("Audio Station n'est pas installé sur ce NAS"))
            apis = found
        }
    }

    /** Ouvre (ou garde ouverte) la connexion HTTPS : requête légère, résultat ignoré. */
    suspend fun warmUp() {
        runCatching {
            http.send(Request.Builder().url(makeURL("query.cgi", mapOf("api" to "SYNO.API.Info", "version" to "1",
                "method" to "query", "query" to "SYNO.API.Auth"))).build())
        }
    }

    /** Vérifie qu'une adresse répond comme un DSM avec Audio Station (sans connexion). */
    suspend fun check() { apis = emptyMap(); discover() }

    // MARK: - Connexion

    suspend fun login(account: String, password: String, otp: String? = null, deviceID: String? = null,
                      rememberDevice: Boolean = true, deviceName: String = "ClassicPod (Android)"): LoginResult {
        discover()
        val auth = apis["SYNO.API.Auth"] ?: ApiInfo("entry.cgi", 6)
        val form = mutableMapOf("api" to "SYNO.API.Auth", "version" to minOf(auth.max, 6).toString(), "method" to "login",
            "account" to account, "passwd" to password, "session" to "AudioStation", "format" to "sid")
        if (!otp.isNullOrEmpty()) {
            form["otp_code"] = otp
            if (rememberDevice) { form["enable_device_token"] = "yes"; form["device_name"] = deviceName }
        }
        if (!deviceID.isNullOrEmpty()) { form["device_id"] = deviceID; form["device_name"] = deviceName }
        val req = Request.Builder().url(makeURL(auth.path, emptyMap()))
            .post(formEncode(form).toRequestBody("application/x-www-form-urlencoded".toMediaType())).build()
        val env = parseObject(sendChecked(req).text)
        if (env["success"].bool() != true) throw AudioStationError.auth(env.obj("error")?.int("code") ?: 0)
        val d = env.obj("data") ?: throw AudioStationError.Decoding(tr("connexion sans données"))
        val newSid = d.str("sid").ifEmpty { throw AudioStationError.Decoding(tr("connexion sans session")) }
        sid = newSid
        val did = d.str("did").ifEmpty { d.str("device_id") }.ifEmpty { null }
        return LoginResult(newSid, did ?: deviceID)
    }

    suspend fun logout() {
        val s = sid ?: return
        val auth = apis["SYNO.API.Auth"] ?: ApiInfo("entry.cgi", 6)
        runCatching {
            http.send(Request.Builder().url(makeURL(auth.path, mapOf("api" to "SYNO.API.Auth", "version" to "6",
                "method" to "logout", "session" to "AudioStation", "_sid" to s))).build())
        }
        sid = null
    }

    // MARK: - Bibliothèque

    private fun <T> page(d: JsonObject, key: String, ser: KSerializer<T>, offset: Int): Page<T> {
        val items = runCatching { Http.json.decodeFromJsonElement(ListSerializer(ser), d[key] ?: kotlinx.serialization.json.JsonArray(emptyList())) }
            .getOrElse { throw AudioStationError.Decoding("$key : ${it.message}") }
        return Page(items, d.int("offset") ?: offset, d.int("total") ?: items.size)
    }

    suspend fun artists(offset: Int = 0, limit: Int = 5000): Page<Artist> {
        val d = call("SYNO.AudioStation.Artist", "list", mapOf("library" to library, "offset" to "$offset", "limit" to "$limit",
            "sort_by" to "name", "sort_direction" to "ASC"))
        return page(d, "artists", Artist.serializer(), offset)
    }

    suspend fun albums(artist: String? = null, genre: String? = null, offset: Int = 0, limit: Int = 5000,
                       sortBy: String = "name"): Page<Album> {
        val p = mutableMapOf("library" to library, "offset" to "$offset", "limit" to "$limit", "sort_by" to sortBy, "sort_direction" to "ASC")
        artist?.let { p["artist"] = it }
        genre?.let { p["genre"] = it }
        return page(call("SYNO.AudioStation.Album", "list", p), "albums", Album.serializer(), offset)
    }

    suspend fun genres(offset: Int = 0, limit: Int = 5000): Page<Genre> {
        val d = call("SYNO.AudioStation.Genre", "list", mapOf("library" to library, "offset" to "$offset", "limit" to "$limit",
            "sort_by" to "name", "sort_direction" to "ASC"))
        return page(d, "genres", Genre.serializer(), offset)
    }

    /** Morceaux, filtrés par album (+ artiste de l'album), artiste ou genre. */
    suspend fun songs(album: Album? = null, artist: String? = null, genre: String? = null, offset: Int = 0, limit: Int = 5000): Page<Song> {
        val p = mutableMapOf("library" to library, "offset" to "$offset", "limit" to "$limit", "additional" to SONG_ADDITIONAL)
        if (album != null) {
            p["album"] = album.name
            if (album.mainArtist.isNotEmpty()) p["album_artist"] = album.mainArtist
            p["sort_by"] = "track"; p["sort_direction"] = "ASC"
        } else {
            p["sort_by"] = "title"; p["sort_direction"] = "ASC"
        }
        artist?.let { p["artist"] = it }
        genre?.let { p["genre"] = it }
        val r = page(call("SYNO.AudioStation.Song", "list", p), "songs", Song.serializer(), offset)
        return if (album != null) r.copy(items = r.items.sortedWith(songComparator)) else r
    }

    suspend fun playlists(): List<Playlist> {
        val d = call("SYNO.AudioStation.Playlist", "list", mapOf("library" to library, "offset" to "0", "limit" to "5000"))
        // Liste prédéfinie __SYNO_AUDIO_SHARED_SONGS__ : nom affiché par Audio Station.
        return page(d, "playlists", Playlist.serializer(), 0).items.map { if (it.isPredefined) it.copy(name = tr("Morceaux partagés")) else it }
    }

    suspend fun playlist(id: String): Playlist {
        val d = call("SYNO.AudioStation.Playlist", "getinfo", mapOf("library" to library, "id" to id,
            "additional" to "songs,songs_song_tag,songs_song_audio,songs_song_rating", "songs_offset" to "0", "songs_limit" to "5000"))
        return page(d, "playlists", Playlist.serializer(), 0).items.firstOrNull()
            ?: throw AudioStationError.Decoding("playlist $id introuvable")
    }

    /** Supprime une playlist d'Audio Station (les morceaux ne sont pas touchés). */
    suspend fun deletePlaylist(id: String) { call("SYNO.AudioStation.Playlist", "delete", mapOf("id" to id)) }

    suspend fun search(keyword: String): SearchResult {
        val d = call("SYNO.AudioStation.Search", "list", mapOf("library" to library, "keyword" to keyword, "offset" to "0",
            "limit" to "100", "additional" to SONG_ADDITIONAL, "sort_by" to "title", "sort_direction" to "ASC"))
        return SearchResult(page(d, "artists", Artist.serializer(), 0).items, page(d, "albums", Album.serializer(), 0).items,
                            page(d, "songs", Song.serializer(), 0).items)
    }

    /** Note de 0 à 5. */
    suspend fun setRating(songID: String, rating: Int) {
        call("SYNO.AudioStation.Song", "setrating", mapOf("id" to songID, "rating" to "$rating"))
    }

    // MARK: - Adresses de lecture et pochettes (le _sid est dans l'URL : le lecteur et les images n'ont rien à ajouter)

    suspend fun streamURL(songID: String, quality: StreamQuality): String {
        discover()
        val s = sid ?: throw AudioStationError.NotLoggedIn
        val a = apis["SYNO.AudioStation.Stream"] ?: ApiInfo("AudioStation/stream.cgi", 2)
        val q = mutableMapOf("api" to "SYNO.AudioStation.Stream", "version" to minOf(a.max, 2).toString(), "id" to songID, "_sid" to s)
        val br = quality.bitrate
        if (br != null) { q["method"] = "transcode"; q["format"] = "mp3"; q["bitrate"] = "$br" } else q["method"] = "stream"
        // Le suffixe « /0.mp3 » aide le lecteur à reconnaître un flux audio.
        return makeURL(a.path + "/0.mp3", q)
    }

    private fun cover(): ApiInfo = apis["SYNO.AudioStation.Cover"] ?: ApiInfo("AudioStation/cover.cgi", 3)

    suspend fun songCoverURL(songID: String): String {
        discover(); val a = cover()
        return makeURL(a.path, mapOf("api" to "SYNO.AudioStation.Cover", "version" to minOf(a.max, 3).toString(),
            "method" to "getsongcover", "id" to songID, "_sid" to (sid ?: "")))
    }

    suspend fun albumCoverURL(album: Album): String {
        discover(); val a = cover()
        return makeURL(a.path, mapOf("api" to "SYNO.AudioStation.Cover", "version" to minOf(a.max, 3).toString(),
            "method" to "getcover", "album_name" to album.name, "album_artist_name" to album.mainArtist, "_sid" to (sid ?: "")))
    }

    /** Image d'un artiste (si Audio Station en a une ; sinon la réponse n'est pas une image). */
    suspend fun artistCoverURL(name: String): String {
        discover(); val a = cover()
        return makeURL(a.path, mapOf("api" to "SYNO.AudioStation.Cover", "version" to minOf(a.max, 3).toString(),
            "method" to "getcover", "artist_name" to name, "_sid" to (sid ?: "")))
    }

    // MARK: - Mécanique

    internal suspend fun call(api: String, method: String, params: Map<String, String>): JsonObject {
        discover()
        val s = sid ?: throw AudioStationError.NotLoggedIn
        val a = apis[api] ?: ApiInfo("entry.cgi", 1)
        val q = params + mapOf("api" to api, "method" to method, "version" to a.max.toString(), "_sid" to s)
        return fetch(makeURL(a.path, q), api).obj() ?: JsonObject(emptyMap())
    }

    private suspend fun fetch(url: String, api: String): kotlinx.serialization.json.JsonElement? {
        val res = sendChecked(Request.Builder().url(url).build())
        val env = parseElement(res.text)?.obj() ?: throw AudioStationError.Decoding(tr("{0} : réponse illisible", api))
        if (env["success"].bool() != true) {
            val code = env.obj("error")?.int("code") ?: 0
            if (code in listOf(105, 106, 107, 119)) { sid = null; throw AudioStationError.NotLoggedIn }
            val q = url.substringAfter('?', "").split('&').filterNot { it.startsWith("_sid=") }.joinToString("&")
            AudioStationLog.write("erreur $code : ${url.substringBefore('?').substringAfter("/webapi")} ? $q")
            throw AudioStationError.Api(api, code)
        }
        return env["data"]
    }

    private suspend fun sendChecked(req: Request): HttpResult {
        val res = http.send(req)
        if (res.code !in 200..299) throw AudioStationError.Http(res.code)
        return res
    }

    internal fun makeURL(path: String, query: Map<String, String>): String {
        val base = joinPath(baseURL, "webapi/$path")
        if (runCatching { URI(base) }.isFailure) throw AudioStationError.BadAddress
        return if (query.isEmpty()) base else base + "?" + formEncode(query)
    }
}

/**
 * Connexion Synology Audio Station : adaptateur de AudioStationClient vers le modèle commun.
 * La session (sid) et le jeton d'appareil DSM sont gérés par l'app (coffre chiffré) ; ici, seulement l'API.
 */
class AudioStationSource(override val id: String, val client: AudioStationClient) : MusicSource {
    override val kind = SourceKind.audioStation
    override val hasGenres = true
    override val canRate = true

    /** Artiste → un de ses albums (image de repli quand Audio Station n'a pas d'image d'artiste). */
    private val fallback = FallbackAlbums()
    /** Tous les titres (chargés une fois si besoin) : albums dont Audio Station ne retrouve pas les titres par son filtre. */
    private val catalog = SongCatalog()

    companion object {
        /** Identifiant d'album : nom + artiste de l'album (Audio Station n'a pas d'identifiant d'album). */
        const val SEP = "\u001F"
        fun album(fromRaw: String): Album {
            val p = fromRaw.split(SEP)
            return Album(name = p.firstOrNull() ?: fromRaw, albumArtist = p.getOrNull(1))
        }

        /** Playlist introuvable sous cet identifiant (erreur 412 de SYNO.AudioStation.Playlist). */
        fun playlistGone(e: Throwable): Boolean = when (e) {
            is AudioStationError.Api -> e.api == "SYNO.AudioStation.Playlist" && (e.code == 412 || e.code == 408)
            is AudioStationError.Decoding -> e.detail.contains("introuvable")
            else -> false
        }
    }

    // MARK: - Conversion

    fun albumItem(a: Album): AlbumItem {
        val raw = a.name + SEP + a.mainArtist
        return AlbumItem(ItemID(id, raw), a.displayName, a.mainArtist, a.year?.takeIf { it > 0 },
                         CoverRef(id, CoverRef.Kind.album, raw, a.displayName))
    }
    fun artistItem(a: Artist) = ArtistItem(ItemID(id, a.name), a.name, CoverRef(id, CoverRef.Kind.artist, a.name, a.displayName))
    fun track(s: Song) = Track(ItemID(id, s.id), s.displayTitle, s.artist, s.album, s.albumArtist, s.track, s.disc, s.duration,
        s.rating, CoverRef(id, CoverRef.Kind.track, s.id, s.album.ifEmpty { s.displayTitle }))
    fun playlistItem(p: Playlist): PlaylistItem {
        val badge = if (p.isPredefined) "SYNO" else if (p.isSmart) tr("AUTO") else if (p.isShared) tr("PARTAGÉE") else tr("PERSO")
        return PlaylistItem(ItemID(id, p.id), p.name, badge = badge, canDelete = !p.isPredefined,
            lockedReason = if (p.isPredefined) tr("Liste prédéfinie d'Audio Station : non supprimable") else null)
    }

    /** Erreurs d'Audio Station → erreurs communes (session expirée = se reconnecter). */
    private suspend fun <T> call(op: suspend () -> T): T = try { op() } catch (e: AudioStationError) {
        throw when (e) {
            AudioStationError.NotLoggedIn -> SourceError.NeedsLogin
            is AudioStationError.Http -> SourceError.http(e.code) ?: SourceError.Server(e.code)
            else -> e
        }
    }

    // MARK: - MusicSource

    override suspend fun artists() = call { client.artists().items.map(::artistItem) }

    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?) = call {
        var list = client.albums(artist = artist?.id?.raw, genre = genre?.id?.raw).items
        if (artist == null && genre == null) fallback.fill(list)
        // Artiste de la bibliothèque personnelle que le filtre d'Audio Station ne relie plus à ses albums.
        if (list.isEmpty() && artist != null && genre == null) list = catalog.albums(artist.id.raw, client)
        list.map(::albumItem)
    }

    override suspend fun tracks(album: AlbumItem) = call {
        val al = album(album.id.raw)
        val songs = client.songs(album = al).items
        // Album que le filtre d'Audio Station ne relie plus à ses titres : retrouvés dans la liste complète.
        if (songs.isNotEmpty()) songs.map(::track) else catalog.songs(al, client).map(::track)
    }

    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?) = call {
        val songs = client.songs(artist = artist?.id?.raw, genre = genre?.id?.raw, limit = 5000).items
        if (songs.isEmpty() && artist != null && genre == null) catalog.songs(artist.id.raw, client).map(::track)
        else songs.map(::track)
    }

    override suspend fun genres() = call { client.genres().items.map { GenreItem(ItemID(id, it.name), it.name) } }

    override suspend fun playlists() = call { client.playlists().map(::playlistItem) }

    override suspend fun tracks(playlist: PlaylistItem) = call {
        try {
            client.playlist(playlist.id.raw).songs.map(::track)
        } catch (e: Exception) {
            if (!playlistGone(e)) throw e
            // Playlist recréée sous un autre identifiant (fichiers déplacés entre bibliothèques) : retrouvée par son nom.
            val n = client.playlists().firstOrNull { it.id != playlist.id.raw && it.name.lowercase() == playlist.name.lowercase() }
                ?: throw SourceError.Message(tr("Cette playlist n'existe plus sur le serveur."))
            client.playlist(n.id).songs.map(::track)
        }
    }

    override suspend fun search(query: String) = call {
        val r = client.search(query)
        SearchResults(r.artists.map(::artistItem), r.albums.map(::albumItem), r.songs.map(::track))
    }

    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource =
        call { StreamSource.Http(client.streamURL(track.id.raw, quality)) }

    override suspend fun coverURLs(cover: CoverRef): List<String> = when (cover.kind) {
        CoverRef.Kind.album -> {
            // Pochette posée dans le dossier de l'album, sinon image intégrée à un de ses titres.
            val al = album(cover.id)
            listOfNotNull(runCatching { client.albumCoverURL(al) }.getOrNull(), songCoverURL(al))
        }
        CoverRef.Kind.artist -> {
            val urls = mutableListOf<String>()
            runCatching { client.artistCoverURL(cover.id) }.getOrNull()?.let(urls::add)
            val al = fallback.album(cover.id)
            if (al != null) {
                runCatching { client.albumCoverURL(al) }.getOrNull()?.let(urls::add)
                songCoverURL(al)?.let(urls::add)
            } else {
                // Albums pas encore chargés : pochette intégrée à un titre de l'artiste.
                val song = runCatching { catalog.songs(cover.id, client).firstOrNull { it.additional?.songTag != null } }.getOrNull()
                if (song != null) runCatching { client.songCoverURL(song.id) }.getOrNull()?.let(urls::add)
            }
            urls
        }
        CoverRef.Kind.track -> listOfNotNull(runCatching { client.songCoverURL(cover.id) }.getOrNull())
        CoverRef.Kind.playlist -> emptyList()
    }

    /** Pochette intégrée au premier titre d'un album (repli quand l'album n'a pas d'image dans son dossier). */
    private suspend fun songCoverURL(al: Album): String? {
        val song = runCatching { client.songs(album = al, limit = 1).items.firstOrNull() }.getOrNull()
            ?: runCatching { catalog.songs(al, client).firstOrNull() }.getOrNull()
            ?: return null
        return runCatching { client.songCoverURL(song.id) }.getOrNull()
    }

    /** Vérification : une liste minuscule (session acceptée et Audio Station joignable). */
    override suspend fun check() { call { client.genres(0, 1) } }

    override suspend fun setRating(track: Track, rating: Int) { call { client.setRating(track.id.raw, rating) } }

    override suspend fun deletePlaylist(playlist: PlaylistItem) {
        if (!playlist.canDelete) throw SourceError.Message(playlist.lockedReason ?: tr("Playlist non supprimable"))
        call { client.deletePlaylist(playlist.id.raw) }
    }
}

/** Liste complète des titres d'une connexion, gardée 10 minutes, regroupée par album (nom + artiste de l'album). */
internal class SongCatalog {
    private var byAlbum: Map<String, List<Song>>? = null
    /** Titres par artiste (artiste du titre et artiste de l'album, en minuscules). */
    private var byArtist: Map<String, List<Song>> = emptyMap()
    private var loadedAt = 0L
    private var loading: CompletableDeferred<Map<String, List<Song>>>? = null
    private val lock = Mutex()

    companion object { fun key(name: String, artist: String) = name.lowercase() + "\u001F" + artist.lowercase() }

    suspend fun songs(al: Album, client: AudioStationClient): List<Song> {
        val map = load(client)
        val artist = al.mainArtist
        if (artist.isNotEmpty()) map[key(al.name, artist)]?.let { return it }
        // Artiste de l'album absent ou différent : même nom d'album, quel que soit l'artiste.
        return map.filterKeys { it.startsWith(al.name.lowercase() + "\u001F") }.values.flatten().sortedWith(songComparator)
    }

    suspend fun songs(ofArtist: String, client: AudioStationClient): List<Song> {
        load(client)
        return byArtist[ofArtist.lowercase()] ?: emptyList()
    }

    /** Albums d'un artiste, déduits de ses titres (année du titre le plus récent de l'album). */
    suspend fun albums(ofArtist: String, client: AudioStationClient): List<Album> {
        val seen = linkedMapOf<String, Album>()
        for (s in songs(ofArtist, client)) {
            val aa = s.albumArtist.ifEmpty { s.artist }
            val k = key(s.album, aa)
            val year = s.additional?.songTag?.year
            val al = seen[k]
            if (al != null) { if (year != null && year > (al.year ?: 0)) seen[k] = al.copy(year = year) }
            else seen[k] = Album(name = s.album, albumArtist = aa, displayArtist = aa, year = year)
        }
        return seen.values.sortedBy { it.name.lowercase() }
    }

    private suspend fun load(client: AudioStationClient): Map<String, List<Song>> {
        val waiting: CompletableDeferred<Map<String, List<Song>>>
        lock.withLock {
            byAlbum?.let { if (System.currentTimeMillis() - loadedAt < 600_000) return it }
            loading?.let { return it.await() }
            waiting = CompletableDeferred(); loading = waiting
        }
        try {
            val all = mutableListOf<Song>()
            var offset = 0
            while (true) {
                val page = client.songs(offset = offset, limit = 5000)
                all += page.items; offset += page.items.size
                if (page.items.size < 5000 || offset >= page.total) break
            }
            val map = all.groupBy { key(it.album, it.albumArtist.ifEmpty { it.artist }) }.mapValues { it.value.sortedWith(songComparator) }
            val arts = mutableMapOf<String, MutableList<Song>>()
            for (songs in map.values) for (s in songs) {
                for (n in setOf(s.artist, s.albumArtist).filter { it.isNotEmpty() }.map { it.lowercase() }) arts.getOrPut(n) { mutableListOf() }.add(s)
            }
            lock.withLock { byAlbum = map; byArtist = arts; loadedAt = System.currentTimeMillis(); loading = null }
            waiting.complete(map)
            return map
        } catch (e: Throwable) {
            lock.withLock { loading = null }
            waiting.completeExceptionally(e)
            throw e
        }
    }
}

/** Un album par artiste (premier rencontré), pour l'image de repli des artistes. */
internal class FallbackAlbums {
    private val map = java.util.concurrent.ConcurrentHashMap<String, Album>()
    fun fill(albums: List<Album>) {
        for (al in albums) for (n in listOfNotNull(al.albumArtist, al.artist, al.displayArtist)) {
            if (n.isNotEmpty()) map.putIfAbsent(n, al)
        }
    }
    fun album(artist: String): Album? = map[artist]
}
