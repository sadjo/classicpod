package me.sadjo.classicpod.core

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Connexion Jellyfin / Emby : connexion par identifiant + mot de passe (AuthenticateByName) → jeton d'accès,
 * puis API REST de la bibliothèque musicale. Le mot de passe n'est pas conservé, seulement le jeton.
 * Port de ios/Sources/ClassicPodCore/JellyfinSource.swift.
 */
class JellyfinSource(
    override val id: String,
    val baseURL: String,
    private val token: String,
    private val userID: String,
    private val http: OkHttpClient = Http.client,
) : MusicSource {
    override val kind = SourceKind.jellyfin
    override val hasGenres = true

    data class Auth(val token: String, val userID: String)

    companion object {
        fun authHeader(deviceID: String, token: String? = null): String {
            var h = """MediaBrowser Client="ClassicPod", Device="Android", DeviceId="$deviceID", Version="2.0""""
            if (token != null) h += """, Token="$token""""
            return h
        }

        /** Connexion : renvoie (jeton, identifiant de l'utilisateur). */
        suspend fun authenticate(baseURL: String, user: String, password: String, deviceID: String,
                                 http: OkHttpClient = Http.client): Auth {
            val body = JsonObject(mapOf("Username" to JsonPrimitive(user), "Pw" to JsonPrimitive(password))).toString()
            val req = Request.Builder().url(joinPath(baseURL, "Users/AuthenticateByName"))
                .header("Authorization", authHeader(deviceID)).header("X-Emby-Authorization", authHeader(deviceID))
                .post(body.toRequestBody("application/json".toMediaType())).build()
            val res = http.send(req)
            if (res.code == 401 || res.code == 400) throw SourceError.Message(tr("Identifiant ou mot de passe incorrect."))
            if (res.code >= 500) throw SourceError.Server(res.code)
            val j = parseElement(res.text)?.obj()
            val t = j?.str("AccessToken").orEmpty()
            val u = j?.obj("User")?.str("Id").orEmpty()
            if (res.code != 200 || t.isEmpty() || u.isEmpty()) {
                throw SourceError.Message(tr("Ce serveur ne répond pas comme Jellyfin ou Emby (HTTP {0}).", res.code))
            }
            return Auth(t, u)
        }
    }

    // MARK: - Requêtes

    fun url(path: String, params: Map<String, String> = emptyMap()): String {
        val base = joinPath(baseURL, path)
        if (params.isEmpty()) return base
        return base + "?" + params.entries.sortedBy { it.key }.joinToString("&") { percentEncode(it.key) + "=" + percentEncode(it.value) }
    }

    suspend fun request(path: String, params: Map<String, String> = emptyMap(), method: String = "GET"): JsonObject {
        val b = Request.Builder().url(url(path, params))
            // Jellyfin récent : en-tête Authorization « MediaBrowser Token=… » ; Emby et anciens Jellyfin : X-Emby-Token.
            .header("Authorization", """MediaBrowser Client="ClassicPod", Token="$token"""")
            .header("X-Emby-Token", token)
        if (method == "DELETE") b.delete() else if (method != "GET") b.method(method, ByteArray(0).toRequestBody())
        val res = http.send(b.build())
        SourceError.http(res.code)?.let { throw it }
        if (res.body.isEmpty()) return JsonObject(emptyMap())
        return parseObject(res.text)
    }

    /** Éléments de la bibliothèque de l'utilisateur. */
    suspend fun items(params: Map<String, String>): List<JsonObject> {
        val p = mapOf("Recursive" to "true", "Fields" to "ProductionYear,ParentId,SortName", "EnableImageTypes" to "Primary") + params
        return request("Users/$userID/Items", p).objects("Items")
    }

    // MARK: - Conversion

    private fun image(itemID: String, label: String, kind: CoverRef.Kind) = CoverRef(id, kind, itemID, label)

    fun artist(a: JsonObject): ArtistItem {
        val name = a.str("Name")
        return ArtistItem(ItemID(id, a.str("Id")), name, image(a.str("Id"), name, CoverRef.Kind.artist))
    }

    fun album(a: JsonObject): AlbumItem {
        val title = a.str("Name")
        val artist = a.str("AlbumArtist").ifEmpty { a["Artists"].strings()?.firstOrNull() ?: "" }
        return AlbumItem(ItemID(id, a.str("Id")), title, artist, a.int("ProductionYear"), image(a.str("Id"), title, CoverRef.Kind.album))
    }

    fun track(t: JsonObject): Track {
        val ticks = t["RunTimeTicks"].long() ?: 0L
        val albumID = t.str("AlbumId")
        return Track(
            ItemID(id, t.str("Id")), t.str("Name"),
            t["Artists"].strings()?.joinToString(", ") ?: t.str("AlbumArtist"),
            t.str("Album"), t.str("AlbumArtist"), t.int("IndexNumber") ?: 0, t.int("ParentIndexNumber") ?: 0,
            (ticks / 10_000_000).toInt(),
            cover = image(albumID.ifEmpty { t.str("Id") }, t.str("Album"), if (albumID.isEmpty()) CoverRef.Kind.track else CoverRef.Kind.album),
        )
    }

    // MARK: - MusicSource

    override suspend fun artists() =
        request("Artists/AlbumArtists", mapOf("UserId" to userID, "SortBy" to "SortName", "Recursive" to "true")).objects("Items").map(::artist)

    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?): List<AlbumItem> {
        val p = mutableMapOf("IncludeItemTypes" to "MusicAlbum",
            "SortBy" to if (artist == null) "SortName" else "ProductionYear,SortName",
            "SortOrder" to if (artist == null) "Ascending" else "Descending")
        artist?.let { p["AlbumArtistIds"] = it.id.raw }
        genre?.let { p["GenreIds"] = it.id.raw }
        return items(p).map(::album)
    }

    override suspend fun tracks(album: AlbumItem) =
        items(mapOf("ParentId" to album.id.raw, "IncludeItemTypes" to "Audio", "SortBy" to "ParentIndexNumber,IndexNumber,SortName")).map(::track)

    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track> {
        val p = mutableMapOf("IncludeItemTypes" to "Audio",
            "SortBy" to if (artist == null) "SortName" else "Album,ParentIndexNumber,IndexNumber", "Limit" to "5000")
        artist?.let { p["ArtistIds"] = it.id.raw }
        genre?.let { p["GenreIds"] = it.id.raw }
        return items(p).map(::track)
    }

    override suspend fun genres() =
        request("MusicGenres", mapOf("UserId" to userID, "SortBy" to "SortName")).objects("Items")
            .map { GenreItem(ItemID(id, it.str("Id")), it.str("Name")) }

    override suspend fun playlists() =
        items(mapOf("IncludeItemTypes" to "Playlist", "SortBy" to "SortName")).map { p ->
            val name = p.str("Name")
            PlaylistItem(ItemID(id, p.str("Id")), name, p.int("ChildCount"), tr("PERSO"), true, cover = image(p.str("Id"), name, CoverRef.Kind.playlist))
        }

    override suspend fun tracks(playlist: PlaylistItem) =
        request("Playlists/${playlist.id.raw}/Items", mapOf("UserId" to userID)).objects("Items").map(::track)

    override suspend fun search(query: String): SearchResults = coroutineScope {
        val artists = async { request("Artists", mapOf("UserId" to userID, "searchTerm" to query, "Limit" to "20")) }
        val albums = async { items(mapOf("IncludeItemTypes" to "MusicAlbum", "searchTerm" to query, "Limit" to "30")) }
        val tracks = async { items(mapOf("IncludeItemTypes" to "Audio", "searchTerm" to query, "Limit" to "60")) }
        SearchResults(artists.await().objects("Items").map(::artist), albums.await().map(::album), tracks.await().map(::track))
    }

    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource {
        val p = mutableMapOf("UserId" to userID, "ApiKey" to token, "api_key" to token, "DeviceId" to id,
            "Container" to "mp3,aac,m4a|aac,m4b|aac,flac,alac,wav,ogg", "TranscodingContainer" to "mp3",
            "TranscodingProtocol" to "http", "AudioCodec" to "mp3")
        p["MaxStreamingBitrate"] = when (quality) {
            StreamQuality.original -> "140000000"
            StreamQuality.mp3_320 -> "320000"
            StreamQuality.mp3_192 -> "192000"
            StreamQuality.mp3_128 -> "128000"
        }
        return StreamSource.Http(url("Audio/${track.id.raw}/universal", p))
    }

    // ApiKey : Jellyfin récent ; api_key : Emby et anciens Jellyfin.
    override suspend fun coverURLs(cover: CoverRef) =
        listOf(url("Items/${cover.id}/Images/Primary", mapOf("maxHeight" to "500", "quality" to "90", "ApiKey" to token, "api_key" to token)))

    override suspend fun check() { request("Users/$userID") }

    override suspend fun deletePlaylist(playlist: PlaylistItem) { request("Items/${playlist.id.raw}", method = "DELETE") }
}
