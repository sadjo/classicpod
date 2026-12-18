package me.sadjo.classicpod.core

import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Request
import java.io.File
import java.util.concurrent.TimeUnit

// Mise à jour des infos de « Mes fichiers » : album reconnu sur MusicBrainz (noms, durées, nombre de pistes), pochette
// de Cover Art Archive (sinon recherche iTunes), photo d'artiste de Wikidata / Wikimedia Commons. Les fichiers ne
// sont jamais modifiés : les corrections vont dans l'index. Seuls des noms d'artiste, d'album et de titre sont envoyés.
// Port de ios/Sources/ClassicPodCore/Metadata.swift.

// MARK: - Ressemblance des noms

object Similarity {
    /** 0…1 : 1 = mêmes noms une fois normalisés (accents, casse, ponctuation, « The »). */
    fun ratio(a: String, b: String): Double {
        val x = normalizeName(a)
        val y = normalizeName(b)
        if (x.isEmpty() || y.isEmpty()) return if (x.isEmpty() && y.isEmpty()) 1.0 else 0.0
        if (x == y) return 1.0
        // Un nom contenu dans l'autre (« Abbey Road » / « Abbey Road (Remastered) ») : très proche.
        if (minOf(x.length, y.length) >= 4 && (x.contains(y) || y.contains(x))) return 0.9
        var prev = IntArray(y.length + 1) { it }
        var cur = IntArray(y.length + 1)
        for (i in 1..x.length) {
            cur[0] = i
            for (j in 1..y.length) {
                cur[j] = minOf(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + if (x[i - 1] == y[j - 1]) 0 else 1)
            }
            val t = prev; prev = cur; cur = t
        }
        return 1 - prev[y.length].toDouble() / maxOf(x.length, y.length)
    }
}

// MARK: - Modèle MusicBrainz

data class MBTrack(
    val title: String,
    val artist: String,
    /** Durée en secondes (0 si inconnue). */
    val length: Int,
    val position: Int,
    val disc: Int,
)

data class MBRelease(
    val id: String,
    val title: String,
    val artist: String,
    val artistID: String? = null,
    val year: Int? = null,
    val trackCount: Int,
    val releaseGroupID: String? = null,
    val primaryType: String? = null,
    val secondaryTypes: List<String> = emptyList(),
    val status: String? = null,
    val discCount: Int = 1,
    val genres: List<String> = emptyList(),
    /** Titres (lookup seulement ; vide dans les résultats de recherche). */
    val tracks: List<MBTrack> = emptyList(),
    val searchScore: Int = 0,
) {
    val proposal: ReleaseProposal
        get() = ReleaseProposal(id, releaseGroupID, title, artist, year, trackCount, 0.0)
}

/** Texte d'une valeur JSON s'il s'agit d'une chaîne (null sinon). */
private fun JsonElement?.stringOrNull(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

object MBParse {
    fun credit(v: JsonElement?): Pair<String, String?> {
        val list = (v as? JsonArray)?.mapNotNull { it as? JsonObject } ?: return "" to null
        val name = list.joinToString("") { it["name"].str() + it["joinphrase"].str() }
        return name to list.firstOrNull()?.obj("artist")?.let { it["id"].str() }
    }

    fun year(v: JsonElement?): Int? = v.str().take(4).toIntOrNull()

    fun release(d: JsonObject): MBRelease {
        val (artist, artistID) = credit(d["artist-credit"])
        val rg = d.obj("release-group")
        val media = d.objects("media")
        val tracks = mutableListOf<MBTrack>()
        for ((mi, m) in media.withIndex()) {
            val disc = m["position"].int() ?: (mi + 1)
            for (t in m.objects("tracks")) {
                val rec = t.obj("recording")
                val (ta, _) = credit(t["artist-credit"] ?: rec?.get("artist-credit"))
                val ms = t["length"].int() ?: rec?.get("length").int() ?: 0
                tracks += MBTrack((t["title"] ?: rec?.get("title")).str(), ta.ifEmpty { artist }, (ms + 500) / 1000,
                    t["position"].int() ?: (tracks.size + 1), disc)
            }
        }
        val count = d["track-count"].int() ?: maxOf(tracks.size, media.sumOf { it["track-count"].int() ?: 0 })
        val genreList = (d["genres"] as? JsonArray) ?: (rg?.get("genres") as? JsonArray)
        val genres = genreList.objects().sortedByDescending { it["count"].int() ?: 0 }.map { it["name"].str() }.filter { it.isNotEmpty() }
        return MBRelease(d["id"].str(), d["title"].str(), artist, artistID, year(d["date"]), count, rg?.let { it["id"].str() },
            rg?.get("primary-type").stringOrNull(), rg?.get("secondary-types").strings() ?: emptyList(), d["status"].stringOrNull(),
            maxOf(media.size, 1), genres, tracks, d["score"].int() ?: 0)
    }
}

// MARK: - Correspondance (logique pure, testée)

/** Album à reconnaître : tel qu'il est dans les fichiers. */
class AlbumQuery(val artist: String, val album: String, val items: List<Item>) {
    data class Item(val path: String, val title: String, val artist: String, val duration: Int, val titleInferred: Boolean = false)

    constructor(a: LocalAlbum) : this(
        if (a.artist == LocalLibrary.variousArtists) "Various Artists" else a.artist,
        a.title,
        a.entries.map { Item(it.file.path, it.title, it.artist, it.file.tags.duration, "title" in it.file.inferred) },
    )
}

object Matcher {
    /** Écart de durée toléré entre un fichier et la piste MusicBrainz (secondes). */
    const val durationTolerance = 3
    const val sureScore = 0.85
    const val reviewScore = 0.55

    /** Piste MusicBrainz associée à chaque fichier (null si aucune). */
    fun assign(q: AlbumQuery, r: MBRelease): List<Int?> {
        val used = HashSet<Int>()
        val sameCount = q.items.size == r.tracks.size
        return q.items.mapIndexed { i, item ->
            var best: Pair<Int, Double>? = null
            for ((j, t) in r.tracks.withIndex()) {
                if (j in used) continue
                val dur = if (item.duration > 0 && t.length > 0) (if (kotlin.math.abs(item.duration - t.length) <= durationTolerance) 1.0 else 0.0) else 0.5
                val title = if (item.titleInferred && item.title.isEmpty()) 0.5 else Similarity.ratio(item.title, t.title)
                val pos = if (sameCount && i == j) 0.25 else 0.0
                val s = title * 0.55 + dur * 0.45 + pos
                if (s > (best?.second ?: 0.55)) best = j to s
            }
            best?.let { used += it.first }
            best?.first
        }
    }

    /** Note 0…1 d'une sortie pour un album, et part des fichiers dont la durée correspond. */
    fun score(q: AlbumQuery, r: MBRelease): Pair<Double, Double> {
        val n = maxOf(q.items.size, 1)
        val albumSim = Similarity.ratio(q.album, r.title)
        val artistSim = if (q.artist.isEmpty()) 0.5
            else maxOf(Similarity.ratio(q.artist, r.artist), Similarity.ratio(primaryArtist(q.artist), primaryArtist(r.artist)))
        val countScore = maxOf(0.0, 1 - kotlin.math.abs(r.trackCount - q.items.size).toDouble() / n)
        var durations = 0.0
        if (r.tracks.isNotEmpty()) {
            val map = assign(q, r)
            val ok = q.items.zip(map).count { (item, j) ->
                if (j == null) false else {
                    val t = r.tracks[j]
                    item.duration > 0 && t.length > 0 && kotlin.math.abs(item.duration - t.length) <= durationTolerance
                }
            }
            durations = ok.toDouble() / n
        }
        var s = albumSim * 0.3 + artistSim * 0.2 + countScore * 0.2 + durations * 0.3
        // Sortie officielle de type album : léger avantage à égalité.
        if (r.status == "Official") s += 0.01
        if (r.primaryType == "Album" && r.secondaryTypes.isEmpty()) s += 0.01
        return minOf(s, 1.0) to durations
    }

    sealed class Outcome {
        class Sure(val release: MBRelease) : Outcome()
        class Review(val proposals: List<ReleaseProposal>) : Outcome()
        data object None : Outcome()
    }

    /** Décision pour un album à partir des sorties détaillées (titres connus). */
    fun decide(q: AlbumQuery, releases: List<MBRelease>): Outcome {
        val scored = releases.map { it to score(q, it) }.sortedByDescending { it.second.first }
        val (best, s) = scored.firstOrNull() ?: return Outcome.None
        if (s.first < reviewScore) return Outcome.None
        if (s.first >= sureScore && best.trackCount == q.items.size && s.second >= 0.75) return Outcome.Sure(best)
        return Outcome.Review(scored.take(3).filter { it.second.first >= reviewScore * 0.8 }.map { (r, sc) ->
            r.proposal.copy(score = Math.round(sc.first * 100) / 100.0)
        })
    }

    /** « electronic music » → « Electronic Music » (comme capitalized de Swift). */
    fun capitalized(s: String): String {
        val sb = StringBuilder()
        var start = true
        for (ch in s) {
            sb.append(if (start) ch.uppercaseChar() else ch.lowercaseChar())
            start = !ch.isLetterOrDigit()
        }
        return sb.toString()
    }

    /**
     * Corrections d'un album reconnu : noms officiels (sauf titre ou artiste vraiment différents, gardés), numéros,
     * année et genre s'ils manquent.
     */
    fun corrections(q: AlbumQuery, r: MBRelease, files: Map<String, LocalFile>,
                    origin: LocalCorrection.Origin = LocalCorrection.Origin.online): Map<String, LocalCorrection> {
        val map = assign(q, r)
        val out = LinkedHashMap<String, LocalCorrection>()
        for ((item, j) in q.items.zip(map)) {
            val f = files[item.path] ?: continue
            var c = LocalCorrection(origin = origin, releaseID = r.id, artistID = r.artistID, album = r.title,
                albumArtist = LocalLibrary.displayArtist(r.artist))
            if (j != null) {
                val t = r.tracks[j]
                if (f.tags.title.isEmpty() || "title" in f.inferred || Similarity.ratio(f.tags.title, t.title) >= 0.6) c = c.copy(title = t.title)
                if (f.tags.artist.isEmpty() || "artist" in f.inferred || Similarity.ratio(f.tags.artist, t.artist) >= 0.6) c = c.copy(artist = t.artist)
                c = c.copy(track = t.position)
                if (r.discCount > 1) c = c.copy(disc = t.disc)
            }
            if (f.tags.year == null) c = c.copy(year = r.year)
            if (f.tags.genre.isEmpty()) r.genres.firstOrNull()?.let { c = c.copy(genre = capitalized(it)) }
            out[item.path] = c
        }
        return out
    }

    /** Titre isolé : meilleur enregistrement (titre, artiste, durée) et sa sortie d'origine (album officiel le plus ancien). */
    fun pickRecording(item: AlbumQuery.Item, recordings: List<JsonObject>): Pair<MBTrack, MBRelease>? {
        var best: Triple<MBTrack, MBRelease, Double>? = null
        for (rec in recordings) {
            val title = rec["title"].str()
            val (artist, _) = MBParse.credit(rec["artist-credit"])
            val len = ((rec["length"].int() ?: 0) + 500) / 1000
            val dur = if (item.duration > 0 && len > 0) (if (kotlin.math.abs(item.duration - len) <= durationTolerance) 1.0 else 0.0) else 0.4
            val s = Similarity.ratio(item.title, title) * 0.45 + (if (item.artist.isEmpty()) 0.5 else Similarity.ratio(item.artist, artist)) * 0.3 + dur * 0.25
            if (s < sureScore || s <= (best?.third ?: 0.0)) continue
            val releases = rec.objects("releases").map { d ->
                val r = MBParse.release(d)
                val media = d.objects("media").firstOrNull()
                val t = media?.objects("track")?.firstOrNull() ?: media?.objects("tracks")?.firstOrNull()
                val pos = t?.get("number").int() ?: t?.get("position").int() ?: 0
                r to MBTrack(title, artist, len, pos, media?.get("position").int() ?: 1)
            }
            fun rank(r: MBRelease) = Pair(
                (if (r.status == "Official") 0 else 1) + (if (r.primaryType == "Album") 0 else 2) + (if (r.secondaryTypes.isEmpty()) 0 else 4),
                r.year ?: 9999)
            val pick = releases.minWithOrNull(compareBy<Pair<MBRelease, MBTrack>>({ rank(it.first).first }, { rank(it.first).second })) ?: continue
            best = Triple(pick.second, pick.first, s)
        }
        return best?.let { it.first to it.second }
    }
}

// MARK: - Services en ligne

/** Espacement minimal entre deux requêtes (règle de MusicBrainz : une par seconde). */
class RateLimiter(private val intervalMs: Long) {
    private val mutex = Mutex()
    private var next = 0L

    suspend fun wait() {
        val pause = mutex.withLock {
            val now = System.currentTimeMillis()
            val at = maxOf(now, next)
            next = at + intervalMs
            at - now
        }
        if (pause > 0) delay(pause)
    }
}

/** Requêtes vers MusicBrainz (1 par seconde au plus), Cover Art Archive, iTunes, Wikidata. */
class MetadataClient(minInterval: Double = 1.1, fetch: Fetch? = null) {
    /** Requête GET : adresse et en-têtes → corps et statut HTTP. */
    fun interface Fetch { suspend fun get(url: String, headers: Map<String, String>): Pair<ByteArray, Int> }

    companion object {
        const val userAgent = "ClassicPod/1.3 ( https://sadjo.github.io/classicpod/ )"

        private val client by lazy {
            Http.client.newBuilder().readTimeout(20, TimeUnit.SECONDS).connectTimeout(20, TimeUnit.SECONDS).build()
        }

        /** Valeur de requête Lucene échappée. */
        fun lucene(s: String): String {
            val sb = StringBuilder("\"")
            for (ch in s) {
                if (ch in "+-&|!(){}[]^\"~*?:\\/") sb.append('\\')
                sb.append(ch)
            }
            return sb.append('"').toString()
        }

        fun mbURL(path: String, query: Map<String, String>): String =
            "https://musicbrainz.org/ws/2/" + path + "?" +
                (query.entries.sortedBy { it.key }.map { percentEncode(it.key) + "=" + percentEncode(it.value) } + "fmt=json").joinToString("&")

        /** Encodage d'un chemin d'adresse (barres et ponctuation courante gardées). */
        fun pathEncode(s: String): String {
            val sb = StringBuilder()
            for (b in s.toByteArray(Charsets.UTF_8)) {
                val c = b.toInt() and 0xff
                val ch = c.toChar()
                if (c < 0x80 && (ch.isLetterOrDigit() || ch in "-._~!$&'()*+,;=:@/")) sb.append(ch)
                else sb.append('%').append("0123456789ABCDEF"[c shr 4]).append("0123456789ABCDEF"[c and 15])
            }
            return sb.toString()
        }
    }

    private val fetch: Fetch = fetch ?: Fetch { url, headers ->
        val b = Request.Builder().url(url)
        headers.forEach { (k, v) -> b.header(k, v) }
        val r = client.send(b.build())
        r.body to r.code
    }
    private val limiter = RateLimiter((minInterval * 1000).toLong())

    suspend fun get(url: String, musicBrainz: Boolean = false): Pair<ByteArray, Int> {
        if (musicBrainz) limiter.wait()
        return try {
            fetch.get(url, mapOf("User-Agent" to userAgent, "Accept" to "application/json"))
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { throw SourceError.network(e) }
    }

    suspend fun json(url: String, musicBrainz: Boolean = false): JsonObject {
        var (d, status) = get(url, musicBrainz)
        if (status == 503 && musicBrainz) {                      // MusicBrainz ralentit : une nouvelle tentative
            delay(3000)
            val again = get(url, true)
            d = again.first; status = again.second
        }
        SourceError.http(status)?.let { throw it }
        return parseObject(d.toString(Charsets.UTF_8))
    }

    suspend fun searchReleases(artist: String, album: String): List<MBRelease> {
        var q = "release:" + lucene(album)
        if (artist.isNotEmpty()) q += " AND artist:" + lucene(artist)
        return json(mbURL("release", mapOf("query" to q, "limit" to "10")), musicBrainz = true).objects("releases").map(MBParse::release)
    }

    suspend fun release(id: String): MBRelease =
        MBParse.release(json(mbURL("release/$id", mapOf("inc" to "recordings+artist-credits+genres+release-groups")), musicBrainz = true))

    suspend fun searchRecordings(artist: String, title: String): List<JsonObject> {
        var q = "recording:" + lucene(title)
        if (artist.isNotEmpty()) q += " AND artist:" + lucene(artist)
        return json(mbURL("recording", mapOf("query" to q, "limit" to "10")), musicBrainz = true).objects("recordings")
    }

    /** Image (octets) si l'adresse répond par une image. */
    suspend fun image(url: String): ByteArray? {
        val (d, status) = try { get(url) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { return null }
        if (status != 200 || d.size <= 1000) return null
        val jpeg = d[0] == 0xFF.toByte() && d[1] == 0xD8.toByte()
        val png = d[0] == 0x89.toByte() && d[1] == 0x50.toByte() && d[2] == 0x4E.toByte() && d[3] == 0x47.toByte()
        return if (jpeg || png) d else null
    }

    /** Pochette : Cover Art Archive (sortie, puis groupe de sorties), sinon recherche iTunes. */
    suspend fun cover(release: MBRelease?, artist: String, album: String): ByteArray? {
        if (release != null) {
            val urls = listOf("https://coverartarchive.org/release/${release.id}/front-1200") +
                listOfNotNull(release.releaseGroupID?.let { "https://coverartarchive.org/release-group/$it/front-1200" })
            for (u in urls) image(u)?.let { return it }
        }
        return itunesCover(artist, album)
    }

    suspend fun itunesCover(artist: String, album: String): ByteArray? {
        if (album.isEmpty()) return null
        val u = "https://itunes.apple.com/search?term=" + percentEncode("$artist $album") + "&entity=album&limit=10"
        val d = try { json(u) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { return null }
        val pick = d.objects("results").firstOrNull {
            Similarity.ratio(it["collectionName"].str(), album) >= 0.8 && (artist.isEmpty() || Similarity.ratio(it["artistName"].str(), artist) >= 0.8)
        } ?: return null
        val art = pick["artworkUrl100"].str()
        if (art.isEmpty()) return null
        return image(art.replace("100x100bb", "1200x1200bb"))
    }

    /** Photo d'artiste : fiche MusicBrainz → Wikidata (image P18) → Wikimedia Commons. */
    suspend fun artistPhoto(name: String, artistID: String?): ByteArray? {
        suspend fun obj(u: String, mb: Boolean) = try { json(u, mb) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { null }
        var id = artistID
        if (id == null) {
            val d = obj(mbURL("artist", mapOf("query" to "artist:" + lucene(name), "limit" to "5")), true) ?: return null
            id = d.objects("artists").firstOrNull { normalizeName(it["name"].str()) == normalizeName(name) && (it["score"].int() ?: 0) >= 90 }
                ?.let { it["id"].str() }
        }
        if (id.isNullOrEmpty()) return null
        val a = obj(mbURL("artist/$id", mapOf("inc" to "url-rels")), true) ?: return null
        val wikidata = a.objects("relations").firstOrNull { it["type"].str() == "wikidata" }?.obj("url")?.let { it["resource"].str() }
        val qid = wikidata?.split("/")?.lastOrNull()?.takeIf { it.startsWith("Q") } ?: return null
        val e = obj("https://www.wikidata.org/wiki/Special:EntityData/$qid.json", false) ?: return null
        val p18 = e.obj("entities")?.obj(qid)?.obj("claims")?.objects("P18")?.firstOrNull() ?: return null
        val file = p18.obj("mainsnak")?.obj("datavalue")?.get("value").stringOrNull() ?: return null
        return image("https://commons.wikimedia.org/wiki/Special:FilePath/" + pathEncode(file.replace(" ", "_")) + "?width=600")
    }
}

// MARK: - Traitement d'un album

/** Résultat du traitement d'un album : décision, corrections et images à enregistrer. */
class EnrichResult(
    val decision: AlbumDecision,
    val corrections: Map<String, LocalCorrection> = emptyMap(),
    /** Photo d'artiste trouvée (clé normalisée → octets, ou null si aucune). */
    var artistPhoto: Pair<String, ByteArray?>? = null,
    var cover: ByteArray? = null,
)

class MetadataEnricher(val client: MetadataClient = MetadataClient()) {
    companion object {
        /** Signature des fichiers d'un album (l'album est retraité si elle change). */
        fun signature(a: LocalAlbum): String = MD5.hex(a.entries.map { "${it.file.path}:${it.file.size}" }.sorted().joinToString("\n"))

        /**
         * Albums à traiter : sans décision, ou dont les fichiers ont changé (sauf « Laisser tel quel ») ; « rien trouvé »
         * retenté au bout de 30 jours.
         */
        fun pending(lib: LocalLibrary): List<LocalAlbum> = lib.rawAlbums.filter { a ->
            val d = lib.index.decisions[a.key] ?: return@filter true
            when {
                d.state == AlbumDecision.State.kept -> false
                d.signature != signature(a) -> true
                else -> d.state == AlbumDecision.State.notFound && nowSeconds() - d.date > 30 * 86400
            }
        }
    }

    /** Reconnaît un album (ou un titre isolé) et prépare corrections, pochette et photo d'artiste. */
    suspend fun process(a: LocalAlbum, index: LocalIndex): EnrichResult {
        val sig = signature(a)
        val q = AlbumQuery(a)
        val lonely = a.entries.size == 1 && (a.title.isEmpty() || "album" in a.entries[0].file.inferred)
        var release: MBRelease? = null
        var corrections: Map<String, LocalCorrection> = emptyMap()
        var decision = AlbumDecision(AlbumDecision.State.notFound, signature = sig)

        val item = q.items.firstOrNull()
        if (lonely && item != null && item.title.isNotEmpty()) {
            val recs = client.searchRecordings(primaryArtist(item.artist), item.title)
            val picked = Matcher.pickRecording(item, recs)
            val f = index.files[item.path]
            if (picked != null && f != null) {
                val (t, r) = picked
                var c = LocalCorrection(releaseID = r.id, artistID = r.artistID)
                if (Similarity.ratio(f.tags.title, t.title) >= 0.6 || "title" in f.inferred) c = c.copy(title = t.title)
                if (f.tags.artist.isEmpty() || "artist" in f.inferred || Similarity.ratio(f.tags.artist, t.artist) >= 0.6) c = c.copy(artist = t.artist)
                if (f.tags.album.isEmpty() || "album" in f.inferred) c = c.copy(album = r.title, albumArtist = LocalLibrary.displayArtist(r.artist))
                if (f.tags.year == null) c = c.copy(year = r.year)
                corrections = mapOf(item.path to c)
                release = r
                decision = AlbumDecision(AlbumDecision.State.applied, signature = sig)
            }
        } else if (a.title.isNotEmpty()) {
            val found = client.searchReleases(q.artist, q.album)
            // Détail (titres et durées) des 3 sorties les plus prometteuses d'après le nom et le nombre de pistes.
            val short = found.map { it to Matcher.score(q, it).first }.sortedByDescending { it.second }.take(3).filter { it.second >= 0.35 }
            val detailed = mutableListOf<MBRelease>()
            for ((r, _) in short) {
                try { detailed += client.release(r.id) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {}
            }
            when (val o = Matcher.decide(q, detailed)) {
                is Matcher.Outcome.Sure -> {
                    release = o.release
                    corrections = Matcher.corrections(q, o.release, index.files)
                    decision = AlbumDecision(AlbumDecision.State.applied, signature = sig)
                }
                is Matcher.Outcome.Review -> decision = AlbumDecision(AlbumDecision.State.review, o.proposals, sig)
                Matcher.Outcome.None -> {}
            }
        }

        val result = EnrichResult(decision, corrections)
        // Pochette : seulement si l'album n'en a pas (ou si on a reconnu l'album : image officielle en grand).
        if (release != null || a.cover == null) {
            result.cover = client.cover(release, release?.artist ?: q.artist, release?.title ?: q.album)
        }
        // Photo d'artiste (une fois par artiste ; pas pour les compilations).
        val artistName = release?.let { LocalLibrary.displayArtist(it.artist) } ?: a.artist
        val key = normalizeName(artistName)
        if (key.isNotEmpty() && artistName != LocalLibrary.variousArtists && index.artistPhotos[key] == null) {
            result.artistPhoto = key to client.artistPhoto(artistName, release?.artistID)
        }
        return result
    }

    /** Choix de l'utilisateur dans « À vérifier » : corrections de la sortie choisie. */
    suspend fun apply(releaseID: String, a: LocalAlbum, index: LocalIndex): EnrichResult {
        val r = client.release(releaseID)
        val result = EnrichResult(AlbumDecision(AlbumDecision.State.applied, signature = signature(a)),
            Matcher.corrections(AlbumQuery(a), r, index.files, LocalCorrection.Origin.user))
        result.cover = client.cover(r, r.artist, r.title)
        return result
    }
}

/** Enregistre le résultat d'un album ; les images sont écrites dans coversDir. */
fun LocalIndex.store(r: EnrichResult, album: LocalAlbum, coversDir: File) {
    decisions[album.key] = r.decision
    var coverName: String? = null
    r.cover?.let { d ->
        val name = LocalScanner.coverName(d)
        writeAtomic(File(coversDir, name), d)
        coverName = name
    }
    if (r.decision.state == AlbumDecision.State.applied) {
        for (e in album.entries) if (e.file.path !in r.corrections) corrections.remove(e.file.path)
        for ((p, c) in r.corrections) corrections[p] = c.copy(cover = coverName)
    }
    if (coverName != null && r.decision.state != AlbumDecision.State.applied) {
        // Album non reconnu mais pochette trouvée (iTunes) : gardée seule.
        for (e in album.entries) corrections[e.file.path] = (corrections[e.file.path] ?: LocalCorrection()).copy(cover = coverName)
    }
    r.artistPhoto?.let { (k, data) ->
        if (data != null) {
            val name = LocalScanner.coverName(data, "artiste-")
            writeAtomic(File(coversDir, name), data)
            artistPhotos[k] = name
        } else artistPhotos[k] = ""
    }
}
