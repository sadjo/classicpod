package me.sadjo.classicpod.core

import kotlinx.serialization.Serializable
import java.io.IOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.UUID
import javax.net.ssl.SSLException

// Modèle commun à toutes les connexions (Synology Audio Station, Subsonic, Jellyfin, Spotify, fichiers du téléphone) :
// l'app ne connaît que ces types et l'interface MusicSource ; chaque service a son adaptateur.
// Port de ios/Sources/ClassicPodCore/Library.swift (édition App Store : sans Deezer).

/** Type de connexion. */
@Serializable
enum class SourceKind(val label: String, val badge: String) {
    audioStation("Synology Audio Station", "SYNOLOGY"),
    subsonic("Subsonic / OpenSubsonic", "SUBSONIC"),
    jellyfin("Jellyfin / Emby", "JELLYFIN"),
    spotify("Spotify", "SPOTIFY"),
    local("Sur le téléphone", "TÉLÉPHONE"),
}

/** Réglages d'une connexion (sans secret : identifiants dans le coffre chiffré, clés « <id>.<nom> »). */
@Serializable
data class SourceConfig(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val kind: SourceKind,
    val name: String,
    val url: String = "",
    val account: String = "",
    /** Spotify : identifiant de l'app Spotify (pas un secret). */
    val clientID: String? = null,
    /** Synology Audio Station : « personal » = espace personnel seulement (null = perso et partagé). */
    val library: String? = null,
)

/** Identifiant d'un élément : connexion + identifiant propre au service. */
@Serializable
data class ItemID(val source: String, val raw: String) {
    val key: String get() = "$source|$raw"
}

/** Image d'un album, d'un artiste, d'un titre ou d'une playlist. `url` : adresse publique directe si le service en donne. */
@Serializable
class CoverRef(
    val source: String,
    val kind: Kind,
    val id: String,
    val label: String,
    val url: String? = null,
) {
    @Serializable
    enum class Kind { album, artist, track, playlist }

    // Identité : connexion + type + identifiant (le libellé et l'adresse ne comptent pas).
    override fun equals(other: Any?): Boolean =
        other is CoverRef && other.source == source && other.kind == kind && other.id == id
    override fun hashCode(): Int = (source.hashCode() * 31 + kind.hashCode()) * 31 + id.hashCode()
    val cacheKey: String get() = "$source|${kind.name}|$id"
    override fun toString() = "CoverRef($cacheKey)"
}

@Serializable
data class ArtistItem(val id: ItemID, val name: String, val cover: CoverRef? = null) {
    val displayName: String get() = name.ifEmpty { "Artiste inconnu" }
}

@Serializable
data class AlbumItem(
    val id: ItemID,
    val title: String,
    val artist: String,
    val year: Int? = null,
    val cover: CoverRef? = null,
) {
    val displayTitle: String get() = title.ifEmpty { "Album inconnu" }
}

@Serializable
data class GenreItem(val id: ItemID, val name: String) {
    val displayName: String get() = name.ifEmpty { "Genre inconnu" }
}

@Serializable
data class Track(
    val id: ItemID,
    val title: String,
    val artist: String = "",
    val album: String = "",
    val albumArtist: String = "",
    val track: Int = 0,
    val disc: Int = 0,
    val duration: Int = 0,
    val rating: Int? = null,
    val cover: CoverRef? = null,
    /** Contenu explicite (Spotify) : badge « E » obligatoire dans certains pays. */
    val explicit: Boolean? = null,
) {
    val displayTitle: String get() = title.ifEmpty { "Sans titre" }
}

@Serializable
data class PlaylistItem(
    val id: ItemID,
    val name: String,
    val count: Int? = null,
    /** Pastille : PERSO, PARTAGÉE, AUTO, SYNO… */
    val badge: String? = null,
    val canDelete: Boolean = true,
    /** Raison affichée si la playlist ne peut pas être supprimée. */
    val lockedReason: String? = null,
    val cover: CoverRef? = null,
)

@Serializable
data class SearchResults(
    val artists: List<ArtistItem> = emptyList(),
    val albums: List<AlbumItem> = emptyList(),
    val tracks: List<Track> = emptyList(),
) {
    val isEmpty: Boolean get() = artists.isEmpty() && albums.isEmpty() && tracks.isEmpty()
}

/** Comment lire un titre. */
sealed class StreamSource {
    /** Flux HTTP(S), avec en-têtes éventuels. */
    data class Http(val url: String, val headers: Map<String, String> = emptyMap()) : StreamSource()
    /** Fichier sur le téléphone (gardé hors ligne). */
    data class File(val path: String) : StreamSource()
    /** Lecture confiée à une autre app, pilotée à distance (Spotify : URI du titre). */
    data class Remote(val uri: String) : StreamSource()
}

/** Erreurs communes des connexions. */
sealed class SourceError(message: String) : Exception(message) {
    /** Identifiants absents, refusés ou expirés : se (re)connecter. */
    data object NeedsLogin : SourceError("Identifiants refusés : reconnexion nécessaire.") { private fun readResolve(): Any = NeedsLogin }
    data object Unsupported : SourceError("Non disponible pour ce service.") { private fun readResolve(): Any = Unsupported }
    data class Message(val text: String) : SourceError(text)
    /** Aucune réponse : réseau coupé, adresse fausse, serveur arrêté. */
    data class Unreachable(val detail: String) :
        SourceError("Serveur injoignable" + if (detail.isEmpty()) "." else " ($detail).")
    /** Le serveur n'a pas répondu dans le délai. */
    data object Timeout : SourceError("Le serveur ne répond pas à temps.") { private fun readResolve(): Any = Timeout }
    /** Le serveur répond mais échoue (HTTP 5xx…). */
    data class Server(val code: Int) : SourceError("Erreur du serveur (HTTP $code).")
    /** Trop de demandes : le service ralentit le client (HTTP 429). */
    data object RateLimited : SourceError("Trop de demandes : le service ralentit (HTTP 429).") { private fun readResolve(): Any = RateLimited }
    /** Titre jamais lisible par l'app : on le saute sans attendre. */
    data class Unavailable(val text: String) : SourceError(text)

    /** Problème de réseau (relance automatique possible, liste gardée affichée). */
    val isNetwork: Boolean get() = this is Unreachable || this is Timeout || this is Server

    companion object {
        /** Erreur réseau (OkHttp / java.net) → erreur commune. */
        fun network(error: Throwable): SourceError = when (error) {
            is SourceError -> error
            is SocketTimeoutException -> Timeout
            is UnknownHostException -> Unreachable("adresse inconnue")
            is ConnectException -> Unreachable("connexion refusée")
            is SSLException -> Unreachable("certificat")
            is java.net.NoRouteToHostException -> Unreachable("pas de réseau")
            is IOException -> if ((error.message ?: "").contains("timeout", true)) Timeout
                              else Unreachable(error.message ?: "")
            else -> Unreachable(error.message ?: error.toString())
        }

        /** Statut HTTP → erreur commune (null si succès). */
        fun http(code: Int): SourceError? = when {
            code in 200..299 -> null
            code == 401 || code == 403 -> NeedsLogin
            code == 429 -> RateLimited
            code >= 500 -> Server(code)
            else -> Message("Réponse inattendue du serveur (HTTP $code).")
        }
    }
}

/**
 * Une connexion musicale. Toutes offrent les mêmes écrans : artistes, albums, morceaux, playlists, recherche,
 * lecture et pochettes ; le reste (genres, notes, suppression de playlist) dépend du service.
 */
interface MusicSource {
    val id: String
    val kind: SourceKind
    val hasGenres: Boolean get() = false
    val canRate: Boolean get() = false

    suspend fun artists(): List<ArtistItem>
    /** Albums, éventuellement d'un artiste ou d'un genre. */
    suspend fun albums(artist: ArtistItem? = null, genre: GenreItem? = null): List<AlbumItem>
    suspend fun tracks(album: AlbumItem): List<Track>
    /** Morceaux d'un artiste, d'un genre, ou tous (null, null). */
    suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track>
    suspend fun genres(): List<GenreItem> = emptyList()
    suspend fun playlists(): List<PlaylistItem>
    suspend fun tracks(playlist: PlaylistItem): List<Track>
    suspend fun search(query: String): SearchResults
    suspend fun stream(track: Track, quality: StreamQuality): StreamSource
    /** Adresses à essayer, dans l'ordre, pour une image. */
    suspend fun coverURLs(cover: CoverRef): List<String>
    suspend fun setRating(track: Track, rating: Int) { throw SourceError.Unsupported }
    suspend fun deletePlaylist(playlist: PlaylistItem) { throw SourceError.Unsupported }
    /** Vérification légère : service joignable et identifiants acceptés. */
    suspend fun check() { playlists() }
}

/** Qualité de diffusion. */
@Serializable
enum class StreamQuality(val label: String, val bitrate: Int?) {
    original("Original", null),
    mp3_320("MP3 320", 320_000),
    mp3_192("MP3 192", 192_000),
    mp3_128("MP3 128", 128_000),
}

/** Formatage « m:ss ». */
fun formatDuration(seconds: Double): String {
    if (!seconds.isFinite() || seconds < 0) return "0:00"
    val s = seconds.toLong()
    return "${s / 60}:" + String.format(java.util.Locale.ROOT, "%02d", s % 60)
}

/** Comparaison insensible à la casse et aux accents (équivalent de localizedCaseInsensitiveCompare). */
val localizedOrder: Comparator<String> = run {
    val c = java.text.Collator.getInstance(java.util.Locale.FRENCH)
    c.strength = java.text.Collator.SECONDARY
    Comparator { a, b -> c.compare(a, b) }
}

fun <T> List<T>.sortedLocalized(key: (T) -> String): List<T> = sortedWith { a, b -> localizedOrder.compare(key(a), key(b)) }

