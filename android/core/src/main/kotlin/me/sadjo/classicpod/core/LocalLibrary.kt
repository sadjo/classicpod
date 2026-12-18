package me.sadjo.classicpod.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.text.Collator
import java.text.Normalizer
import java.util.Locale

// « Mes fichiers » : musique déposée par l'utilisateur dans l'app (copie depuis le téléphone, transfert Wi-Fi) ou lue
// sur place dans des dossiers liés (Android, accès SAF). Les fichiers ne sont jamais modifiés : tags lus à l'import,
// corrections trouvées en ligne gardées à côté (LocalIndex), bibliothèque recalculée à partir de l'index (LocalLibrary)
// et servie comme une connexion (LocalSource). Port de ios/Sources/ClassicPodCore/LocalLibrary.swift.

/** Formats lisibles par le lecteur de l'iPhone (AVPlayer) ; Android ajoute ogg et opus (ExoPlayer). */
object LocalFormats {
    val apple: Set<String> = setOf("mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "caf")
    val android: Set<String> = apple + setOf("ogg", "oga", "opus")
    val images: Set<String> = setOf("jpg", "jpeg", "png")

    fun isAudio(path: String, formats: Set<String> = android): Boolean = extension(path) in formats

    /** Extension en minuscules (« » si aucune). */
    fun extension(path: String): String {
        val name = path.substringAfterLast('/')
        val dot = name.lastIndexOf('.')
        return if (dot <= 0) "" else name.substring(dot + 1).lowercase()
    }
}

/** Préfixe des chemins des fichiers d'un dossier lié (Android) : « lie:<n>/Album/01 Titre.mp3 ». */
const val LINKED_PREFIX = "lie:"

/** Espaces ôtées en tête et en fin (équivalent de .whitespaces de Swift : sans les retours à la ligne). */
internal fun String.trimSpaces(): String = trim { it == ' ' || it == '\t' || Character.getType(it) == Character.SPACE_SEPARATOR.toInt() }

/**
 * Chemin relatif sûr (import, transfert Wi-Fi) : segments séparés par « / », sans « .. », « . », segment vide,
 * caractère de contrôle ni « \ ». Renvoie le chemin nettoyé, ou null s'il est refusé.
 */
fun safeRelativePath(raw: String): String? {
    val s = Normalizer.normalize(raw, Normalizer.Form.NFC)
    if (s.startsWith("/") || s.contains("\\") || s.toByteArray(Charsets.UTF_8).size > 1024) return null
    val parts = mutableListOf<String>()
    for (p in s.split("/")) {
        val seg = p.trimSpaces()
        if (seg.isEmpty() || seg == "." || seg == "..") return null
        if (seg.any { it.code < 0x20 || it.code == 0x7f }) return null
        if (seg.toByteArray(Charsets.UTF_8).size > 255) return null
        parts += seg
    }
    return if (parts.isEmpty()) null else parts.joinToString("/")
}

/** Tags lus dans un fichier (ou déduits de son chemin). */
@Serializable
data class LocalTags(
    var title: String = "",
    var artist: String = "",
    var albumArtist: String = "",
    var album: String = "",
    var genre: String = "",
    var track: Int = 0,
    var disc: Int = 0,
    var year: Int? = null,
    var duration: Int = 0,
)

/** Secondes depuis 1970 (dates des corrections et des décisions). */
fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

/**
 * Corrections d'un fichier (trouvées en ligne, ou choisies par l'utilisateur dans « À vérifier ») : champs non null
 * prioritaires sur les tags du fichier.
 */
@Serializable
data class LocalCorrection(
    val title: String? = null,
    val artist: String? = null,
    val albumArtist: String? = null,
    val album: String? = null,
    val genre: String? = null,
    val track: Int? = null,
    val disc: Int? = null,
    val year: Int? = null,
    /** Sortie MusicBrainz (identifiant d'album) et artiste MusicBrainz de l'album. */
    val releaseID: String? = null,
    val artistID: String? = null,
    /** Pochette trouvée en ligne (nom de fichier dans le dossier des pochettes). */
    val cover: String? = null,
    val origin: Origin = Origin.online,
    val date: Double = nowSeconds(),
) {
    @Serializable
    enum class Origin { online, user }
}

/** Un fichier de la bibliothèque. */
@Serializable
data class LocalFile(
    /** Chemin relatif à la racine (« Artiste/Album/01 Titre.mp3 », ou « lie:0/… » pour un dossier lié). */
    val path: String,
    val size: Long,
    /** Date de modification (secondes depuis 1970) : fichier relu seulement si elle ou la taille change. */
    val modified: Double,
    val tags: LocalTags,
    /** Champs déduits du chemin (tags absents) : « title », « artist », « album », « track ». */
    val inferred: Set<String> = emptySet(),
    /** Pochette intégrée au fichier (nom dans le dossier des pochettes). */
    val embeddedCover: String? = null,
) {
    val folder: String get() = path.substringBeforeLast('/', "")
    val fileName: String get() = path.substringAfterLast('/')
}

/** Décision prise pour un album (clé : albumKey calculée sans les corrections). */
@Serializable
data class AlbumDecision(
    val state: State,
    val proposals: List<ReleaseProposal> = emptyList(),
    /** Signature des fichiers de l'album au moment de la décision (album retraité s'il change). */
    val signature: String,
    val date: Double = nowSeconds(),
) {
    @Serializable
    enum class State {
        /** Corrections appliquées (d'office ou choisies). */
        applied,
        /** Correspondance douteuse : propositions à vérifier. */
        review,
        /** Rien trouvé (nouvel essai plus tard, ou par « Rechercher à nouveau »). */
        notFound,
        /** « Laisser tel quel » : plus jamais modifié automatiquement. */
        kept,
    }
}

/** Proposition d'album (MusicBrainz) gardée pour « À vérifier ». */
@Serializable
data class ReleaseProposal(
    val releaseID: String,
    val releaseGroupID: String? = null,
    val title: String,
    val artist: String,
    val year: Int? = null,
    val trackCount: Int,
    val score: Double,
)

/** Index enregistré (JSON) : fichiers lus, corrections, décisions par album, photos d'artistes. */
@Serializable
class LocalIndex(
    val files: MutableMap<String, LocalFile> = LinkedHashMap(),
    val corrections: MutableMap<String, LocalCorrection> = LinkedHashMap(),
    val decisions: MutableMap<String, AlbumDecision> = LinkedHashMap(),
    /** Photo d'artiste (clé : nom normalisé) : nom du fichier, ou "" si aucune trouvée. */
    val artistPhotos: MutableMap<String, String> = LinkedHashMap(),
    /** Images de dossier (cover.jpg…) : chemin du dossier → chemin relatif de l'image. */
    var folderImages: Map<String, String> = emptyMap(),
    /** Android : adresse content:// des fichiers et images des dossiers liés (chemin « lie:… » → URI). */
    var documents: Map<String, String> = emptyMap(),
) {
    val isEmpty: Boolean get() = files.isEmpty()
    val totalSize: Long get() = files.values.sumOf { it.size }

    /** Le fichier doit-il être (re)lu ? */
    fun needsRead(path: String, size: Long, modified: Double): Boolean {
        val f = files[path] ?: return true
        return f.size != size || kotlin.math.abs(f.modified - modified) > 0.5
    }

    /** Retire les fichiers disparus. */
    fun prune(keeping: Set<String>) {
        for (p in files.keys.toList()) if (p !in keeping) { files.remove(p); corrections.remove(p) }
        val folders = files.values.map { it.folder }.toSet()
        folderImages = folderImages.filterKeys { it in folders }
    }

    /** Pochettes encore référencées. */
    val usedCovers: Set<String>
        get() = files.values.mapNotNull { it.embeddedCover }.toSet() + corrections.values.mapNotNull { it.cover } +
            artistPhotos.values.filter { it.isNotEmpty() }

    /** Retire les corrections d'un album (« Annuler les corrections ») ; l'album n'est plus modifié automatiquement. */
    fun revert(album: String, paths: List<String>) {
        for (p in paths) corrections.remove(p)
        decisions[album] = AlbumDecision(AlbumDecision.State.kept, signature = decisions[album]?.signature ?: "")
    }

    /** Copie indépendante (les valeurs sont immuables, seules les tables sont recopiées). */
    fun snapshot(): LocalIndex = LocalIndex(LinkedHashMap(files), LinkedHashMap(corrections), LinkedHashMap(decisions),
        LinkedHashMap(artistPhotos), folderImages, documents)

    fun encode(): String = json.encodeToString(serializer(), this)

    companion object {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false; coerceInputValues = true }
        /** Lecture tolérante : index illisible = index vide (les fichiers seront relus). */
        fun decode(text: String?): LocalIndex =
            if (text.isNullOrBlank()) LocalIndex() else runCatching { json.decodeFromString(serializer(), text) }.getOrElse { LocalIndex() }
    }
}

// MARK: - Bibliothèque

/** Valeurs effectives d'un fichier : correction, sinon tag, sinon déduction du chemin. */
data class LocalEntry(
    val file: LocalFile,
    val title: String,
    val artist: String,
    val albumArtist: String,
    val album: String,
    val genre: String,
    val track: Int,
    val disc: Int,
    val year: Int?,
    val cover: String?,
    val corrected: Boolean,
)

/** Album regroupé (clé stable calculée sur les tags, sans les corrections : décisions et « À vérifier »). */
data class LocalAlbum(
    val key: String,
    val title: String,
    val artist: String,
    val year: Int?,
    val cover: String?,
    val entries: List<LocalEntry>,
)

/** Ordre « naturel » des noms (comme le Finder) : casse ignorée, nombres comparés par leur valeur (2 < 10). */
val standardOrder: Comparator<String> = run {
    val collator = Collator.getInstance(Locale.FRENCH).apply { strength = Collator.SECONDARY }
    val chunk = Regex("\\d+|\\D+")
    Comparator { a, b ->
        val x = chunk.findAll(a).map { it.value }.toList()
        val y = chunk.findAll(b).map { it.value }.toList()
        for (i in 0 until minOf(x.size, y.size)) {
            val p = x[i]; val q = y[i]
            val c = if (p[0].isDigit() && q[0].isDigit()) {
                val pp = p.trimStart('0'); val qq = q.trimStart('0')
                if (pp.length != qq.length) pp.length.compareTo(qq.length) else pp.compareTo(qq)
            } else collator.compare(p, q)
            if (c != 0) return@Comparator c
        }
        if (x.size != y.size) x.size.compareTo(y.size) else a.compareTo(b)
    }
}

class LocalLibrary(val sourceID: String, val index: LocalIndex) {
    val entries: List<LocalEntry>
    val albums: List<LocalAlbum>
    /** Albums calculés sur les seuls tags (file de mise à jour en ligne, décisions). */
    val rawAlbums: List<LocalAlbum>
    private val albumByPath: Map<String, LocalAlbum>

    init {
        val files = index.files.values.sortedWith { a, b -> standardOrder.compare(a.path, b.path) }
        entries = files.map { entry(it, index.corrections[it.path]) }
        val raw = files.map { entry(it, null) }
        rawAlbums = group(raw, index.folderImages)
        // Les albums affichés reprennent la clé de l'album brut de chaque fichier (décisions, couverture).
        val rawKey = HashMap<String, String>()
        for (a in rawAlbums) for (e in a.entries) rawKey[e.file.path] = a.key
        albums = group(entries, index.folderImages) { rawKey[it] }
        albumByPath = HashMap<String, LocalAlbum>().also { m -> for (a in albums) for (e in a.entries) m[e.file.path] = a }
    }

    companion object {
        /** Nom affiché des compilations. */
        val variousArtists: String get() = tr("Artistes divers")

        /** Séparateur entre la clé d'une image et son fichier (la clé du cache change avec le fichier). */
        const val coverMark = "#image="

        fun entry(f: LocalFile, c: LocalCorrection?): LocalEntry {
            val t = f.tags
            return LocalEntry(f, c?.title ?: t.title, c?.artist ?: t.artist, c?.albumArtist ?: t.albumArtist, c?.album ?: t.album,
                c?.genre ?: t.genre, c?.track ?: t.track, c?.disc ?: t.disc, c?.year ?: t.year, c?.cover ?: f.embeddedCover, c != null)
        }

        /**
         * Regroupement en albums : même dossier + même nom d'album, puis fusion des dossiers d'un même album (CD1, CD2)
         * par nom d'album + artiste de l'album. Artiste de l'album : tag, sinon artiste principal commun (« feat. » ôté),
         * sinon « Artistes divers ».
         */
        fun group(entries: List<LocalEntry>, folderImages: Map<String, String>, keyOf: ((String) -> String?)? = null): List<LocalAlbum> {
            val byFolder = LinkedHashMap<String, MutableList<LocalEntry>>()
            for (e in entries) byFolder.getOrPut(e.file.folder + "\u0001" + normalizeName(e.album)) { mutableListOf() } += e
            class Builder(val key: String, val title: String, val artist: String) { val entries = mutableListOf<LocalEntry>() }
            val merged = LinkedHashMap<String, Builder>()
            for (list in byFolder.values) {
                val albumArtist = albumArtistOf(list)
                val title = mostCommon(list.map { it.album })
                val key = if (normalizeName(title).isEmpty()) "dossier:" + list[0].file.folder
                          else normalizeName(albumArtist) + "|" + normalizeName(title)
                merged.getOrPut(key) { Builder(key, title, albumArtist) }.entries += list
            }
            return merged.values.map { b ->
                val sorted = b.entries.sortedWith(compareBy<LocalEntry>({ it.disc }, { it.track }, { it.file.path }))
                // Pochette : « c:<nom> » (dossier des pochettes) ou « f:<chemin> » (image posée dans le dossier de l'album).
                val cover = sorted.firstNotNullOfOrNull { it.cover }?.let { "c:$it" }
                    ?: sorted.firstNotNullOfOrNull { folderImages[it.file.folder] }?.let { "f:$it" }
                val key = keyOf?.let { k -> sorted.firstNotNullOfOrNull { k(it.file.path) } } ?: b.key
                LocalAlbum(key, b.title, b.artist, sorted.mapNotNull { it.year }.minOrNull(), cover, sorted)
            }.sortedWith { x, y -> standardOrder.compare(x.title, y.title) }
        }

        fun albumArtistOf(list: List<LocalEntry>): String {
            val tagged = list.map { it.albumArtist }.filter { it.isNotEmpty() }
            if (tagged.isNotEmpty()) return displayArtist(mostCommon(tagged))
            val mains = list.map { primaryArtist(it.artist) }.filter { it.isNotEmpty() }
            if (mains.isEmpty()) return ""
            val distinct = mains.map(::normalizeName).toSet()
            if (distinct.size == 1 || list.size == 1) return mostCommon(mains)
            // Artiste majoritaire (au moins la moitié des titres), sinon compilation.
            val best = mostCommon(mains)
            val n = mains.count { normalizeName(it) == normalizeName(best) }
            return if (n * 2 >= mains.size) best else variousArtists
        }

        /** Valeur la plus fréquente (orthographe majoritaire), premier rencontré à égalité. */
        fun mostCommon(values: List<String>): String {
            val count = HashMap<String, Int>()
            val first = HashMap<String, String>()
            var best = "" to 0
            for (v in values) {
                if (v.isEmpty()) continue
                val k = normalizeName(v)
                val n = (count[k] ?: 0) + 1
                count[k] = n
                if (k !in first) first[k] = v
                if (n > best.second) best = first[k]!! to n
            }
            return best.first
        }

        /** « Various Artists » de MusicBrainz → libellé de l'app. */
        fun displayArtist(s: String): String =
            if (normalizeName(s) in setOf("variousartists", "artistesdivers", "va", "various")) variousArtists else s

        fun folderName(a: LocalAlbum): String = (a.entries.firstOrNull()?.file?.folder ?: "").substringAfterLast('/')
    }

    // MARK: Listes de l'app

    fun trackID(path: String) = ItemID(sourceID, path)

    fun coverRef(album: LocalAlbum): CoverRef? {
        val c = album.cover ?: return null
        return CoverRef(sourceID, CoverRef.Kind.album, album.key + coverMark + c, album.title)
    }

    fun track(e: LocalEntry, album: LocalAlbum?): Track =
        Track(trackID(e.file.path), e.title.ifEmpty { e.file.fileName.substringBeforeLast('.') }, e.artist, e.album,
            album?.artist ?: e.albumArtist, e.track, e.disc, e.file.tags.duration, cover = album?.let(::coverRef))

    fun albumItem(a: LocalAlbum) =
        AlbumItem(ItemID(sourceID, a.key), a.title.ifEmpty { folderName(a) }, a.artist, a.year, coverRef(a))

    fun album(key: String): LocalAlbum? = albums.firstOrNull { it.key == key }
    fun rawAlbum(key: String): LocalAlbum? = rawAlbums.firstOrNull { it.key == key }
    fun albumOf(path: String): LocalAlbum? = albumByPath[path]

    fun tracks(a: LocalAlbum): List<Track> = a.entries.map { track(it, a) }

    val allTracks: List<Track>
        get() = albums.flatMap(::tracks).sortedWith { x, y -> standardOrder.compare(x.displayTitle, y.displayTitle) }

    /** Artistes : artiste de l'album (les « feat. » ne créent pas de doublons), orthographe majoritaire. */
    val artists: List<ArtistItem> by lazy {
        val names = LinkedHashMap<String, MutableList<String>>()
        val covers = HashMap<String, CoverRef>()
        for (a in albums) {
            if (a.artist.isEmpty()) continue
            val k = normalizeName(a.artist)
            names.getOrPut(k) { mutableListOf() } += a.artist
            if (k !in covers) coverRef(a)?.let { covers[k] = it }
        }
        names.map { (k, v) ->
            val name = mostCommon(v)
            val photo = index.artistPhotos[k]?.takeIf { it.isNotEmpty() }
            val cover = photo?.let { CoverRef(sourceID, CoverRef.Kind.artist, "artist:$k${coverMark}c:$it", name) }
                ?: covers[k]?.let { CoverRef(sourceID, CoverRef.Kind.artist, "artist:$k|${it.id}", name) }
            ArtistItem(ItemID(sourceID, k), name, cover)
        }.sortedWith { x, y -> standardOrder.compare(x.name, y.name) }
    }

    fun albums(artist: String?, genre: String?): List<AlbumItem> = albums.filter { a ->
        (artist == null || normalizeName(a.artist) == artist || a.entries.any { normalizeName(primaryArtist(it.artist)) == artist }) &&
            (genre == null || a.entries.any { normalizeName(it.genre) == genre })
    }.map(::albumItem)

    fun tracks(artist: String?, genre: String?): List<Track> = albums.flatMap { a ->
        a.entries.filter { e ->
            (artist == null || normalizeName(a.artist) == artist || normalizeName(primaryArtist(e.artist)) == artist) &&
                (genre == null || normalizeName(e.genre) == genre)
        }.map { track(it, a) }
    }

    val genres: List<GenreItem> by lazy {
        val names = LinkedHashMap<String, MutableList<String>>()
        for (e in entries) if (e.genre.isNotEmpty()) names.getOrPut(normalizeName(e.genre)) { mutableListOf() } += e.genre
        names.map { (k, v) -> GenreItem(ItemID(sourceID, k), mostCommon(v)) }.sortedWith { x, y -> standardOrder.compare(x.name, y.name) }
    }

    fun search(q: String): SearchResults {
        val n = normalizeName(q)
        if (n.isEmpty()) return SearchResults()
        return SearchResults(
            artists.filter { normalizeName(it.name).contains(n) },
            albums.filter { normalizeName(it.title).contains(n) }.map(::albumItem),
            albums.flatMap { a -> a.entries.filter { normalizeName(it.title).contains(n) }.map { track(it, a) } },
        )
    }

    // MARK: Dossiers

    /** Contenu d'un dossier (« » = racine) : sous-dossiers et titres, dans l'ordre des noms. */
    fun folder(path: String): Pair<List<String>, List<Track>> {
        val prefix = if (path.isEmpty()) "" else "$path/"
        val subs = HashSet<String>()
        val here = mutableListOf<LocalEntry>()
        for (e in entries) {
            if (!e.file.path.startsWith(prefix)) continue
            val rest = e.file.path.substring(prefix.length)
            val slash = rest.indexOf('/')
            if (slash >= 0) subs += prefix + rest.substring(0, slash) else here += e
        }
        val tracks = here.sortedWith { a, b -> standardOrder.compare(a.file.path, b.file.path) }.map { track(it, albumOf(it.file.path)) }
        return subs.sortedWith(standardOrder) to tracks
    }

    /** Fichiers d'un dossier (récursif). */
    fun paths(inFolder: String): List<String> {
        val prefix = if (inFolder.isEmpty()) "" else "$inFolder/"
        return entries.map { it.file.path }.filter { it.startsWith(prefix) }
    }
}

// MARK: - Noms

private val marks = Regex("\\p{M}+")

/** Nom comparable : accents, casse, ponctuation et « The » ignorés (« the Beatles » = « Beatles, The » = « The Beatles »). */
fun normalizeName(s: String): String {
    var t = marks.replace(Normalizer.normalize(s, Normalizer.Form.NFKD), "").lowercase(Locale.ROOT).trimSpaces()
    if (t.startsWith("the ")) t = t.substring(4)
    if (t.endsWith(", the")) t = t.substring(0, t.length - 5)
    t = t.replace("&", "and")
    val sb = StringBuilder()
    var i = 0
    while (i < t.length) {
        val cp = t.codePointAt(i)
        if (Character.isLetterOrDigit(cp)) sb.appendCodePoint(cp)
        i += Character.charCount(cp)
    }
    return sb.toString()
}

/** Artiste principal : « A feat. B », « A ft. B », « A (featuring B) », « A with B » → « A ». */
fun primaryArtist(s: String): String {
    val lower = s.lowercase(Locale.ROOT)
    var cut = s.length
    for (sep in listOf(" feat. ", " feat ", " ft. ", " ft ", " featuring ", " (feat", " [feat", " (ft", " with ")) {
        val i = lower.indexOf(sep)
        if (i in 0 until cut) cut = i
    }
    return s.substring(0, minOf(cut, s.length)).trimSpaces()
}

// MARK: - Déduction depuis le chemin

object PathTags {
    private val leadingNumber = Regex("""^\s*(\d{1,2}[-.])?\d{1,3}(\s*[-._)]\s*|\s+)""")
    private val discFolder = Regex("""^(cd|disc|disque|disk)\s*\d+$""", RegexOption.IGNORE_CASE)

    /**
     * Complète les tags absents d'après le chemin : « Artiste/Album/01 - Titre.mp3 », « Artiste - Titre.mp3 ».
     * Modifie `tags` et renvoie les champs déduits.
     */
    fun fill(tags: LocalTags, path: String): Set<String> {
        val inferred = mutableSetOf<String>()
        val parts = path.split("/").filter { it.isNotEmpty() }
        val last = parts.lastOrNull() ?: path
        var name = if (last.lastIndexOf('.') > 0) last.substringBeforeLast('.') else last
        // Numéro en tête : « 01 », « 1-02 », « 01. », « 01 - ».
        var number = 0
        var disc = 0
        leadingNumber.find(name)?.let { m ->
            val digits = m.value.split(Regex("\\D+")).filter { it.isNotEmpty() }.mapNotNull { it.toIntOrNull() }
            if (digits.size == 2) { disc = digits[0]; number = digits[1] } else number = digits.firstOrNull() ?: 0
            val rest = name.substring(m.range.last + 1)
            if (rest.isNotEmpty()) name = rest
        }
        var artistFromName: String? = null
        val dash = name.indexOf(" - ")
        if (dash >= 0) {
            artistFromName = name.substring(0, dash).trimSpaces()
            name = name.substring(dash + 3)
        }
        val title = name.replace("_", " ").trimSpaces()
        if (tags.title.isEmpty() && title.isNotEmpty()) { tags.title = title; inferred += "title" }
        if (tags.track == 0 && number > 0) { tags.track = number; inferred += "track" }
        if (tags.disc == 0 && disc > 0) tags.disc = disc
        val folders = parts.dropLast(1)
        val album = folders.lastOrNull()
        if (tags.album.isEmpty() && album != null && (!isDiscFolder(album) || folders.size >= 2)) {
            tags.album = if (isDiscFolder(album)) folders[folders.size - 2] else album
            inferred += "album"
        }
        if (tags.artist.isEmpty()) {
            if (!artistFromName.isNullOrEmpty()) { tags.artist = artistFromName; inferred += "artist" }
            else {
                val rest = folders.filter { !isDiscFolder(it) }
                if (rest.size >= 2) { tags.artist = rest[rest.size - 2]; inferred += "artist" }
            }
        }
        // Dossier « Artiste - Album ».
        if ("album" in inferred) {
            val r = tags.album.indexOf(" - ")
            if (r >= 0) {
                val a = tags.album.substring(0, r)
                val b = tags.album.substring(r + 3)
                if ("artist" in inferred || tags.artist.isEmpty()) { tags.artist = a; inferred += "artist" }
                if (normalizeName(a) == normalizeName(tags.artist)) tags.album = b
            }
        }
        return inferred
    }

    fun isDiscFolder(s: String): Boolean = discFolder.matches(s)
}

// MARK: - Connexion « Mes fichiers »

/**
 * Connexion « Mes fichiers » : bibliothèque recalculée à chaque rescan (update), fichiers lus sur place : fichier de
 * `root`, ou adresse content:// (dossier lié, chemin « lie:… ») notée dans l'index.
 */
class LocalSource(override val id: String, val root: File, val coversDir: File, index: LocalIndex = LocalIndex()) : MusicSource {
    override val kind: SourceKind get() = SourceKind.local
    override val hasGenres: Boolean get() = library.genres.isNotEmpty()

    @Volatile var library: LocalLibrary = LocalLibrary(id, index); private set

    fun update(index: LocalIndex) { library = LocalLibrary(id, index) }

    /** Adresse d'un fichier (file:… dans `root`, content://… dans un dossier lié). */
    fun location(path: String): String? =
        if (path.startsWith(LINKED_PREFIX)) library.index.documents[path] else File(root, path).toURI().toString()

    override suspend fun artists(): List<ArtistItem> = library.artists
    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?): List<AlbumItem> = library.albums(artist?.id?.raw, genre?.id?.raw)
    override suspend fun tracks(album: AlbumItem): List<Track> {
        val l = library
        return l.album(album.id.raw)?.let(l::tracks) ?: emptyList()
    }
    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track> =
        if (artist == null && genre == null) library.allTracks else library.tracks(artist?.id?.raw, genre?.id?.raw)
    override suspend fun genres(): List<GenreItem> = library.genres
    override suspend fun playlists(): List<PlaylistItem> = emptyList()
    override suspend fun tracks(playlist: PlaylistItem): List<Track> = emptyList()
    override suspend fun search(query: String): SearchResults = library.search(query)
    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource {
        val path = track.id.raw
        if (path.startsWith(LINKED_PREFIX)) {
            return library.index.documents[path]?.let { StreamSource.Content(it) } ?: throw SourceError.Unavailable(tr("Fichier introuvable"))
        }
        val f = File(root, path)
        if (!f.exists()) throw SourceError.Unavailable(tr("Fichier introuvable"))
        return StreamSource.File(f.path)
    }
    /** Image d'un album ou d'un artiste : fichier noté après le dernier « #image= ». */
    override suspend fun coverURLs(cover: CoverRef): List<String> {
        val r = cover.id.lastIndexOf(LocalLibrary.coverMark)
        if (r < 0) return emptyList()
        val name = cover.id.substring(r + LocalLibrary.coverMark.length)
        return when {
            name.startsWith("f:") -> listOfNotNull(location(name.substring(2)))
            name.startsWith("c:") -> listOf(File(coversDir, name.substring(2)).toURI().toString())
            else -> emptyList()
        }
    }
    override suspend fun check() {}
}
