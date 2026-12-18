package me.sadjo.classicpod.core

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import java.io.InputStream
import java.util.Base64

// Parcours de « Mes fichiers » : fichiers audio et images de dossier (cover.jpg…), relus seulement s'ils ont changé.
// La liste vient du dossier de l'app (list) ou, sur Android, des dossiers liés (parcours SAF fait par l'app) ; la
// lecture des tags est fournie par l'app (MediaMetadataRetriever) ; les FLAC sont lus ici (FLACTags).
// Port de ios/Sources/ClassicPodCore/LocalScan.swift.

/** Fichier trouvé : taille, date (secondes depuis 1970) et, pour un dossier lié, son adresse content://. */
data class ListedFile(val size: Long, val modified: Double, val uri: String? = null)

/** Fichiers trouvés (chemin relatif → fichier) : audio et images. */
data class LocalListing(val audio: Map<String, ListedFile> = emptyMap(), val images: Map<String, ListedFile> = emptyMap()) {
    operator fun plus(o: LocalListing) = LocalListing(audio + o.audio, images + o.images)
}

/** Tags et pochette intégrée d'un fichier (chemin relatif). */
typealias LocalTagReader = suspend (String) -> Pair<LocalTags, ByteArray?>

object LocalScanner {
    /** Dossiers jamais parcourus (dépôt temporaire, corbeille). */
    val skipped: Set<String> = setOf("Inbox", ".Trash")
    /** Noms d'image de dossier, par ordre de préférence. */
    val folderImageNames = listOf("cover", "folder", "front", "album", "albumart", "pochette")

    /** Fichiers d'un dossier du téléphone (fichiers et dossiers cachés ignorés). */
    fun list(root: File, formats: Set<String> = LocalFormats.android): LocalListing {
        val audio = HashMap<String, ListedFile>()
        val images = HashMap<String, ListedFile>()
        fun walk(dir: File, prefix: String) {
            for (f in dir.listFiles() ?: return) {
                if (f.name.startsWith(".")) continue
                val rel = prefix + f.name
                if (f.isDirectory) {
                    if (f.name !in skipped) walk(f, "$rel/")
                    continue
                }
                val ext = LocalFormats.extension(f.name)
                if (ext in formats) audio[rel] = ListedFile(f.length(), f.lastModified() / 1000.0)
                else if (ext in LocalFormats.images) images[rel] = ListedFile(f.length(), f.lastModified() / 1000.0)
            }
        }
        walk(root, "")
        return LocalListing(audio, images)
    }

    /** Meilleure image d'un dossier : nom connu (cover.jpg…), sinon la seule image du dossier. */
    fun folderImage(candidates: List<String>): String? {
        for (n in folderImageNames) {
            candidates.firstOrNull { it.substringAfterLast('/').substringBeforeLast('.').lowercase() == n }?.let { return it }
        }
        return if (candidates.size == 1) candidates[0] else null
    }

    /**
     * Met l'index à jour : nouveaux fichiers et fichiers modifiés lus, disparus retirés. Les pochettes intégrées sont
     * écrites dans coversDir (nom = empreinte de l'image : une seule copie par album). Renvoie le nombre de fichiers lus.
     * `open` ouvre un fichier (lecture des FLAC ici même) ; `reader` lit les tags des autres formats.
     */
    suspend fun scan(listing: LocalListing, coversDir: File, index: LocalIndex, open: (String) -> InputStream?, reader: LocalTagReader,
                     progress: ((Int, Int) -> Unit)? = null): Int {
        index.prune(listing.audio.keys)
        index.folderImages = listing.images.keys.groupBy { it.substringBeforeLast('/', "") }
            .mapNotNull { (folder, list) -> folderImage(list.sortedWith(standardOrder))?.let { folder to it } }.toMap()
        index.documents = (listing.audio + listing.images).mapNotNull { (k, v) -> v.uri?.let { k to it } }.toMap()
        val todo = listing.audio.filter { index.needsRead(it.key, it.value.size, it.value.modified) }.keys.sorted()
        coversDir.mkdirs()
        for ((i, path) in todo.withIndex()) {
            currentCoroutineContext().ensureActive()
            progress?.invoke(i, todo.size)
            var read: Pair<LocalTags, ByteArray?>? = null
            if (LocalFormats.extension(path) == "flac") read = runCatching { open(path)?.use { FLACTags.read(it) } }.getOrNull()
            val (tags, picture) = read ?: runCatching { reader(path) }.getOrElse { LocalTags() to null }
            val inferred = PathTags.fill(tags, path)
            var cover: String? = null
            if (picture != null && picture.size > 200) {
                val name = coverName(picture)
                val target = File(coversDir, name)
                if (!target.exists()) writeAtomic(target, picture)
                cover = name
            }
            val l = listing.audio.getValue(path)
            index.files[path] = LocalFile(path, l.size, l.modified, tags, inferred, cover)
        }
        progress?.invoke(todo.size, todo.size)
        return todo.size
    }

    /** Parcours d'un dossier du téléphone (tests, transfert). */
    suspend fun scan(root: File, coversDir: File, index: LocalIndex, formats: Set<String> = LocalFormats.android, reader: LocalTagReader): Int =
        scan(list(root, formats), coversDir, index, { p -> File(root, p).takeIf { it.isFile }?.inputStream() }, reader)

    /** Nom d'une image enregistrée : empreinte de son contenu (même règle que l'iPhone). */
    fun coverName(data: ByteArray, prefix: String = ""): String = prefix + MD5.hex(Base64.getEncoder().encodeToString(data)) + ".img"

    /** Images du dossier des pochettes qui ne servent plus. */
    fun cleanCovers(coversDir: File, index: LocalIndex) {
        val used = index.usedCovers
        coversDir.listFiles()?.forEach { if (it.name !in used) it.delete() }
    }
}

/** Écriture dans un fichier temporaire puis renommage (jamais de fichier à moitié écrit). */
fun writeAtomic(target: File, data: ByteArray) {
    target.parentFile?.mkdirs()
    val tmp = File(target.parentFile, "." + target.name + ".tmp")
    runCatching {
        tmp.writeBytes(data)
        if (!tmp.renameTo(target)) { target.delete(); tmp.renameTo(target) }
    }
    tmp.delete()
}

/** Lecture des métadonnées d'un FLAC : STREAMINFO (durée), VORBIS_COMMENT (tags), PICTURE (pochette). */
object FLACTags {
    fun read(input: InputStream): Pair<LocalTags, ByteArray?>? {
        val magic = readFully(input, 4) ?: return null
        if (String(magic, Charsets.ISO_8859_1) != "fLaC") return null
        val blocks = mutableListOf<Pair<Int, ByteArray>>()
        while (true) {
            val head = readFully(input, 4) ?: break
            val last = head[0].toInt() and 0x80 != 0
            val type = head[0].toInt() and 0x7f
            val len = (head[1].toInt() and 0xff shl 16) or (head[2].toInt() and 0xff shl 8) or (head[3].toInt() and 0xff)
            if (type == 0 || type == 4 || type == 6) {
                blocks += type to (readFully(input, len) ?: break)
            } else if (!skipFully(input, len.toLong())) break
            if (last) break
        }
        return parse(blocks)
    }

    private fun readFully(input: InputStream, n: Int): ByteArray? {
        val b = ByteArray(n)
        var done = 0
        while (done < n) {
            val r = input.read(b, done, n - done)
            if (r < 0) return null
            done += r
        }
        return b
    }

    private fun skipFully(input: InputStream, n: Long): Boolean {
        var left = n
        while (left > 0) {
            val s = input.skip(left)
            if (s <= 0) { if (input.read() < 0) return false; left-- } else left -= s
        }
        return true
    }

    fun parse(blocks: List<Pair<Int, ByteArray>>): Pair<LocalTags, ByteArray?> {
        val t = LocalTags()
        var picture: ByteArray? = null
        for ((type, d) in blocks) {
            fun u(i: Int) = d[i].toInt() and 0xff
            when {
                type == 0 && d.size >= 18 -> {
                    val rate = (u(10) shl 12) or (u(11) shl 4) or (u(12) shr 4)
                    val samples = ((u(13) and 0x0f).toLong() shl 32) or (u(14).toLong() shl 24) or (u(15).toLong() shl 16) or
                        (u(16).toLong() shl 8) or u(17).toLong()
                    if (rate > 0) t.duration = Math.round(samples.toDouble() / rate).toInt()
                }
                type == 4 -> for ((k, v) in vorbisComments(d)) apply(t, k, v)
                type == 6 && picture == null -> picture = pictureData(d)
            }
        }
        return t to picture
    }

    fun vorbisComments(d: ByteArray): List<Pair<String, String>> {
        var i = 0
        fun u32(): Int? {
            if (i + 4 > d.size) return null
            val v = (d[i].toInt() and 0xff) or (d[i + 1].toInt() and 0xff shl 8) or (d[i + 2].toInt() and 0xff shl 16) or (d[i + 3].toInt() and 0xff shl 24)
            i += 4
            return v
        }
        val vendor = u32() ?: return emptyList()
        if (vendor < 0 || i + vendor > d.size) return emptyList()
        i += vendor
        val n = u32() ?: return emptyList()
        val out = mutableListOf<Pair<String, String>>()
        repeat(minOf(maxOf(n, 0), 1000)) {
            val len = u32() ?: return out
            if (len < 0 || i + len > d.size) return out
            val s = String(d, i, len, Charsets.UTF_8)
            i += len
            val eq = s.indexOf('=')
            if (eq >= 0) out += s.substring(0, eq).uppercase() to s.substring(eq + 1)
        }
        return out
    }

    /** Champs Vorbis (FLAC, Ogg) → tags. */
    fun apply(t: LocalTags, key: String, value: String) {
        val v = value.trim()
        if (v.isEmpty()) return
        fun number(s: String) = s.split("/").first().trim().toIntOrNull() ?: 0
        when (key) {
            "TITLE" -> if (t.title.isEmpty()) t.title = v
            "ARTIST" -> if (t.artist.isEmpty()) t.artist = v
            "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST" -> if (t.albumArtist.isEmpty()) t.albumArtist = v
            "ALBUM" -> if (t.album.isEmpty()) t.album = v
            "GENRE" -> if (t.genre.isEmpty()) t.genre = v
            "TRACKNUMBER" -> if (t.track == 0) t.track = number(v)
            "DISCNUMBER" -> if (t.disc == 0) t.disc = number(v)
            "DATE", "YEAR", "ORIGINALDATE" -> if (t.year == null) v.take(4).toIntOrNull()?.takeIf { it > 1000 }?.let { t.year = it }
        }
    }

    fun pictureData(d: ByteArray): ByteArray? {
        var i = 0
        fun u32(): Int? {
            if (i + 4 > d.size) return null
            val v = (d[i].toInt() and 0xff shl 24) or (d[i + 1].toInt() and 0xff shl 16) or (d[i + 2].toInt() and 0xff shl 8) or (d[i + 3].toInt() and 0xff)
            i += 4
            return v
        }
        u32() ?: return null                                   // type d'image
        val mimeLen = u32() ?: return null
        if (mimeLen < 0 || i + mimeLen > d.size) return null
        i += mimeLen
        val descLen = u32() ?: return null
        if (descLen < 0 || i + descLen > d.size) return null
        i += descLen + 16
        val len = u32() ?: return null
        if (len <= 0 || i + len > d.size) return null
        return d.copyOfRange(i, i + len)
    }
}
