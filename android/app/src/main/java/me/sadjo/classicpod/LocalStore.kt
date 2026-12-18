package me.sadjo.classicpod

import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import me.sadjo.classicpod.core.AlbumDecision
import me.sadjo.classicpod.core.AppSettings
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.LINKED_PREFIX
import me.sadjo.classicpod.core.ListedFile
import me.sadjo.classicpod.core.LocalAlbum
import me.sadjo.classicpod.core.LocalFormats
import me.sadjo.classicpod.core.LocalIndex
import me.sadjo.classicpod.core.LocalLibrary
import me.sadjo.classicpod.core.LocalListing
import me.sadjo.classicpod.core.LocalScanner
import me.sadjo.classicpod.core.LocalSource
import me.sadjo.classicpod.core.LocalTags
import me.sadjo.classicpod.core.MetadataEnricher
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.TransferCore
import me.sadjo.classicpod.core.safeRelativePath
import me.sadjo.classicpod.core.store
import me.sadjo.classicpod.core.tr
import me.sadjo.classicpod.core.writeAtomic
import java.io.File
import java.io.InputStream
import kotlin.coroutines.cancellation.CancellationException

// « Mes fichiers » sur Android : fichiers copiés dans l'app (filesDir/MesFichiers : import et transfert Wi-Fi) et
// dossiers liés (accès SAF, lus sur place, jamais modifiés ni supprimés). Index et pochettes dans
// filesDir/MesFichiersDonnees. Parcours incrémental, tags par MediaMetadataRetriever, mise à jour des infos en ligne
// album par album (MetadataEnricher du cœur).

/** Dossier lié : accès SAF gardé (URI d'arbre) ; ses titres ont des chemins « lie:<id>/… ». */
@Serializable
data class LinkedFolder(val id: Int, val uri: String, val name: String) {
    val prefix: String get() = "$LINKED_PREFIX$id"
}

class LocalStore(private val context: Context, private val scope: CoroutineScope) {
    /** Fichiers copiés dans l'app (import, transfert Wi-Fi). */
    val root = File(context.filesDir, "MesFichiers").apply { mkdirs() }
    private val dataDir = File(context.filesDir, "MesFichiersDonnees").apply { mkdirs() }
    val coversDir = File(dataDir, "pochettes").apply { mkdirs() }
    private val indexFile = File(dataDir, "index.json")
    private val prefs = context.getSharedPreferences("classicpod", Context.MODE_PRIVATE)
    private val resolver get() = context.contentResolver

    /** Index : modifié seulement sous ce verrou (parcours, résultats en ligne, choix de l'utilisateur). */
    private val lock = Mutex()
    private val index: LocalIndex = LocalIndex.decode(runCatching { indexFile.readText() }.getOrNull())
    private var source: LocalSource? = null

    val linked = mutableStateListOf<LinkedFolder>()

    // État affiché (écran « Mes fichiers », accueil).
    /** Incrémenté à chaque nouvelle bibliothèque. */
    var version by mutableIntStateOf(0); private set
    var scanning by mutableStateOf(false); private set
    /** Ligne d'état : copie en cours, lecture des fichiers… */
    var status by mutableStateOf<String?>(null); private set
    var enriching by mutableStateOf(false); private set
    var enrichDone by mutableIntStateOf(0); private set
    var enrichTotal by mutableIntStateOf(0); private set
    /** Mise à jour en ligne en pause (réseau, 4G / 5G) : raison. */
    var enrichPaused by mutableStateOf<String?>(null); private set

    // Fourni par l'app.
    var settings: () -> AppSettings = { AppSettings() }
    /** Raison d'attendre pour aller en ligne (null = on peut). */
    var blocker: () -> String? = { null }
    var onChange: () -> Unit = {}
    /** Nouvelle bibliothèque (listes ouvertes à recharger). */
    var onLibrary: () -> Unit = {}
    var message: (String) -> Unit = {}
    /** Crée la connexion « Mes fichiers » si elle n'existe pas encore (premier import). */
    var ensureConnection: () -> Unit = {}

    private var scanJob: Job? = null
    private var scanAgain = false
    private var enrichJob: Job? = null
    private var importJob: Job? = null
    private val enricher = MetadataEnricher()

    companion object {
        const val LINKED_KEY = "classicpod.mesfichiers.lies"
        private val linkedSer = ListSerializer(LinkedFolder.serializer())
    }

    init {
        prefs.getString(LINKED_KEY, null)?.let { runCatching { Http.json.decodeFromString(linkedSer, it) }.getOrNull() }?.let { linked.addAll(it) }
    }

    /** Connexion (une seule) : adaptateur partagé, mis à jour à chaque rescan. */
    fun source(id: String): LocalSource {
        source?.takeIf { it.id == id }?.let { return it }
        return LocalSource(id, root, coversDir, index.snapshot()).also { source = it }
    }

    val library: LocalLibrary? get() = source?.library

    /** Connexion retirée : plus de bibliothèque ni de mise à jour en ligne. */
    fun detach() { stopEnrich(); source = null }
    val isEmpty: Boolean get() = index.isEmpty

    /** Albums dont la correspondance est à vérifier. */
    fun reviewAlbums(): List<Pair<LocalAlbum, AlbumDecision>> {
        val lib = library ?: return emptyList()
        return lib.rawAlbums.mapNotNull { a -> lib.index.decisions[a.key]?.takeIf { it.state == AlbumDecision.State.review }?.let { a to it } }
    }

    private suspend fun publish() {
        val snap = lock.withLock { index.snapshot() }
        source?.update(snap)
        withContext(Dispatchers.Main) { version++; onChange(); onLibrary() }
    }

    private suspend fun saveLocked() = withContext(Dispatchers.IO) { writeAtomic(indexFile, index.encode().toByteArray()) }

    // MARK: - Parcours

    /** Relit les dossiers (au lancement, au retour au premier plan, à l'ouverture, après import ou transfert). */
    fun rescan() {
        if (scanJob?.isActive == true) { scanAgain = true; return }
        scanJob = scope.launch {
            scanning = true
            try {
                do {
                    scanAgain = false
                    scanOnce()
                } while (scanAgain)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                android.util.Log.w("ClassicPod", "Mes fichiers : parcours", e)
            } finally {
                scanning = false; status = null
                onChange()
            }
            enrich()
        }
    }

    private var soonJob: Job? = null

    /** Rescan un peu plus tard (fichiers reçus en série par le transfert Wi-Fi). */
    fun rescanSoon() {
        soonJob?.cancel()
        soonJob = scope.launch { delay(1500); rescan() }
    }

    private suspend fun scanOnce() {
        val folders = linked.toList()
        val before = lock.withLock { index.snapshot() }
        val listing = withContext(Dispatchers.IO) {
            var l = LocalScanner.list(root, LocalFormats.android)
            for (f in folders) {
                l += try { listTree(Uri.parse(f.uri), f.prefix + "/", withImages = true) }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) {
                    // Dossier momentanément illisible (carte retirée, accès perdu) : ses fichiers sont gardés tels quels.
                    android.util.Log.w("ClassicPod", "Mes fichiers : dossier lié ${f.name}", e)
                    keptListing(before, f.prefix + "/")
                }
            }
            l
        }
        val uris = (listing.audio + listing.images).mapValues { it.value.uri }
        lock.withLock {
            val n = withContext(Dispatchers.IO) {
                LocalScanner.scan(listing, coversDir, index, { p -> open(p, uris[p]) }, { p -> readTags(p, uris[p]) }) { i, total ->
                    if (total > 5 && i < total) scope.launch(Dispatchers.Main) { status = tr("Lecture des fichiers : {0}/{1}", i, total) }
                }
            }
            withContext(Dispatchers.IO) {
                LocalScanner.cleanCovers(coversDir, index)
                if (n > 0 || !indexFile.exists() || index.files.size != before.files.size || index.documents != before.documents) saveLocked()
            }
        }
        publish()
    }

    /** Entrées actuelles d'un dossier lié (gardées si le dossier ne peut pas être lu). */
    private fun keptListing(index: LocalIndex, prefix: String) = LocalListing(
        index.files.values.filter { it.path.startsWith(prefix) }.associate { it.path to ListedFile(it.size, it.modified, index.documents[it.path]) },
        index.documents.filterKeys { it.startsWith(prefix) && LocalFormats.extension(it) in LocalFormats.images }.mapValues { ListedFile(0, 0.0, it.value) })

    private fun open(path: String, uri: String?): InputStream? =
        if (path.startsWith(LINKED_PREFIX)) uri?.let { resolver.openInputStream(Uri.parse(it)) } else File(root, path).takeIf { it.isFile }?.inputStream()

    /** Tags par MediaMetadataRetriever (ID3, MP4, Ogg…), pochette intégrée comprise. */
    private fun readTags(path: String, uri: String?): Pair<LocalTags, ByteArray?> {
        val r = MediaMetadataRetriever()
        try {
            if (path.startsWith(LINKED_PREFIX)) r.setDataSource(context, Uri.parse(uri ?: return LocalTags() to null))
            else r.setDataSource(File(root, path).path)
            fun s(key: Int) = r.extractMetadata(key)?.trim().orEmpty()
            fun number(key: Int) = s(key).substringBefore('/').trim().toIntOrNull() ?: 0
            val year = (s(MediaMetadataRetriever.METADATA_KEY_YEAR).ifEmpty { s(MediaMetadataRetriever.METADATA_KEY_DATE) })
                .take(4).toIntOrNull()?.takeIf { it > 1000 }
            val tags = LocalTags(
                title = s(MediaMetadataRetriever.METADATA_KEY_TITLE),
                artist = s(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                albumArtist = s(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST),
                album = s(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                genre = s(MediaMetadataRetriever.METADATA_KEY_GENRE).let { g -> if (Regex("""\(\d+\)""").matches(g)) "" else g },
                track = number(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER),
                disc = number(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER),
                year = year,
                duration = ((s(MediaMetadataRetriever.METADATA_KEY_DURATION).toLongOrNull() ?: 0L) + 500).div(1000).toInt(),
            )
            return tags to r.embeddedPicture
        } catch (e: Exception) {
            return LocalTags() to null
        } finally {
            runCatching { r.release() }
        }
    }

    /** Parcours d'un dossier SAF (DocumentsContract) : fichiers audio (et images) avec leur adresse. */
    private fun listTree(tree: Uri, prefix: String, withImages: Boolean): LocalListing {
        val audio = HashMap<String, ListedFile>()
        val images = HashMap<String, ListedFile>()
        val cols = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED)
        fun walk(docID: String, rel: String, depth: Int) {
            if (depth > 30) return
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docID)
            val c = resolver.query(children, cols, null, null, null) ?: throw SourceError.Unavailable(tr("Dossier illisible"))
            val dirs = mutableListOf<Pair<String, String>>()
            c.use {
                while (it.moveToNext()) {
                    val id = it.getString(0) ?: continue
                    val name = it.getString(1) ?: continue
                    if (name.startsWith(".")) continue
                    if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (name !in LocalScanner.skipped) dirs += id to "$rel$name/"
                        continue
                    }
                    val ext = LocalFormats.extension(name)
                    val isAudio = ext in LocalFormats.android
                    if (!isAudio && !(withImages && ext in LocalFormats.images)) continue
                    val f = ListedFile(if (it.isNull(3)) 0 else it.getLong(3), if (it.isNull(4)) 0.0 else it.getLong(4) / 1000.0,
                        DocumentsContract.buildDocumentUriUsingTree(tree, id).toString())
                    if (isAudio) audio[rel + name] = f else images[rel + name] = f
                }
            }
            for ((id, path) in dirs) walk(id, path, depth + 1)
        }
        walk(DocumentsContract.getTreeDocumentId(tree), prefix, 0)
        return LocalListing(audio, images)
    }

    /** Nom affiché d'un dossier SAF. */
    private fun treeName(tree: Uri): String {
        val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        return runCatching {
            resolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull() ?: DocumentsContract.getTreeDocumentId(tree).substringAfterLast(':').substringAfterLast('/').ifEmpty { tr("Dossier") }
    }

    // MARK: - Import (copie dans l'app)

    private fun freeSpace(): Long = runCatching { StatFs(context.filesDir.path).availableBytes }.getOrDefault(0L)

    /** Nom de fichier libre dans un dossier : « Titre.mp3 », sinon « Titre (2).mp3 »… */
    private fun freeTarget(dir: File, name: String, size: Long): File? {
        val first = File(dir, name)
        if (!first.exists()) return first
        if (first.length() == size) return null                     // déjà là
        val base = name.substringBeforeLast('.'); val ext = name.substringAfterLast('.', "")
        for (i in 2..999) {
            val f = File(dir, if (ext.isEmpty()) "$base ($i)" else "$base ($i).$ext")
            if (!f.exists()) return f
        }
        return null
    }

    private fun copy(from: Uri, target: File, onBytes: (Long) -> Unit) {
        target.parentFile?.mkdirs()
        val tmp = File(target.parentFile, "." + target.name + ".part")
        try {
            (resolver.openInputStream(from) ?: throw SourceError.Unavailable(tr("Fichier illisible"))).use { input ->
                tmp.outputStream().use { out ->
                    val buf = ByteArray(256 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        onBytes(n.toLong())
                    }
                }
            }
            if (!tmp.renameTo(target)) throw SourceError.Message(tr("fichier non enregistré"))
        } finally { tmp.delete() }
    }

    private class Item(val uri: Uri, val rel: String, val size: Long)

    /** Fichiers choisis (« Ajouter des fichiers… ») : copiés à la racine de « Mes fichiers ». */
    fun importFiles(uris: List<Uri>) {
        if (uris.isEmpty()) return
        runImport {
            uris.mapNotNull { u ->
                var name: String? = null
                var size = 0L
                runCatching {
                    resolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                        if (it.moveToFirst()) { name = it.getString(0); size = if (it.isNull(1)) 0 else it.getLong(1) }
                    }
                }
                val n = name?.substringAfterLast('/')?.let(::safeRelativePath) ?: return@mapNotNull null
                if (!LocalFormats.isAudio(n)) null else Item(u, n, size)
            }
        }
    }

    /** Dossier choisi (« Ajouter un dossier… ») : copié en entier dans « Mes fichiers », sous son nom. */
    fun importTree(tree: Uri) {
        runImport {
            val name = safeRelativePath(treeName(tree).replace("/", "-")) ?: tr("Dossier")
            val l = listTree(tree, "", withImages = true)
            (l.audio + l.images).mapNotNull { (rel, f) ->
                val safe = safeRelativePath("$name/$rel") ?: return@mapNotNull null
                Item(Uri.parse(f.uri), safe, f.size)
            }
        }
    }

    private fun runImport(list: suspend () -> List<Item>) {
        if (importJob?.isActive == true) { message(tr("Copie déjà en cours")); return }
        importJob = scope.launch {
            try {
                status = tr("Préparation de la copie…"); onChange()
                val items = withContext(Dispatchers.IO) { list() }
                val audio = items.count { LocalFormats.isAudio(it.rel) }
                if (audio == 0) { message(tr("Aucun fichier audio reconnu")); return@launch }
                val total = items.sumOf { it.size }
                if (total + TransferCore.margin > freeSpace()) {
                    message(tr("Espace insuffisant : {0} nécessaires", formatBytes(total + TransferCore.margin))); return@launch
                }
                var copied = 0
                var skipped = 0
                var failed = 0
                var done = 0L
                for ((i, it) in items.withIndex()) {
                    status = tr("Copie {0}/{1} · {2}", i + 1, items.size, it.rel.substringAfterLast('/')) +
                        if (total > 0) " · ${(done * 100 / total).toInt()} %" else ""
                    onChange()
                    try {
                        withContext(Dispatchers.IO) {
                            val target = File(root, it.rel)
                            val dest = freeTarget(target.parentFile!!, target.name, it.size)
                            if (dest == null) skipped++ else {
                                copy(it.uri, dest) { n -> done += n }
                                if (LocalFormats.isAudio(dest.name)) copied++
                            }
                        }
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { failed++ }
                    done = items.take(i + 1).sumOf { x -> x.size }
                }
                ensureConnection()
                message(when {
                    failed > 0 -> tr("{0} fichier(s) copié(s), {1} en échec", copied, failed)
                    copied == 0 && skipped > 0 -> tr("Déjà dans « Mes fichiers »")
                    else -> tr("{0} fichier(s) ajouté(s) à « Mes fichiers »", copied)
                })
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                message(e.message ?: e.toString())
            } finally {
                status = null; onChange()
            }
            rescan()
        }
    }

    // MARK: - Dossiers liés

    fun link(tree: Uri) {
        val s = tree.toString()
        if (linked.any { it.uri == s }) { message(tr("Dossier déjà lié")); rescan(); return }
        runCatching { resolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            .onFailure { message(tr("Accès au dossier refusé")); return }
        scope.launch {
            val name = withContext(Dispatchers.IO) { treeName(tree) }
            linked += LinkedFolder((linked.maxOfOrNull { it.id } ?: -1) + 1, s, name)
            saveLinked()
            ensureConnection()
            message(tr("« {0} » lié : lu sur place, jamais modifié", name))
            rescan()
        }
    }

    fun unlink(f: LinkedFolder) {
        runCatching { resolver.releasePersistableUriPermission(Uri.parse(f.uri), Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        linked.removeAll { it.id == f.id }
        saveLinked()
        message(tr("« {0} » n'est plus lié (fichiers non touchés)", f.name))
        rescan()
    }

    private fun saveLinked() { prefs.edit().putString(LINKED_KEY, Http.json.encodeToString(linkedSer, linked.toList())).apply() }

    /** Nom affiché d'un dossier de la vue « Dossiers » (« lie:0 » → nom du dossier lié). */
    fun folderLabel(path: String): String {
        val last = path.substringAfterLast('/')
        if (path.startsWith(LINKED_PREFIX) && !path.contains('/')) return linked.firstOrNull { it.prefix == path }?.name ?: last
        return last
    }

    // MARK: - Suppression (fichiers copiés seulement)

    /** Supprime des fichiers copiés ; ceux des dossiers liés ne sont jamais touchés. Renvoie (supprimés, ignorés). */
    fun delete(paths: List<String>): Pair<Int, Int> {
        var n = 0
        var kept = 0
        for (p in paths) {
            if (p.startsWith(LINKED_PREFIX)) { kept++; continue }
            val f = File(root, p)
            if (f.delete()) {
                n++
                var d = f.parentFile
                while (d != null && d != root && d.path.startsWith(root.path) && (d.list()?.none { !it.startsWith(".") && LocalFormats.isAudio(it) || File(d, it).isDirectory } == true)) {
                    // Dossier vidé de sa musique : retiré avec ses images.
                    d.deleteRecursively(); d = d.parentFile
                }
            }
        }
        rescan()
        return n to kept
    }

    /** Supprime tous les fichiers copiés (connexion retirée avec ses fichiers). */
    fun deleteAll() {
        root.listFiles()?.forEach { it.deleteRecursively() }
        rescan()
    }

    val copiedSize: Long get() = index.files.values.filter { !it.path.startsWith(LINKED_PREFIX) }.sumOf { it.size }

    // MARK: - Corrections

    /** « Annuler les corrections » : retour aux tags du fichier, album plus jamais modifié automatiquement. */
    fun revert(album: LocalAlbum) = scope.launch {
        lock.withLock { index.revert(album.key, album.entries.map { it.file.path }); saveLocked() }
        publish()
    }

    /** « Laisser tel quel » (À vérifier). */
    fun keep(album: LocalAlbum) = scope.launch {
        lock.withLock {
            index.decisions[album.key] = AlbumDecision(AlbumDecision.State.kept, signature = MetadataEnricher.signature(album))
            saveLocked()
        }
        publish()
    }

    /** « Rechercher à nouveau » : décision oubliée, album remis dans la file. */
    fun retry(album: LocalAlbum) {
        if (!settings().onlineMetadata) { message(tr("« Compléter les infos en ligne » est désactivé (Réglages)")); return }
        scope.launch {
            lock.withLock { index.decisions.remove(album.key); saveLocked() }
            publish()
            message(tr("Recherche en ligne de « {0} »…", album.title.ifEmpty { LocalLibrary.folderName(album) }))
            enrich()
        }
    }

    /** Proposition choisie dans « À vérifier ». */
    fun choose(album: LocalAlbum, releaseID: String) = scope.launch {
        try {
            val snap = lock.withLock { index.snapshot() }
            val r = withContext(Dispatchers.IO) { enricher.apply(releaseID, album, snap) }
            lock.withLock { withContext(Dispatchers.IO) { index.store(r, album, coversDir); saveLocked() } }
            publish()
            message(tr("Infos de « {0} » mises à jour", album.title))
        } catch (e: CancellationException) { throw e } catch (e: Exception) { message(e.message ?: e.toString()) }
    }

    // MARK: - Mise à jour en ligne

    /** Lance (ou relance) la file : après un parcours, au retour du réseau, réglage activé. */
    fun enrich() {
        if (enrichJob?.isActive == true) return
        if (!settings().onlineMetadata || source == null) { enrichPaused = null; return }
        enrichJob = scope.launch {
            enriching = true
            try { enrichLoop() } finally { enriching = false; onChange() }
        }
    }

    fun stopEnrich() { enrichJob?.cancel(); enrichJob = null; enrichPaused = null; onChange() }

    private suspend fun enrichLoop() {
        val tried = HashSet<String>()
        enrichDone = 0
        var limited = 0
        while (kotlin.coroutines.coroutineContext.isActive) {
            if (!settings().onlineMetadata) { enrichPaused = null; return }
            val lib = LocalLibrary("mesfichiers", lock.withLock { index.snapshot() })
            val pending = MetadataEnricher.pending(lib).filter { it.key !in tried }
            if (pending.isEmpty()) { enrichPaused = null; return }
            blocker()?.let { enrichPaused = it; onChange(); return }
            enrichPaused = null
            enrichTotal = enrichDone + pending.size
            onChange()
            val a = pending.first()
            try {
                val r = withContext(Dispatchers.IO) { enricher.process(a, lib.index) }
                lock.withLock {
                    // Fichiers changés entre-temps : l'album sera repris au prochain passage.
                    if (a.entries.all { index.files[it.file.path]?.size == it.file.size }) withContext(Dispatchers.IO) { index.store(r, a, coversDir); saveLocked() }
                }
                tried += a.key
                enrichDone++
                limited = 0
                publish()
            } catch (e: CancellationException) {
                throw e
            } catch (e: SourceError.RateLimited) {
                if (++limited > 3) { tried += a.key } else { enrichPaused = tr("le service ralentit : reprise dans 1 min"); onChange(); delay(60_000) }
            } catch (e: SourceError) {
                if (e.isNetwork) { enrichPaused = tr("en attente du réseau"); onChange(); return }
                tried += a.key; enrichDone++
            } catch (e: Exception) {
                tried += a.key; enrichDone++
            }
        }
    }
}
