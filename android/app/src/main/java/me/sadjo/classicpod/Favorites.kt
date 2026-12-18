package me.sadjo.classicpod

import android.content.SharedPreferences
import kotlinx.coroutines.launch
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.OfflineIndex
import me.sadjo.classicpod.core.PlaylistItem
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.tr
import java.util.UUID

// Favoris (raccourcis vers des albums et des playlists), icônes des lignes et menus d'actions.
// Port de ios/Sources/ClassicPod/Favorites.swift et RowMarks.swift.

/** Raccourci du menu « Favoris » vers un album ou une playlist d'une connexion. */
@Serializable
data class Favorite(
    val connectionID: String,
    val target: Target,
    val id: String = UUID.randomUUID().toString(),
    val added: Long = System.currentTimeMillis(),
) {
    @Serializable
    sealed class Target {
        @Serializable @SerialName("album") data class Album(val album: AlbumItem) : Target()
        @Serializable @SerialName("playlist") data class Playlist(val playlist: PlaylistItem) : Target()
    }

    val itemKey: String
        get() = when (target) { is Target.Album -> "album|" + target.album.id.key; is Target.Playlist -> "playlist|" + target.playlist.id.key }
    val title: String
        get() = when (target) { is Target.Album -> target.album.displayTitle; is Target.Playlist -> target.playlist.name }
    val cover: CoverRef?
        get() = when (target) { is Target.Album -> target.album.cover; is Target.Playlist -> target.playlist.cover }
}

/** Favoris enregistrés dans les préférences de l'app (sans secret). */
object FavoriteStore {
    const val KEY = "classicpod.favoris"
    private val ser = ListSerializer(Favorite.serializer())
    fun load(prefs: SharedPreferences): List<Favorite> =
        prefs.getString(KEY, null)?.let { runCatching { Http.json.decodeFromString(ser, it) }.getOrNull() } ?: emptyList()
    fun save(prefs: SharedPreferences, list: List<Favorite>) { prefs.edit().putString(KEY, Http.json.encodeToString(ser, list)).apply() }
}

// MARK: - Icônes des lignes (calculées à l'affichage : ne rien modifier ici)

fun AppModel.isFavorite(key: String) = favorites.any { it.itemKey == key }

fun AppModel.marks(c: Connection, album: AlbumItem): List<RowMark> = buildList {
    if (favorites.any { it.connectionID == c.id && it.itemKey == "album|" + album.id.key }) add(RowMark.favorite)
    if (offline.hasGroup(album.id, OfflineIndex.Group.Kind.album, album.displayTitle)) add(RowMark.phone)
}

fun AppModel.marks(c: Connection, playlist: PlaylistItem): List<RowMark> = buildList {
    if (favorites.any { it.connectionID == c.id && it.itemKey == "playlist|" + playlist.id.key }) add(RowMark.favorite)
    if (offline.hasGroup(playlist.id, OfflineIndex.Group.Kind.playlist, playlist.name)) add(RowMark.phone)
}

/** Titre gardé sur le téléphone, ou en attente de téléchargement. */
fun AppModel.marks(t: Track): List<RowMark> = buildList {
    if (t.explicit == true) add(RowMark.explicit)
    if (offline.isKept(t)) add(RowMark.phone) else if (offline.isWanted(t)) add(RowMark.pending)
}

// MARK: - Favoris

/** « Écouter sur Spotify » pour un contenu Spotify (titre, album, artiste, playlist). */
fun AppModel.openInAppItem(sourceID: String, raw: String, type: String): MenuItem? =
    if (connection(sourceID)?.kind == SourceKind.spotify) spotifyLinkItem(type, raw) else null

fun AppModel.toggleFavorite(f: Favorite) {
    val i = favorites.indexOfFirst { it.itemKey == f.itemKey }
    if (i >= 0) { favorites.removeAt(i); show(tr("« {0} » retiré des favoris", f.title)) }
    else { favorites.add(f); show(tr("« {0} » ajouté aux favoris", f.title)) }
    FavoriteStore.save(prefs, favorites)
    refreshAll()
    // Dernier favori retiré depuis le menu Favoris : retour à l'accueil (le menu n'existe plus).
    if (favorites.isEmpty() && stack.any { it.title == tr("Favoris") }) popToRoot()
}

/** Connexion supprimée : ses favoris aussi. */
fun AppModel.removeFavorites(connectionID: String) {
    favorites.removeAll { it.connectionID == connectionID }
    FavoriteStore.save(prefs, favorites)
}

/**
 * « ★ Ajouter aux favoris » / « Retirer des favoris ». Pas pour Spotify : ses règles interdisent d'enregistrer ses
 * contenus dans l'app (et de les mêler à ceux d'autres services).
 */
fun AppModel.favoriteAction(f: Favorite): MenuItem? {
    if (connection(f.connectionID)?.kind == SourceKind.spotify) return null
    val on = isFavorite(f.itemKey)
    return MenuItem(if (on) tr("☆ Retirer des favoris") else tr("★ Ajouter aux favoris"),
        if (on) null else tr("raccourci dans le menu Favoris de l'accueil"), action = { toggleFavorite(f); pop() })
}

/** Appui long sur un album. */
fun AppModel.albumActionsScreen(c: Connection, a: AlbumItem) = Screen(a.displayTitle, build = {
    listOfNotNull(
        MenuItem(tr("▶ Lire"), action = {
            pop()
            scope.launch { try { playAndShow(dAlbumTracks(c, a), 0) } catch (e: Exception) { show(e.message ?: e.toString()) } }
        }),
        favoriteAction(Favorite(c.id, Favorite.Target.Album(a))),
        offlineGroupAction(c, a.id, OfflineIndex.Group.Kind.album, a.displayTitle, a.artist, a.cover) { dAlbumTracks(c, a) },
        openInAppItem(a.id.source, a.id.raw, "album"),
    ) + localAlbumActions(c, a) + MenuItem(tr("Annuler"), action = { pop() })
})

/** Appui long sur une playlist. */
fun AppModel.playlistActionsScreen(c: Connection, p: PlaylistItem) = Screen(p.name, build = {
    val items = mutableListOf(MenuItem(tr("▶ Lire"), action = {
        pop()
        scope.launch { try { playAndShow(dPlaylistTracks(c, p), 0) } catch (e: Exception) { show(e.message ?: e.toString()) } }
    }))
    favoriteAction(Favorite(c.id, Favorite.Target.Playlist(p)))?.let { items += it }
    offlineGroupAction(c, p.id, OfflineIndex.Group.Kind.playlist, p.name, c.name, p.cover) { dPlaylistTracks(c, p) }?.let { items += it }
    openInAppItem(p.id.source, p.id.raw, "playlist")?.let { items += it }
    if (p.canDelete) items += MenuItem(tr("Supprimer la playlist"), tr("confirmation demandée"), action = { popKeeping(); confirmDeletePlaylist(c, p) })
    items += MenuItem(tr("Annuler"), action = { pop() })
    items
})

/**
 * Vérifie les favoris auprès de leurs serveurs (au plus toutes les 10 min, sauf « force ») : un album ou une playlist
 * retrouvé sous un autre identifiant est mis à jour ; un élément qui n'existe plus est retiré. Sans réponse du serveur,
 * rien n'est touché ; avec un filtre de bibliothèque (Synology « Espace perso »), un favori absent est gardé.
 */
fun AppModel.checkFavorites(force: Boolean = false) {
    if (favorites.isEmpty() || !network.online) return
    if (!force && System.currentTimeMillis() - favoritesCheckedAt < 600_000) return
    favoritesCheckedAt = System.currentTimeMillis()
    scope.launch {
        var updated = 0
        val removed = mutableListOf<String>()
        val removedIDs = mutableSetOf<String>()
        for (c in connections.filter { it.connected }) {
            val favs = favorites.filter { it.connectionID == c.id }
            if (favs.isEmpty()) continue
            // Listes relues sur le serveur (pas le cache) ; null = pas de réponse : on ne touche à rien.
            val albums = if (favs.any { it.target is Favorite.Target.Album }) runCatching { call(c) { it.albums(null, null) } }.getOrNull() else null
            val playlists = if (favs.any { it.target is Favorite.Target.Playlist }) runCatching { call(c) { it.playlists() } }.getOrNull() else null
            val filtered = c.config.library != null
            for (f in favs) {
                val i = favorites.indexOfFirst { it.id == f.id }
                if (i < 0) continue
                when (val t = f.target) {
                    is Favorite.Target.Album -> {
                        val list = albums ?: continue
                        if (list.any { it.id == t.album.id }) continue
                        val n = list.firstOrNull { it.title.lowercase() == t.album.title.lowercase() && it.artist.lowercase() == t.album.artist.lowercase() }
                        if (n != null) { favorites[i] = f.copy(target = Favorite.Target.Album(n)); updated++ }
                        else if (!filtered) { removed += f.title; removedIDs += f.id }
                    }
                    is Favorite.Target.Playlist -> {
                        val list = playlists ?: continue
                        if (list.any { it.id == t.playlist.id }) continue
                        val n = list.firstOrNull { it.name.lowercase() == t.playlist.name.lowercase() }
                        if (n != null) { favorites[i] = f.copy(target = Favorite.Target.Playlist(n)); updated++ }
                        else if (!filtered) { removed += f.title; removedIDs += f.id }
                    }
                }
            }
        }
        if (updated == 0 && removed.isEmpty()) return@launch
        favorites.removeAll { it.id in removedIDs }
        FavoriteStore.save(prefs, favorites)
        refreshAll()
        if (removed.isNotEmpty()) {
            show(if (removed.size == 1) tr("Favori retiré : « {0} » n'est plus disponible", removed[0]) else tr("{0} favoris retirés : plus disponibles", removed.size))
        }
        if (favorites.isEmpty() && stack.any { it.title == tr("Favoris") }) popToRoot()
    }
}

/** Menu « Favoris » de l'accueil : raccourcis vers des albums et des playlists, toutes connexions. */
fun AppModel.favoritesScreen(): Screen {
    checkFavorites()
    return Screen(tr("Favoris"), build = build@{
        // Favoris Spotify : retirés (règles de Spotify).
        if (favorites.any { connection(it.connectionID)?.kind == SourceKind.spotify }) {
            favorites.removeAll { connection(it.connectionID)?.kind == SourceKind.spotify }
            FavoriteStore.save(prefs, favorites)
        }
        if (favorites.isEmpty()) return@build listOf(MenuItem(tr("Aucun favori"), tr("appui long sur un album ou une playlist : ★ Ajouter aux favoris")))
        favorites.mapNotNull { f ->
            val c = connection(f.connectionID) ?: return@mapNotNull null
            val kind = when (val t = f.target) { is Favorite.Target.Album -> tr("Album · {0}", t.album.artist); is Favorite.Target.Playlist -> tr("Playlist") }
            MenuItem(f.title, kind + " · " + c.name,
                marks = {
                    when (val t = f.target) {
                        is Favorite.Target.Album -> marks(c, t.album).filter { it != RowMark.favorite }
                        is Favorite.Target.Playlist -> marks(c, t.playlist).filter { it != RowMark.favorite }
                    }
                },
                chevron = true, cover = f.cover,
                action = {
                    requireLogin(c) {
                        when (val t = f.target) {
                            is Favorite.Target.Album -> push(albumScreen(c, t.album))
                            is Favorite.Target.Playlist -> push(playlistScreen(c, t.playlist))
                        }
                    }
                },
                longAction = { push(Screen(f.title, build = { listOfNotNull(favoriteAction(f), MenuItem(tr("Annuler"), action = { pop() })) })) })
        }
    })
}
