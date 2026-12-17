package me.sadjo.classicpod.core

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonObject
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.UUID

/**
 * Connexion Subsonic / OpenSubsonic (Navidrome, Airsonic, Gonic, Ampache…) : API REST « /rest/<méthode>.view » en JSON.
 * Authentification par jeton salé (t = md5(mot de passe + s)) : le mot de passe ne circule jamais en clair.
 * Port de ios/Sources/ClassicPodCore/SubsonicSource.swift.
 */
class SubsonicSource(
    override val id: String,
    val baseURL: String,
    val user: String,
    private val password: String,
    private val http: OkHttpClient = Http.client,
) : MusicSource {
    override val kind = SourceKind.subsonic
    override val hasGenres = true
    override val canRate = true

    // MARK: - Requêtes

    fun url(method: String, params: Map<String, String> = emptyMap()): String {
        val salt = UUID.randomUUID().toString().replace("-", "").take(12).lowercase()
        val auth = listOf("u" to user, "t" to MD5.hex(password + salt), "s" to salt, "v" to "1.16.1", "c" to "ClassicPod", "f" to "json")
        val all = auth + params.entries.sortedBy { it.key }.map { it.key to it.value }
        return joinPath(baseURL, "rest/$method.view") + "?" + all.joinToString("&") { (k, v) -> percentEncode(k) + "=" + percentEncode(v) }
    }

    suspend fun get(method: String, params: Map<String, String> = emptyMap()): JsonObject {
        val res = http.send(Request.Builder().url(url(method, params)).build())
        SourceError.http(res.code)?.let { throw it }
        val r = parseElement(res.text)?.obj()?.obj("subsonic-response")
            ?: throw SourceError.Message(tr("Ce serveur ne répond pas comme un serveur Subsonic."))
        if (r.str("status") != "ok") {
            val e = r.obj("error") ?: JsonObject(emptyMap())
            // 40 : identifiants incorrects ; 41 : jeton non accepté ; 44 : clé d'API invalide.
            if ((e.int("code") ?: 0) in 40..44) throw SourceError.NeedsLogin
            throw SourceError.Message(tr("Subsonic : {0}", e.str("message")))
        }
        return r
    }

    /** Vérifie l'adresse et les identifiants ; renvoie le nom et la version du serveur. */
    suspend fun ping(): String {
        val r = get("ping")
        val name = r.str("type").ifEmpty { "Subsonic" }.replaceFirstChar { it.uppercase() }
        return name + " " + r.str("serverVersion").ifEmpty { r.str("version") }
    }

    // MARK: - Conversion

    private fun coverRef(coverArt: String, label: String, kind: CoverRef.Kind): CoverRef? =
        if (coverArt.isEmpty()) null else CoverRef(id, kind, coverArt, label)

    fun artist(a: JsonObject): ArtistItem {
        val name = a.str("name")
        val art = a.str("coverArt").ifEmpty { if (a.str("id").isEmpty()) "" else "ar-" + a.str("id") }
        return ArtistItem(ItemID(id, a.str("id")), name, coverRef(art, name, CoverRef.Kind.artist))
    }

    fun album(a: JsonObject): AlbumItem {
        val title = a.str("name").ifEmpty { a.str("title") }
        return AlbumItem(ItemID(id, a.str("id")), title, a.str("artist"), a.int("year")?.takeIf { it > 0 },
                         coverRef(a.str("coverArt"), title, CoverRef.Kind.album))
    }

    fun track(s: JsonObject) = Track(
        ItemID(id, s.str("id")), s.str("title"), s.str("artist"), s.str("album"), s.str("displayAlbumArtist"),
        s.int("track") ?: 0, s.int("discNumber") ?: 0, s.int("duration") ?: 0, s.int("userRating"),
        coverRef(s.str("coverArt"), s.str("album").ifEmpty { s.str("title") }, CoverRef.Kind.album),
    )

    // MARK: - MusicSource

    override suspend fun artists(): List<ArtistItem> {
        val index = get("getArtists").obj("artists")?.objects("index") ?: emptyList()
        return index.flatMap { it.objects("artist") }.map(::artist).sortedLocalized { it.name }
    }

    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?): List<AlbumItem> {
        if (artist != null) {
            return (get("getArtist", mapOf("id" to artist.id.raw)).obj("artist")?.objects("album") ?: emptyList())
                .map(::album).sortedByDescending { it.year ?: 0 }
        }
        val all = mutableListOf<AlbumItem>()
        var offset = 0
        val params = mutableMapOf("type" to if (genre == null) "alphabeticalByName" else "byGenre", "size" to "500")
        genre?.let { params["genre"] = it.id.raw }
        while (offset < 20000) {
            params["offset"] = offset.toString()
            val page = (get("getAlbumList2", params).obj("albumList2")?.objects("album") ?: emptyList()).map(::album)
            all += page
            if (page.size < 500) break
            offset += 500
        }
        return all
    }

    override suspend fun tracks(album: AlbumItem): List<Track> =
        (get("getAlbum", mapOf("id" to album.id.raw)).obj("album")?.objects("song") ?: emptyList()).map(::track)

    /** Artiste : tous ses titres (ses albums, en parallèle) ; genre : getSongsByGenre ; sinon tous les titres. */
    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track> {
        if (artist != null) {
            val albums = albums(artist, null).take(60)
            return coroutineScope { albums.map { al -> async { tracks(al) } }.awaitAll().flatten() }
        }
        if (genre != null) {
            return (get("getSongsByGenre", mapOf("genre" to genre.id.raw, "count" to "500")).obj("songsByGenre")?.objects("song")
                ?: emptyList()).map(::track)
        }
        // Tous les titres : search3 avec une requête vide (Navidrome, OpenSubsonic), par pages.
        val all = mutableListOf<Track>()
        var offset = 0
        while (offset < 5000) {
            val r = get("search3", mapOf("query" to "", "songCount" to "500", "songOffset" to offset.toString(),
                                         "artistCount" to "0", "albumCount" to "0"))
            val page = (r.obj("searchResult3")?.objects("song") ?: emptyList()).map(::track)
            all += page
            if (page.size < 500) break
            offset += 500
        }
        return all.sortedLocalized { it.title }
    }

    override suspend fun genres(): List<GenreItem> =
        (get("getGenres").obj("genres")?.objects("genre") ?: emptyList())
            .map { GenreItem(ItemID(id, it.str("value")), it.str("value")) }.sortedLocalized { it.name }

    override suspend fun playlists(): List<PlaylistItem> =
        (get("getPlaylists").obj("playlists")?.objects("playlist") ?: emptyList()).map { p ->
            val name = p.str("name")
            val mine = p.str("owner").isEmpty() || p.str("owner") == user
            PlaylistItem(ItemID(id, p.str("id")), name, p.int("songCount"), if (mine) tr("PERSO") else tr("PARTAGÉE"), mine,
                if (mine) null else tr("Playlist d'un autre utilisateur : non supprimable"),
                coverRef(p.str("coverArt"), name, CoverRef.Kind.playlist))
        }

    override suspend fun tracks(playlist: PlaylistItem): List<Track> =
        (get("getPlaylist", mapOf("id" to playlist.id.raw)).obj("playlist")?.objects("entry") ?: emptyList()).map(::track)

    override suspend fun search(query: String): SearchResults {
        val s = get("search3", mapOf("query" to query, "artistCount" to "20", "albumCount" to "30", "songCount" to "60"))
            .obj("searchResult3") ?: JsonObject(emptyMap())
        return SearchResults(s.objects("artist").map(::artist), s.objects("album").map(::album), s.objects("song").map(::track))
    }

    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource {
        val p = mutableMapOf("id" to track.id.raw)
        when (quality) {
            StreamQuality.original -> {}
            StreamQuality.mp3_320 -> { p["format"] = "mp3"; p["maxBitRate"] = "320" }
            StreamQuality.mp3_192 -> { p["format"] = "mp3"; p["maxBitRate"] = "192" }
            StreamQuality.mp3_128 -> { p["format"] = "mp3"; p["maxBitRate"] = "128" }
        }
        return StreamSource.Http(url("stream", p))
    }

    override suspend fun coverURLs(cover: CoverRef) = listOf(url("getCoverArt", mapOf("id" to cover.id, "size" to "500")))

    override suspend fun check() { ping() }

    override suspend fun setRating(track: Track, rating: Int) {
        get("setRating", mapOf("id" to track.id.raw, "rating" to rating.toString()))
    }

    override suspend fun deletePlaylist(playlist: PlaylistItem) {
        if (!playlist.canDelete) throw SourceError.Message(playlist.lockedReason ?: tr("Playlist non supprimable"))
        get("deletePlaylist", mapOf("id" to playlist.id.raw))
    }
}
