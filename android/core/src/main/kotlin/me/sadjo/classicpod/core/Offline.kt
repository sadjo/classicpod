package me.sadjo.classicpod.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/**
 * Index des titres gardés sur le téléphone (écoute hors ligne) : titres gardés seuls, albums et playlists gardés entiers.
 * Un fichier n'est effacé que lorsque plus rien ne le référence (titre seul, album ou playlist).
 * Port de ios/Sources/ClassicPodCore/Offline.swift (les modifications renvoient une copie : état immuable).
 */
@Serializable
data class OfflineIndex(
    val entries: Map<String, Entry> = emptyMap(),
    val singles: Set<String> = emptySet(),
    val groups: List<Group> = emptyList(),
) {
    @Serializable
    data class Entry(
        val track: Track,
        /** Nom du fichier dans le dossier hors ligne ; null tant que le téléchargement n'est pas fait. */
        val file: String? = null,
        val size: Long = 0,
        /** Instant de la demande (millisecondes). */
        val added: Long = System.currentTimeMillis(),
    )

    /** Album ou playlist gardé entier. */
    @Serializable
    data class Group(
        val id: ItemID,
        val kind: Kind,
        val title: String,
        val subtitle: String = "",
        val cover: CoverRef? = null,
        val trackKeys: List<String>,
        val added: Long = System.currentTimeMillis(),
    ) {
        @Serializable enum class Kind { album, playlist }
    }

    companion object {
        /**
         * Certains serveurs (Audio Station) renumérotent les morceaux quand leurs fichiers changent d'emplacement : un titre
         * gardé est alors retrouvé par sa signature (connexion, artiste, album, disque, numéro, titre).
         */
        fun signature(t: Track): String {
            val artiste = t.albumArtist.ifEmpty { t.artist }.lowercase()
            return listOf(t.id.source, artiste, t.album.lowercase(), "${t.disc}", "${t.track}", t.title.lowercase()).joinToString("|")
        }

        /** Nom de fichier stable pour un titre (sans caractère spécial). */
        fun fileName(id: ItemID, ext: String): String {
            val safe = buildString { for (c in id.key) append(if (c.isLetterOrDigit() && c.code < 0x80) c else '_') }
            return safe.take(120) + "." + ext
        }

        /** Extension d'un fichier audio d'après son type MIME (repli : mp3). */
        fun ext(mime: String?, suggested: String?): String {
            val e = suggested?.substringAfterLast('.', "")?.lowercase()
            if (suggested != null && suggested.contains('.') && e in listOf("mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "aiff", "alac", "mp4")) return e!!
            val m = mime?.lowercase() ?: ""
            return when {
                "flac" in m -> "flac"
                "mp4" in m || "m4a" in m || "aac" in m -> "m4a"
                "ogg" in m || "opus" in m -> "ogg"
                "wav" in m -> "wav"
                else -> "mp3"
            }
        }

        fun decode(text: String?): OfflineIndex =
            if (text.isNullOrBlank()) OfflineIndex() else runCatching { Http.json.decodeFromString(serializer(), text) }.getOrElse { OfflineIndex() }
    }

    fun encode(): String = Http.json.encodeToString(this)

    /** Clé de l'entrée d'un titre : par identifiant, sinon par signature. */
    fun entryKey(t: Track): String? {
        if (entries.containsKey(t.id.key)) return t.id.key
        val sig = signature(t)
        return entries.entries.firstOrNull { it.value.track.id.source == t.id.source && signature(it.value.track) == sig }?.key
    }

    /** Le titre reprend l'entrée de même signature sous son nouvel identifiant (null : rien à reprendre). */
    fun adopt(t: Track): OfflineIndex? {
        if (entries.containsKey(t.id.key)) return null
        val old = entryKey(t) ?: return null
        if (old == t.id.key) return null
        val e = entries[old] ?: return null
        return copy(
            entries = entries - old + (t.id.key to e.copy(track = t)),
            singles = if (old in singles) singles - old + t.id.key else singles,
            groups = groups.map { g -> g.copy(trackKeys = g.trackKeys.map { if (it == old) t.id.key else it }) },
        )
    }

    /** Album ou playlist gardé : par identifiant, sinon par nom (même connexion, même type), qui adopte l'identifiant. */
    fun adoptGroup(id: ItemID, kind: Group.Kind, title: String): Pair<OfflineIndex, Group?> {
        group(id)?.let { return this to it }
        val i = groups.indexOfFirst { it.id.source == id.source && it.kind == kind && it.title.lowercase() == title.lowercase() }
        if (i < 0) return this to null
        val g = groups[i].copy(id = id)
        return copy(groups = groups.toMutableList().also { it[i] = g }) to g
    }

    // MARK: - Lecture

    /** Titre disponible hors ligne (téléchargement terminé). */
    fun isKept(id: ItemID): Boolean = entries[id.key]?.file != null
    /** Titre demandé (téléchargé ou en attente). */
    fun isWanted(id: ItemID): Boolean = entries.containsKey(id.key)
    fun group(id: ItemID): Group? = groups.firstOrNull { it.id == id }

    /** Titres en attente de téléchargement, dans l'ordre de la demande. */
    val pending: List<Track> get() = entries.values.filter { it.file == null }.sortedBy { it.added }.map { it.track }

    /** Titres disponibles, triés par artiste, album, disque, numéro. */
    val keptTracks: List<Track>
        get() = entries.values.filter { it.file != null }.map { it.track }.sortedWith(
            compareBy({ it.artist.lowercase() }, { it.album.lowercase() }, { it.disc }, { it.track }, { it.title.lowercase() }))

    /** Titres d'un album ou d'une playlist gardés, dans l'ordre d'origine (ceux qui sont téléchargés). */
    fun tracks(g: Group): List<Track> = g.trackKeys.mapNotNull { k -> entries[k]?.takeIf { it.file != null }?.track }
    val totalSize: Long get() = entries.values.sumOf { it.size }
    val isEmpty: Boolean get() = entries.isEmpty()

    // MARK: - Modifications

    /** Garde des titres (seuls si group est null) ; renvoie le nouvel index et les titres à télécharger. */
    fun keep(tracks: List<Track>, group: Group? = null, now: Long = System.currentTimeMillis()): Pair<OfflineIndex, List<Track>> {
        var idx = this
        for (t in tracks) idx.adopt(t)?.let { idx = it }        // déjà gardé sous un ancien identifiant : rien à retélécharger
        val newEntries = idx.entries.toMutableMap()
        val todo = mutableListOf<Track>()
        tracks.forEachIndexed { i, t ->
            if (!newEntries.containsKey(t.id.key)) {
                // Ordre de la demande conservé (même instant pour tout un album, décalé d'une milliseconde par titre).
                newEntries[t.id.key] = Entry(t, added = now + i)
                todo += t
            }
        }
        var newGroups = idx.groups
        var newSingles = idx.singles
        if (group != null) {
            val g = group.copy(trackKeys = tracks.map { it.id.key })
            // Même album / playlist (identifiant, ou nom après renumérotation par le serveur) : remplacé, pas dupliqué.
            val i = newGroups.indexOfFirst { it.id == g.id || (it.id.source == g.id.source && it.kind == g.kind && it.title.lowercase() == g.title.lowercase()) }
            newGroups = if (i >= 0) newGroups.toMutableList().also { it[i] = g } else newGroups + g
        } else {
            newSingles = newSingles + tracks.map { it.id.key }
        }
        return idx.copy(entries = newEntries, singles = newSingles, groups = newGroups) to todo
    }

    /** Téléchargement terminé. */
    fun completed(id: ItemID, file: String, size: Long): OfflineIndex {
        val e = entries[id.key] ?: return this
        return copy(entries = entries + (id.key to e.copy(file = file, size = size)))
    }

    /** Retire un album ou une playlist ; renvoie les fichiers devenus inutiles. */
    fun removeGroup(id: ItemID): Pair<OfflineIndex, List<String>> {
        val g = groups.firstOrNull { it.id == id } ?: return this to emptyList()
        return copy(groups = groups - g).purge(g.trackKeys)
    }

    /** Retire un titre partout (seul, albums, playlists) ; renvoie son fichier s'il y en avait un. */
    fun removeTrack(id: ItemID): Pair<OfflineIndex, List<String>> =
        copy(singles = singles - id.key,
             groups = groups.map { g -> g.copy(trackKeys = g.trackKeys.filter { it != id.key }) }.filter { it.trackKeys.isNotEmpty() })
            .purge(listOf(id.key))

    /** Titre abandonné (format non téléchargeable) : retiré sans fichier. */
    fun drop(id: ItemID): OfflineIndex = removeTrack(id).first

    /** Connexion supprimée : tout ce qui vient d'elle ; renvoie les fichiers à effacer. */
    fun removeSource(sourceID: String): Pair<OfflineIndex, List<String>> {
        val keys = entries.values.filter { it.track.id.source == sourceID }.map { it.track.id.key }.toSet()
        return copy(singles = singles - keys,
                    groups = groups.filter { it.id.source != sourceID }.map { g -> g.copy(trackKeys = g.trackKeys.filter { it !in keys }) })
            .purge(keys.toList())
    }

    fun removeAll(): Pair<OfflineIndex, List<String>> = OfflineIndex() to entries.values.mapNotNull { it.file }

    /** Efface les entrées qui ne sont plus référencées ; renvoie leurs fichiers. */
    private fun purge(keys: List<String>): Pair<OfflineIndex, List<String>> {
        val used = singles + groups.flatMap { it.trackKeys }
        val e = entries.toMutableMap()
        val files = mutableListOf<String>()
        for (k in keys.toSet()) if (k !in used) e.remove(k)?.file?.let(files::add)
        return copy(entries = e) to files
    }
}
