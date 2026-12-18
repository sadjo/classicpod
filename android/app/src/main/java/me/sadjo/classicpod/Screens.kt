package me.sadjo.classicpod

import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.ArtistItem
import me.sadjo.classicpod.core.GenreItem
import me.sadjo.classicpod.core.L10n
import me.sadjo.classicpod.core.Palette
import me.sadjo.classicpod.core.PlaylistItem
import me.sadjo.classicpod.core.PlaylistOrder
import me.sadjo.classicpod.core.ScreenStyle
import me.sadjo.classicpod.core.ScreenTheme
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.StreamQuality
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.formatDuration
import me.sadjo.classicpod.core.nextValue
import me.sadjo.classicpod.core.tr

// Écrans de l'app (maquettes/app-classicpod.html) : les mêmes pour toutes les connexions.
// Port de ios/Sources/ClassicPod/Screens.swift.

private fun errorText(e: Throwable) = e.message ?: e.toString()

// MARK: - Accueil

fun AppModel.homeScreen() = Screen("ClassicPod", build = {
    val items = mutableListOf<MenuItem>()
    // Favoris en premier, seulement s'il y en a.
    if (favorites.isNotEmpty()) {
        items += MenuItem(tr("Favoris"), detail = "${favorites.size}", chevron = true, icon = MenuIcon.Star, action = { push(favoritesScreen()) })
    }
    offlineHomeItem()?.let { items += it }
    if (connections.isEmpty()) {
        items += MenuItem(tr("Ajouter une connexion"), "Synology Audio Station…", chevron = true, action = { sheet = SheetKind.AddConnection })
    }
    if (!network.online) items += MenuItem(tr("⚠ Hors ligne"), tr("pas de réseau : listes déjà vues seulement"))
    for (c in connections.filter { !it.connected }) {
        items += MenuItem("⚠ ${c.name}", tr("connexion requise · appui court"), action = { sheet = SheetKind.Login(c.id) })
    }
    items += connections.map { c ->
        if (c.kind == SourceKind.local) return@map MenuItem(c.name, localSummary(), chevron = true, icon = MenuIcon.Source(c.kind),
            action = { openLocal(c) })
        MenuItem(c.name, healthLine(c) ?: c.kind.label, if (c.connected) c.health.symbol else null, chevron = true,
            icon = MenuIcon.Source(c.kind),
            action = {
                when (c.health) {
                    is Health.Unreachable, Health.Slow -> push(connectionProblemScreen(c))
                    else -> requireLogin(c) { push(sourceScreen(c)) }
                }
            },
            prefetch = { if (c.connected) dPlaylists(c) })
    }
    items += MenuItem(tr("En cours"), if (player.queue.isEmpty()) null else tr("{0} titre(s) · maintenir : vider", player.queue.size),
        chevron = true, icon = MenuIcon.NowPlaying, action = { push(nowPlayingScreen()) },
        longAction = {
            if (player.queue.isNotEmpty()) { player.clear(); top.refresh(); show(tr("Liste de lecture vidée")) }
        })
    items += MenuItem(tr("Lecture aléatoire"), if (connections.any { it.connected }) null else tr("aucune connexion"), icon = MenuIcon.Shuffle,
        action = { shuffleAll() })
    items += MenuItem(tr("Réglages"), chevron = true, icon = MenuIcon.Gear, action = { push(settingsScreen()) })
    items
})

fun nowPlayingScreen() = Screen(tr("En cours"), Screen.Kind.nowPlaying)

fun AppModel.playAndShow(tracks: List<Track>, at: Int) {
    if (tracks.isEmpty()) return
    player.play(tracks, at)
    push(nowPlayingScreen())
}

/** Tous les morceaux des connexions ouvertes, mélangés. */
fun AppModel.shuffleAll() {
    // Spotify exclu : ses titres ne sont jamais mêlés à ceux d'autres services (règles de Spotify).
    val open = connections.filter { it.connected && it.kind != SourceKind.spotify }
    if (open.isEmpty()) { show(tr("Aucune connexion ouverte")); return }
    show(tr("Lecture aléatoire…"))
    scope.launch {
        val all = mutableListOf<Track>()
        for (c in open) all += runCatching { dTracks(c) }.getOrDefault(emptyList())
        if (all.isEmpty()) show(tr("Aucun morceau")) else playAndShow(all.shuffled(), 0)
    }
}

/** Écran rattaché à une connexion (reconnexion si la session est refusée). */
fun sourceScreen(title: String, c: Connection, loader: suspend () -> List<MenuItem>) =
    Screen(title, loader = loader).also { it.sourceID = c.id }

// MARK: - Menu d'une connexion

fun AppModel.sourceScreen(c: Connection): Screen {
    val s = Screen(c.name, build = {
        val items = mutableListOf(
            MenuItem(tr("Artistes"), chevron = true, action = { push(artistsScreen(c)) }, prefetch = { dArtists(c) }),
            MenuItem(tr("Albums"), chevron = true, action = { push(albumsScreen(c, tr("Albums"))) }, prefetch = { dAlbums(c) }),
            MenuItem(tr("Morceaux"), chevron = true, action = { push(allTracksScreen(c)) }, prefetch = { dTracks(c) }),
        )
        if (c.source.hasGenres) items += MenuItem(tr("Genres"), chevron = true, action = { push(genresScreen(c)) }, prefetch = { dGenres(c) })
        items += MenuItem(tr("Playlists"), chevron = true, action = { push(playlistsScreen(c)) }, prefetch = { dPlaylists(c) })
        // Spotify : pas de recherche pour l'instant (quota de requêtes vite épuisé).
        if (c.kind != SourceKind.spotify) items += MenuItem(tr("Rechercher"), chevron = true, action = { sheet = SheetKind.Search(c.id) })
        items
    })
    s.sourceID = c.id
    s.isSourceRoot = true
    return s
}

fun AppModel.artistsScreen(c: Connection) = sourceScreen(tr("Artistes"), c) {
    val artists = dArtists(c)
    if (c.kind == SourceKind.audioStation) warm { dAlbums(c) }     // images de repli des artistes
    val items = artists.map { a ->
        MenuItem(a.displayName, chevron = true, cover = a.cover, action = { push(artistScreen(c, a)) },
            prefetch = { dAlbums(c, artist = a) }, longAction = artistLongAction(c, a))
    }
    covers.prefetch(items.mapNotNull { it.cover })
    listOf(carouselEntry(tr("Artistes"), items)) + items
}

/** Artiste : Albums, Morceaux. */
fun AppModel.artistScreen(c: Connection, a: ArtistItem): Screen {
    val s = Screen(a.displayName, build = {
        val items = mutableListOf(
            MenuItem(tr("Albums"), chevron = true, action = { push(albumsScreen(c, a.displayName, artist = a)) }, prefetch = { dAlbums(c, artist = a) }),
        )
        // Spotify : les titres d'un artiste passent par la recherche, retirée pour l'instant (quota).
        if (c.kind != SourceKind.spotify) {
            items += MenuItem(tr("Morceaux"), chevron = true, action = { push(artistTracksScreen(c, a)) }, prefetch = { dTracks(c, artist = a) })
        }
        items
    })
    s.sourceID = c.id
    return s
}

fun AppModel.artistTracksScreen(c: Connection, a: ArtistItem) = sourceScreen(tr("Morceaux · {0}", a.displayName), c) {
    val tracks = dTracks(c, artist = a)
    listOf(
        MenuItem(tr("▶ Tout lire"), detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
        MenuItem(tr("⤮ Aléatoire"), action = { playAndShow(tracks.shuffled(), 0) }),
    ) + trackItems(tracks)
}

/** Ligne « Carrousel » en tête d'une liste d'artistes ou d'albums. */
fun AppModel.carouselEntry(title: String, items: List<MenuItem>) = MenuItem(tr("Carrousel"), chevron = true, icon = MenuIcon.Carousel, action = {
    val s = Screen(title, Screen.Kind.carousel)
    s.sourceID = top.sourceID          // même connexion que la liste (règles de Spotify, logo)
    s.items = items
    push(s)
})

fun AppModel.albumsScreen(c: Connection, title: String, artist: ArtistItem? = null, genre: GenreItem? = null) = sourceScreen(title, c) {
    val albums = dAlbums(c, artist, genre)
    val items = mutableListOf<MenuItem>()
    if (genre != null) {
        items += MenuItem(tr("▶ Tous les morceaux"), action = {
            scope.launch {
                try { playAndShow(dTracks(c, artist, genre), 0) } catch (e: Exception) { show(errorText(e)) }
            }
        })
    }
    val albumItems = albums.map { al ->
        MenuItem(al.displayTitle, listOfNotNull(al.artist, al.year?.toString()).filter { it.isNotEmpty() }.joinToString(" · "),
            marks = { marks(c, al) }, chevron = true, cover = al.cover,
            action = { push(albumScreen(c, al)) }, prefetch = { dAlbumTracks(c, al) },
            longAction = { push(albumActionsScreen(c, al)) })
    }
    covers.prefetch(albumItems.mapNotNull { it.cover })
    if (albumItems.size > 1) items += carouselEntry(title, albumItems)
    items + albumItems
}

/** Album : Tout lire, Aléatoire, puis les titres numérotés (disque-piste si plusieurs disques) avec leur durée. */
fun AppModel.albumScreen(c: Connection, album: AlbumItem) = sourceScreen(album.displayTitle, c) {
    val tracks = dAlbumTracks(c, album)
    val multiDisc = tracks.map { it.disc }.toSet().size > 1
    listOf(
        MenuItem(tr("▶ Tout lire"), detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
        MenuItem(tr("⤮ Aléatoire"), action = { playAndShow(tracks.shuffled(), 0) }),
    ) + tracks.mapIndexed { i, t ->
        val n = if (t.track > 0) (if (multiDisc) "${t.disc}-${t.track}" else "${t.track}") else "${i + 1}"
        MenuItem("$n. ${t.displayTitle}", if (t.artist != album.artist && t.artist.isNotEmpty()) t.artist else null,
            formatDuration(t.duration.toDouble()), marks = { marks(t) },
            action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(t)) })
    }
}

fun AppModel.allTracksScreen(c: Connection) = sourceScreen(tr("Morceaux"), c) {
    val tracks = dTracks(c)
    listOf(MenuItem(tr("⤮ Aléatoire"), detail = "${tracks.size}", action = { playAndShow(tracks.shuffled(), 0) })) + trackItems(tracks)
}

fun AppModel.trackItems(tracks: List<Track>) = tracks.mapIndexed { i, t ->
    MenuItem(t.displayTitle, t.artist, marks = { marks(t) }, action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(t)) })
}

fun AppModel.genresScreen(c: Connection) = sourceScreen(tr("Genres"), c) {
    dGenres(c).map { g ->
        MenuItem(g.displayName, chevron = true, action = { push(albumsScreen(c, g.displayName, genre = g)) }, prefetch = { dAlbums(c, genre = g) })
    }
}

fun AppModel.searchResultsScreen(c: Connection, keyword: String) = sourceScreen(tr("« {0} »", keyword), c) {
    val r = call(c) { it.search(keyword) }
    val items = mutableListOf<MenuItem>()
    items += r.artists.map { a -> MenuItem(a.displayName, badge = tr("ARTISTE"), chevron = true, action = { push(artistScreen(c, a)) }) }
    items += r.albums.map { al ->
        MenuItem(al.displayTitle, al.artist, badge = tr("ALBUM"), marks = { marks(c, al) }, chevron = true,
            action = { push(albumScreen(c, al)) }, longAction = { push(albumActionsScreen(c, al)) })
    }
    items += trackItems(r.tracks)
    items.ifEmpty { listOf(MenuItem(tr("Aucun résultat"))) }
}

/** Actions sur un titre (appui long). */
fun AppModel.trackActionsScreen(t: Track) = Screen(t.displayTitle, build = {
    val items = mutableListOf(MenuItem(tr("Lire maintenant"), action = { pop(); playAndShow(listOf(t), 0) }))
    val c = connection(t.id.source)
    if (c != null && c.source.canRate) {
        val r = t.rating ?: 0
        items += MenuItem(tr("Note"), detail = "★".repeat(r) + "☆".repeat(5 - r), chevron = true, action = { push(ratingScreen(c, t)) })
    }
    offlineTrackAction(t)?.let { items += it }
    localTrackAction(t)?.let { items += it }
    openInAppItem(t.id.source, t.id.raw, "track")?.let { items += it }
    items += MenuItem(tr("Annuler"), action = { pop() })
    items
})

fun AppModel.ratingScreen(c: Connection, t: Track) = Screen(tr("Note"), selection = t.rating ?: 0, build = {
    (0..5).map { n ->
        MenuItem(if (n == 0) tr("Aucune") else "★".repeat(n), action = {
            scope.launch {
                try { call(c) { it.setRating(t, n) }; show(tr("Note enregistrée")) } catch (e: Exception) { show(errorText(e)) }
            }
            pop(); pop()
        })
    }
})

// MARK: - Playlists

fun AppModel.playlistsScreen(c: Connection) = sourceScreen(tr("Playlists"), c) {
    dPlaylists(c).map { p ->
        MenuItem(p.name, badge = p.badge, marks = { marks(c, p) }, chevron = true,
            action = { push(playlistScreen(c, p)) }, prefetch = { dPlaylistTracks(c, p) },
            longAction = { push(playlistActionsScreen(c, p)) })
    }
}

/** Suppression d'une playlist (appui long sur le bouton central), à confirmer : « Annuler » est sélectionné. */
fun AppModel.confirmDeletePlaylist(c: Connection, p: PlaylistItem) {
    push(Screen(tr("Supprimer ?"), build = {
        listOf(
            MenuItem(tr("Annuler"), action = { pop() }),
            MenuItem(tr("Supprimer « {0} »", p.name), tr("les morceaux restent sur le serveur"), action = { scope.launch { deletePlaylist(c, p) } }),
        )
    }))
}

private suspend fun AppModel.deletePlaylist(c: Connection, p: PlaylistItem) {
    try {
        call(c) { it.deletePlaylist(p) }
        updateSettings { it.copy(playlistOrders = it.playlistOrders - p.id.key) }
        haptics.click()
        show(tr("« {0} » supprimée", p.name))
        popKeeping()
        if (top.loader != null) reload(top)
    } catch (e: Exception) {
        show(errorText(e))
    }
}

/** Playlist : Tout lire, Aléatoire, ⇅ Ordre (gardé pour cette playlist), puis les titres numérotés. */
fun AppModel.playlistScreen(c: Connection, p: PlaylistItem): Screen {
    val key = p.id.key
    var loaded: List<Track> = emptyList()
    val screen = Screen(p.name)
    screen.sourceID = c.id
    screen.loader = {
        loaded = dPlaylistTracks(c, p)
        screen.build = {
            val order = settings.order(key)
            val numbered = loaded.withIndex().toList()
            val shown = if (order == PlaylistOrder.recents) numbered.reversed() else numbered
            val tracks = shown.map { it.value }
            listOf(
                MenuItem(tr("▶ Tout lire"), detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
                MenuItem(tr("⤮ Aléatoire"), action = { playAndShow(tracks.shuffled(), 0) }),
                MenuItem(tr("⇅ Ordre"), if (settings.playlistOrders[key] == null) tr("ordre par défaut (Réglages)") else tr("choisi pour cette playlist"),
                    order.label, action = {
                        updateSettings { it.withOrder(order.toggled, key) }
                        screen.refresh()
                        show(if (order.toggled == PlaylistOrder.recents) tr("Récents d'abord — gardé pour la prochaine fois")
                             else tr("Ordre de la playlist — gardé pour la prochaine fois"))
                    }),
            ) + shown.mapIndexed { i, e ->
                MenuItem("${e.index + 1}. ${e.value.displayTitle}", e.value.artist, formatDuration(e.value.duration.toDouble()),
                    marks = { marks(e.value) }, action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(e.value)) })
            }
        }
        screen.build!!()
    }
    return screen
}

// MARK: - Réglages

fun AppModel.settingsScreen() = Screen(tr("Réglages"), build = {
    listOf(
        MenuItem(tr("Connexions"), tr("ajouter, modifier, ordre de l'accueil"), "${connections.size}", chevron = true, action = { push(connectionsScreen()) }),
        MenuItem(tr("Qualité"), tr("lecture Wi-Fi et 4G / 5G"), chevron = true, action = { push(qualityScreen()) }),
        MenuItem(tr("Apparence"), tr("écran, couleurs, vibrations, playlists"), chevron = true, action = { push(lookScreen()) }),
        MenuItem(tr("Aide"), tr("molette, connexions, écoute, hors ligne…"), chevron = true, action = { push(helpScreen()) }),
        MenuItem(tr("À propos"), tr("version, mentions légales, confidentialité"), "v$appVersion", chevron = true, action = { push(aboutScreen()) }),
    )
})

val appVersion: String get() = BuildConfig.VERSION_NAME

fun AppModel.openURL(url: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { show(tr("Aucune app pour ouvrir ce lien")) }
}

/** À propos : version, éditeur, site, confidentialité et mentions légales (marques des services). */
fun AppModel.aboutScreen(): Screen {
    // Site dans la langue de l'app : anglais à la racine, français dans fr/.
    val site = "https://sadjo.github.io/classicpod/" + if (L10n.language == "fr") "fr/" else ""
    return Screen(tr("À propos"), build = {
        listOf(
            MenuItem("ClassicPod", tr("lecteur de musique à molette"), "v$appVersion (${BuildConfig.VERSION_CODE})"),
            MenuItem("© 2026 sadjo", tr("tous droits réservés")),
            MenuItem(tr("Site et documentation"), shortURL(site), chevron = true, action = { openURL(site) }),
            MenuItem(tr("Confidentialité"), tr("aucune donnée collectée par l'éditeur"), chevron = true, action = { openURL(site + "confidentialite.html") }),
            MenuItem(tr("Mentions légales"), tr("marques et services tiers"), chevron = true, action = { push(legalScreen()) }),
        )
    })
}

/** Mentions légales : éditeur, licence, indépendance vis-à-vis des services et marques citées. */
fun legalScreen() = Screen(tr("Mentions légales"), build = {
    listOf(
        MenuItem(tr("Éditeur"), tr("sadjo — © 2026, tous droits réservés")),
        MenuItem(tr("App indépendante"), tr("non affiliée aux services ci-dessous, ni approuvée par eux")),
        MenuItem("Spotify", tr("Spotify® est une marque de Spotify AB ; compte Premium requis")),
        MenuItem("Synology", tr("Synology® et Audio Station sont des marques de Synology Inc.")),
        MenuItem("Subsonic, Navidrome", tr("marques de leurs auteurs respectifs")),
        MenuItem("Jellyfin, Emby", tr("marques de leurs auteurs respectifs")),
        MenuItem("Android, Google Play", tr("marques de Google LLC")),
        MenuItem(tr("Vos données"), tr("restent sur le téléphone (coffre chiffré) et vos serveurs")),
    )
})

fun shortURL(s: String) = s.removePrefix("https://").removePrefix("http://")

fun AppModel.connectionsScreen() = Screen(tr("Connexions"), build = {
    connections.map { c ->
        MenuItem(c.name, c.kind.label, if (c.connected) "✓" else "⚠", chevron = true, action = { push(connectionScreen(c)) })
    } + (if (connections.size > 1) listOf(MenuItem(tr("Ordre de l'accueil"), tr("déplacer les connexions"), chevron = true, icon = MenuIcon.Move,
        action = { push(connectionOrderScreen()) })) else emptyList()) +
        MenuItem(tr("+ Ajouter une connexion"), chevron = true, action = { sheet = SheetKind.AddConnection })
})

/** Appui long sur un artiste : lien vers l'artiste dans Spotify (règles de la marque). */
fun AppModel.artistLongAction(c: Connection, a: ArtistItem): (() -> Unit)? {
    if (c.kind != SourceKind.spotify) return null
    val link = spotifyLinkItem("artist", a.id.raw)
    return { push(Screen(a.displayName, build = { listOf(link, MenuItem(tr("Annuler"), action = { pop() })) })) }
}

/**
 * Ordre des connexions (accueil) : appui central sur une connexion pour la prendre, molette pour la déplacer,
 * appui central pour la poser. L'ordre est enregistré à chaque pose (et au retour par MENU).
 */
fun AppModel.connectionOrderScreen(): Screen {
    var picked: String? = null
    val s = Screen(tr("Ordre de l'accueil"))
    s.build = {
        connections.map { c ->
            val moving = picked == c.id
            MenuItem(c.name, if (moving) tr("molette : déplacer · appui central : poser") else tr("{0} · glisser pour déplacer", c.kind.label),
                icon = if (moving) MenuIcon.Move else MenuIcon.Source(c.kind),
                action = {
                    if (picked == null) { picked = c.id; haptics.click() }
                    else { picked = null; saveConnections(); haptics.click(); show(tr("Ordre enregistré")) }
                    s.refresh()
                })
        }
    }
    s.onSelectionChange = { i ->
        val id = picked
        val from = connections.indexOfFirst { it.id == id }
        if (id != null && from >= 0) {
            val to = i.coerceIn(0, connections.size - 1)
            if (from != to) { val x = connections.removeAt(from); connections.add(to, x); s.refresh() }
        }
    }
    s.onCancel = { if (picked != null) { picked = null; saveConnections() } }
    // Au doigt : glisser une connexion à sa nouvelle place.
    s.onMove = { from, to ->
        if (from in connections.indices && to in connections.indices) {
            val x = connections.removeAt(from); connections.add(to, x)
            picked = null
            saveConnections()
            s.refresh()
            show(tr("Ordre enregistré"))
        }
    }
    s.refresh()
    return s
}

/** Fiche d'une connexion : nom, adresse, compte, connexion, ordre, suppression. */
fun AppModel.connectionScreen(c: Connection) = Screen(c.name, build = {
    val items = mutableListOf(
        MenuItem(tr("Type"), detail = c.kind.label),
        MenuItem(tr("Nom"), tr("appui court : renommer"), c.name, action = { sheet = SheetKind.Rename(c.id) }),
    )
    if (c.config.url.isNotEmpty()) {
        items += MenuItem(tr("Adresse"), tr("appui court : modifier"), shortURL(c.config.url), action = { sheet = SheetKind.Address(c.id) })
    }
    if (c.kind == SourceKind.local) {
        items += MenuItem(tr("Espace utilisé"), tr("fichiers copiés dans l'app"), formatBytes(local.copiedSize))
        items += onlineMetadataItem()
        items += MenuItem(tr("Monter dans l'accueil"), action = { moveConnectionUp(c) })
        items += MenuItem(tr("Supprimer la connexion"), tr("confirmation demandée"), action = {
            push(Screen(tr("Supprimer ?"), build = {
                listOf(
                    MenuItem(tr("Annuler"), action = { pop() }),
                    MenuItem(tr("Retirer « {0} »", c.name), tr("fichiers copiés gardés (retrouvés au prochain import)"),
                        action = { removeConnection(c); popKeeping(); popKeeping() }),
                    MenuItem(tr("Retirer et supprimer les fichiers"), tr("fichiers copiés effacés ; dossiers liés non touchés"),
                        action = { removeConnection(c, deleteFiles = true); popKeeping(); popKeeping() }),
                )
            }))
        })
        return@Screen items
    }
    items += MenuItem(tr("Compte"), detail = if (c.connected) c.config.account else tr("Se connecter ›"),
        action = { if (!c.connected) sheet = SheetKind.Login(c.id) })
    if (c.kind == SourceKind.audioStation) {
        val perso = c.config.library == "personal"
        items += MenuItem(tr("Bibliothèques affichées"), tr("appui court : changer"), if (perso) tr("Espace perso") else tr("Perso et partagé"),
            action = { setPersonalOnly(c, !perso) })
        items += MenuItem(tr("Double authentification"),
            if (secrets[c.secretKey("did")] != null) tr("téléphone reconnu (jeton DSM)") else tr("code demandé à la connexion"))
    }
    items += MenuItem(tr("Diagnostic"), healthLine(c) ?: tr("réponse, identifiants, essai de lecture, erreurs"), c.health.symbol,
        chevron = true, action = { push(diagnosticScreen(c)) })
    if (c.connected) items += MenuItem(tr("Se déconnecter"), tr("session et jeton oubliés sur ce téléphone"), action = { logout(c) })
    items += MenuItem(tr("Monter dans l'accueil"), action = { moveConnectionUp(c) })
    items += MenuItem(tr("Supprimer la connexion"), tr("identifiants et cache effacés du téléphone"), action = {
        push(Screen(tr("Supprimer ?"), build = {
            listOf(
                MenuItem(tr("Annuler"), action = { pop() }),
                MenuItem(tr("Supprimer « {0} »", c.name), action = { removeConnection(c); popKeeping(); popKeeping() }),
            )
        }))
    })
    items
})

private fun cycle(q: StreamQuality): StreamQuality = q.nextValue()

fun AppModel.qualityScreen() = Screen(tr("Qualité"), build = {
    listOf(
        MenuItem(tr("Lecture en Wi-Fi"), detail = settings.wifiQuality.label, action = {
            updateSettings { it.copy(wifiQuality = cycle(it.wifiQuality)) }; top.refresh() }),
        MenuItem(tr("Lecture en 4G / 5G"), detail = settings.cellularQuality.label, action = {
            updateSettings { it.copy(cellularQuality = cycle(it.cellularQuality)) }; top.refresh() }),
        MenuItem(tr("Titres gardés sur le téléphone"), tr("qualité des prochains téléchargements"), settings.offlineQuality.label, action = {
            updateSettings { it.copy(offlineQuality = cycle(it.offlineQuality)) }; top.refresh() }),
        MenuItem(tr("Télécharger en 4G / 5G"), tr("sinon, en attente du Wi-Fi"), if (settings.offlineCellular) tr("Oui") else tr("Non"), action = {
            updateSettings { it.copy(offlineCellular = !it.offlineCellular) }; top.refresh(); offline.resume() }),
    )
})

fun AppModel.lookScreen() = Screen(tr("Apparence"), build = {
    listOf(
        MenuItem(tr("Style d'écran"), detail = settings.style.label, action = {
            updateSettings { it.copy(style = if (it.style == ScreenStyle.classique) ScreenStyle.moderne else ScreenStyle.classique) }; top.refresh() }),
        MenuItem(tr("Écran"), detail = settings.theme.label, action = {
            updateSettings { it.copy(theme = it.theme.nextValue<ScreenTheme>()) }; top.refresh() }),
        MenuItem(tr("Couleur du corps"), detail = Palette.bodies.getOrNull(settings.body)?.name, chevron = true, action = {
            push(colorScreen(tr("Corps"), Palette.bodies.map { it.name }, Palette.bodies.map { hexColor(it.top) },
                { settings.body }, { s, i -> s.copy(body = i) }))
        }),
        MenuItem(tr("Couleur de la molette"), detail = Palette.wheels.getOrNull(settings.wheel)?.name, chevron = true, action = {
            push(colorScreen(tr("Molette"), Palette.wheels.map { it.name }, Palette.wheels.map { hexColor(it.fill) },
                { settings.wheel }, { s, i -> s.copy(wheel = i) }))
        }),
        MenuItem(tr("Couleur de sélection"), tr("menu actif, barres de lecture"), Palette.accents.getOrNull(settings.accent)?.name, chevron = true, action = {
            push(colorScreen(tr("Sélection"), Palette.accents.map { it.name }, Palette.accents.map { hexColor(it.hex ?: "#3d86d8") },
                { settings.accent }, { s, i -> s.copy(accent = i) }))
        }),
        MenuItem(tr("Taille du texte"), tr("écran : listes, titres, En cours"), settings.textSize.label, action = {
            updateSettings { it.copy(textSize = it.textSize.next) }; top.refresh() }),
        MenuItem(tr("Carrousel"), tr("albums et artistes : diapositive, 3D, fondu, grille"), settings.carouselStyle.label, action = {
            updateSettings { it.copy(carouselStyle = it.carouselStyle.next) }; top.refresh() }),
        MenuItem(tr("Mode immersif"), tr("plein écran, sans barre d'état"), if (settings.immersive) tr("Oui") else tr("Non"), action = {
            updateSettings { it.copy(immersive = !it.immersive) }; top.refresh() }),
        MenuItem(tr("Sensibilité de la molette"), tr("lente 12 crans/tour · normale 16 · rapide 24"), settings.wheelSensitivity.label, action = {
            updateSettings { it.copy(wheelSensitivity = it.wheelSensitivity.next) }; top.refresh() }),
        MenuItem(tr("Vibrations"), tr("intensité : crans de la molette, boutons"), settings.hapticLevel.label, action = {
            updateSettings { val l = it.hapticLevel.next; it.copy(hapticLevel = l, haptics = l != me.sadjo.classicpod.core.HapticLevel.non) }
            top.refresh()
            haptics.click()   // essai au nouveau niveau
        }),
        MenuItem(tr("Playlists"), tr("ordre par défaut"), chevron = true, action = { push(playlistPrefsScreen()) }),
    )
})

fun AppModel.playlistPrefsScreen() = Screen(tr("Playlists"), build = {
    listOf(
        MenuItem(tr("Ordre des playlists"), tr("par défaut, à l'ouverture"), settings.defaultOrder.label, action = {
            updateSettings { it.copy(defaultOrder = it.defaultOrder.toggled) }; top.refresh() }),
        MenuItem(tr("Ordres choisis par playlist"), tr("appui court : tout revenir au défaut"), "${settings.playlistOrders.size}", action = {
            updateSettings { it.copy(playlistOrders = emptyMap()) }; top.refresh(); show(tr("Toutes les playlists reprennent l'ordre par défaut")) }),
    )
})

/** Choix d'une couleur : la molette fait défiler avec aperçu en direct ; centre = garder, MENU = annuler. */
fun AppModel.colorScreen(
    title: String, names: List<String>, colors: List<androidx.compose.ui.graphics.Color>,
    get: () -> Int, set: (me.sadjo.classicpod.core.AppSettings, Int) -> me.sadjo.classicpod.core.AppSettings,
): Screen {
    val saved = get()
    val s = Screen(title, selection = saved, build = {
        names.mapIndexed { i, n ->
            MenuItem(n, detail = if (i == saved) "✓" else null, swatch = colors[i], action = {
                updateSettings { set(it, i) }
                popKeeping()
                show(tr("{0} : {1}", title, n))
            })
        }
    })
    s.onSelectionChange = { i -> updateSettings { set(it, i) } }
    s.onCancel = { updateSettings { set(it, saved) } }
    return s
}
