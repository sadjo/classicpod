package me.sadjo.classicpod

import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.ArtistItem
import me.sadjo.classicpod.core.GenreItem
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

// Écrans de l'app (maquettes/app-classicpod.html) : les mêmes pour toutes les connexions.
// Port de ios/Sources/ClassicPod/Screens.swift.

private fun errorText(e: Throwable) = e.message ?: e.toString()

// MARK: - Accueil

fun AppModel.homeScreen() = Screen("ClassicPod", build = {
    val items = mutableListOf<MenuItem>()
    // Favoris en premier, seulement s'il y en a.
    if (favorites.isNotEmpty()) {
        items += MenuItem("Favoris", detail = "${favorites.size}", chevron = true, icon = MenuIcon.Star, action = { push(favoritesScreen()) })
    }
    offlineHomeItem()?.let { items += it }
    if (connections.isEmpty()) {
        items += MenuItem("Ajouter une connexion", "Synology Audio Station…", chevron = true, action = { sheet = SheetKind.AddConnection })
    }
    if (!network.online) items += MenuItem("⚠ Hors ligne", "pas de réseau : listes déjà vues seulement")
    for (c in connections.filter { !it.connected }) {
        items += MenuItem("⚠ ${c.name}", "connexion requise · appui court", action = { sheet = SheetKind.Login(c.id) })
    }
    items += connections.map { c ->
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
    items += MenuItem("En cours", if (player.queue.isEmpty()) null else "${player.queue.size} titre(s) · maintenir : vider",
        chevron = true, icon = MenuIcon.NowPlaying, action = { push(nowPlayingScreen()) },
        longAction = {
            if (player.queue.isNotEmpty()) { player.clear(); top.refresh(); show("Liste de lecture vidée") }
        })
    items += MenuItem("Lecture aléatoire", if (connections.any { it.connected }) null else "aucune connexion", icon = MenuIcon.Shuffle,
        action = { shuffleAll() })
    items += MenuItem("Réglages", chevron = true, icon = MenuIcon.Gear, action = { push(settingsScreen()) })
    items
})

fun nowPlayingScreen() = Screen("En cours", Screen.Kind.nowPlaying)

fun AppModel.playAndShow(tracks: List<Track>, at: Int) {
    if (tracks.isEmpty()) return
    player.play(tracks, at)
    push(nowPlayingScreen())
}

/** Tous les morceaux des connexions ouvertes, mélangés. */
fun AppModel.shuffleAll() {
    // Spotify exclu : ses titres ne sont jamais mêlés à ceux d'autres services (règles de Spotify).
    val open = connections.filter { it.connected && it.kind != SourceKind.spotify }
    if (open.isEmpty()) { show("Aucune connexion ouverte"); return }
    show("Lecture aléatoire…")
    scope.launch {
        val all = mutableListOf<Track>()
        for (c in open) all += runCatching { dTracks(c) }.getOrDefault(emptyList())
        if (all.isEmpty()) show("Aucun morceau") else playAndShow(all.shuffled(), 0)
    }
}

/** Écran rattaché à une connexion (reconnexion si la session est refusée). */
fun sourceScreen(title: String, c: Connection, loader: suspend () -> List<MenuItem>) =
    Screen(title, loader = loader).also { it.sourceID = c.id }

// MARK: - Menu d'une connexion

fun AppModel.sourceScreen(c: Connection): Screen {
    val s = Screen(c.name, build = {
        val items = mutableListOf(
            MenuItem("Artistes", chevron = true, action = { push(artistsScreen(c)) }, prefetch = { dArtists(c) }),
            MenuItem("Albums", chevron = true, action = { push(albumsScreen(c, "Albums")) }, prefetch = { dAlbums(c) }),
            MenuItem("Morceaux", chevron = true, action = { push(allTracksScreen(c)) }, prefetch = { dTracks(c) }),
        )
        if (c.source.hasGenres) items += MenuItem("Genres", chevron = true, action = { push(genresScreen(c)) }, prefetch = { dGenres(c) })
        items += MenuItem("Playlists", chevron = true, action = { push(playlistsScreen(c)) }, prefetch = { dPlaylists(c) })
        // Spotify : pas de recherche pour l'instant (quota de requêtes vite épuisé).
        if (c.kind != SourceKind.spotify) items += MenuItem("Rechercher", chevron = true, action = { sheet = SheetKind.Search(c.id) })
        items
    })
    s.sourceID = c.id
    s.isSourceRoot = true
    return s
}

fun AppModel.artistsScreen(c: Connection) = sourceScreen("Artistes", c) {
    val artists = dArtists(c)
    if (c.kind == SourceKind.audioStation) warm { dAlbums(c) }     // images de repli des artistes
    val items = artists.map { a ->
        MenuItem(a.displayName, chevron = true, cover = a.cover, action = { push(artistScreen(c, a)) },
            prefetch = { dAlbums(c, artist = a) }, longAction = artistLongAction(c, a))
    }
    covers.prefetch(items.mapNotNull { it.cover })
    listOf(carouselEntry("Artistes", items)) + items
}

/** Artiste : Albums, Morceaux. */
fun AppModel.artistScreen(c: Connection, a: ArtistItem): Screen {
    val s = Screen(a.displayName, build = {
        val items = mutableListOf(
            MenuItem("Albums", chevron = true, action = { push(albumsScreen(c, a.displayName, artist = a)) }, prefetch = { dAlbums(c, artist = a) }),
        )
        // Spotify : les titres d'un artiste passent par la recherche, retirée pour l'instant (quota).
        if (c.kind != SourceKind.spotify) {
            items += MenuItem("Morceaux", chevron = true, action = { push(artistTracksScreen(c, a)) }, prefetch = { dTracks(c, artist = a) })
        }
        items
    })
    s.sourceID = c.id
    return s
}

fun AppModel.artistTracksScreen(c: Connection, a: ArtistItem) = sourceScreen("Morceaux · ${a.displayName}", c) {
    val tracks = dTracks(c, artist = a)
    listOf(
        MenuItem("▶ Tout lire", detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
        MenuItem("⤮ Aléatoire", action = { playAndShow(tracks.shuffled(), 0) }),
    ) + trackItems(tracks)
}

/** Ligne « Carrousel » en tête d'une liste d'artistes ou d'albums. */
fun AppModel.carouselEntry(title: String, items: List<MenuItem>) = MenuItem("Carrousel", chevron = true, icon = MenuIcon.Carousel, action = {
    val s = Screen(title, Screen.Kind.carousel)
    s.sourceID = top.sourceID          // même connexion que la liste (règles de Spotify, logo)
    s.items = items
    push(s)
})

fun AppModel.albumsScreen(c: Connection, title: String, artist: ArtistItem? = null, genre: GenreItem? = null) = sourceScreen(title, c) {
    val albums = dAlbums(c, artist, genre)
    val items = mutableListOf<MenuItem>()
    if (genre != null) {
        items += MenuItem("▶ Tous les morceaux", action = {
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
        MenuItem("▶ Tout lire", detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
        MenuItem("⤮ Aléatoire", action = { playAndShow(tracks.shuffled(), 0) }),
    ) + tracks.mapIndexed { i, t ->
        val n = if (t.track > 0) (if (multiDisc) "${t.disc}-${t.track}" else "${t.track}") else "${i + 1}"
        MenuItem("$n. ${t.displayTitle}", if (t.artist != album.artist && t.artist.isNotEmpty()) t.artist else null,
            formatDuration(t.duration.toDouble()), marks = { marks(t) },
            action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(t)) })
    }
}

fun AppModel.allTracksScreen(c: Connection) = sourceScreen("Morceaux", c) {
    val tracks = dTracks(c)
    listOf(MenuItem("⤮ Aléatoire", detail = "${tracks.size}", action = { playAndShow(tracks.shuffled(), 0) })) + trackItems(tracks)
}

fun AppModel.trackItems(tracks: List<Track>) = tracks.mapIndexed { i, t ->
    MenuItem(t.displayTitle, t.artist, marks = { marks(t) }, action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(t)) })
}

fun AppModel.genresScreen(c: Connection) = sourceScreen("Genres", c) {
    dGenres(c).map { g ->
        MenuItem(g.displayName, chevron = true, action = { push(albumsScreen(c, g.displayName, genre = g)) }, prefetch = { dAlbums(c, genre = g) })
    }
}

fun AppModel.searchResultsScreen(c: Connection, keyword: String) = sourceScreen("« $keyword »", c) {
    val r = call(c) { it.search(keyword) }
    val items = mutableListOf<MenuItem>()
    items += r.artists.map { a -> MenuItem(a.displayName, badge = "ARTISTE", chevron = true, action = { push(artistScreen(c, a)) }) }
    items += r.albums.map { al ->
        MenuItem(al.displayTitle, al.artist, badge = "ALBUM", marks = { marks(c, al) }, chevron = true,
            action = { push(albumScreen(c, al)) }, longAction = { push(albumActionsScreen(c, al)) })
    }
    items += trackItems(r.tracks)
    items.ifEmpty { listOf(MenuItem("Aucun résultat")) }
}

/** Actions sur un titre (appui long). */
fun AppModel.trackActionsScreen(t: Track) = Screen(t.displayTitle, build = {
    val items = mutableListOf(MenuItem("Lire maintenant", action = { pop(); playAndShow(listOf(t), 0) }))
    val c = connection(t.id.source)
    if (c != null && c.source.canRate) {
        val r = t.rating ?: 0
        items += MenuItem("Note", detail = "★".repeat(r) + "☆".repeat(5 - r), chevron = true, action = { push(ratingScreen(c, t)) })
    }
    offlineTrackAction(t)?.let { items += it }
    openInAppItem(t.id.source, t.id.raw, "track")?.let { items += it }
    items += MenuItem("Annuler", action = { pop() })
    items
})

fun AppModel.ratingScreen(c: Connection, t: Track) = Screen("Note", selection = t.rating ?: 0, build = {
    (0..5).map { n ->
        MenuItem(if (n == 0) "Aucune" else "★".repeat(n), action = {
            scope.launch {
                try { call(c) { it.setRating(t, n) }; show("Note enregistrée") } catch (e: Exception) { show(errorText(e)) }
            }
            pop(); pop()
        })
    }
})

// MARK: - Playlists

fun AppModel.playlistsScreen(c: Connection) = sourceScreen("Playlists", c) {
    dPlaylists(c).map { p ->
        MenuItem(p.name, badge = p.badge, marks = { marks(c, p) }, chevron = true,
            action = { push(playlistScreen(c, p)) }, prefetch = { dPlaylistTracks(c, p) },
            longAction = { push(playlistActionsScreen(c, p)) })
    }
}

/** Suppression d'une playlist (appui long sur le bouton central), à confirmer : « Annuler » est sélectionné. */
fun AppModel.confirmDeletePlaylist(c: Connection, p: PlaylistItem) {
    push(Screen("Supprimer ?", build = {
        listOf(
            MenuItem("Annuler", action = { pop() }),
            MenuItem("Supprimer « ${p.name} »", "les morceaux restent sur le serveur", action = { scope.launch { deletePlaylist(c, p) } }),
        )
    }))
}

private suspend fun AppModel.deletePlaylist(c: Connection, p: PlaylistItem) {
    try {
        call(c) { it.deletePlaylist(p) }
        updateSettings { it.copy(playlistOrders = it.playlistOrders - p.id.key) }
        haptics.click()
        show("« ${p.name} » supprimée")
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
                MenuItem("▶ Tout lire", detail = "${tracks.size}", action = { playAndShow(tracks, 0) }),
                MenuItem("⤮ Aléatoire", action = { playAndShow(tracks.shuffled(), 0) }),
                MenuItem("⇅ Ordre", if (settings.playlistOrders[key] == null) "ordre par défaut (Réglages)" else "choisi pour cette playlist",
                    order.label, action = {
                        updateSettings { it.withOrder(order.toggled, key) }
                        screen.refresh()
                        show(if (order.toggled == PlaylistOrder.recents) "Récents d'abord — gardé pour la prochaine fois"
                             else "Ordre de la playlist — gardé pour la prochaine fois")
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

fun AppModel.settingsScreen() = Screen("Réglages", build = {
    listOf(
        MenuItem("Connexions", "ajouter, modifier, ordre de l'accueil", "${connections.size}", chevron = true, action = { push(connectionsScreen()) }),
        MenuItem("Qualité", "lecture Wi-Fi et 4G / 5G", chevron = true, action = { push(qualityScreen()) }),
        MenuItem("Apparence", "écran, couleurs, vibrations, playlists", chevron = true, action = { push(lookScreen()) }),
        MenuItem("Aide", "molette, connexions, écoute, hors ligne…", chevron = true, action = { push(helpScreen()) }),
        MenuItem("À propos", "version, mentions légales, confidentialité", "v$appVersion", chevron = true, action = { push(aboutScreen()) }),
    )
})

val appVersion: String get() = BuildConfig.VERSION_NAME

fun AppModel.openURL(url: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { show("Aucune app pour ouvrir ce lien") }
}

/** À propos : version, éditeur, site, confidentialité et mentions légales (marques des services). */
fun AppModel.aboutScreen(): Screen {
    val site = "https://sadjo.github.io/classicpod/"
    return Screen("À propos", build = {
        listOf(
            MenuItem("ClassicPod", "lecteur de musique à molette", "v$appVersion (${BuildConfig.VERSION_CODE})"),
            MenuItem("© 2026 sadjo", "tous droits réservés"),
            MenuItem("Site et documentation", shortURL(site), chevron = true, action = { openURL(site) }),
            MenuItem("Confidentialité", "aucune donnée collectée par l'éditeur", chevron = true, action = { openURL(site + "confidentialite.html") }),
            MenuItem("Mentions légales", "marques et services tiers", chevron = true, action = { push(legalScreen()) }),
        )
    })
}

/** Mentions légales : éditeur, licence, indépendance vis-à-vis des services et marques citées. */
fun legalScreen() = Screen("Mentions légales", build = {
    listOf(
        MenuItem("Éditeur", "sadjo — © 2026, tous droits réservés"),
        MenuItem("App indépendante", "non affiliée aux services ci-dessous, ni approuvée par eux"),
        MenuItem("Spotify", "Spotify® est une marque de Spotify AB ; compte Premium requis"),
        MenuItem("Synology", "Synology® et Audio Station sont des marques de Synology Inc."),
        MenuItem("Subsonic, Navidrome", "marques de leurs auteurs respectifs"),
        MenuItem("Jellyfin, Emby", "marques de leurs auteurs respectifs"),
        MenuItem("Android, Google Play", "marques de Google LLC"),
        MenuItem("Vos données", "restent sur le téléphone (coffre chiffré) et vos serveurs"),
    )
})

fun shortURL(s: String) = s.removePrefix("https://").removePrefix("http://")

fun AppModel.connectionsScreen() = Screen("Connexions", build = {
    connections.map { c ->
        MenuItem(c.name, c.kind.label, if (c.connected) "✓" else "⚠", chevron = true, action = { push(connectionScreen(c)) })
    } + (if (connections.size > 1) listOf(MenuItem("Ordre de l'accueil", "déplacer les connexions", chevron = true, icon = MenuIcon.Move,
        action = { push(connectionOrderScreen()) })) else emptyList()) +
        MenuItem("+ Ajouter une connexion", chevron = true, action = { sheet = SheetKind.AddConnection })
})

/** Appui long sur un artiste : lien vers l'artiste dans Spotify (règles de la marque). */
fun AppModel.artistLongAction(c: Connection, a: ArtistItem): (() -> Unit)? {
    if (c.kind != SourceKind.spotify) return null
    val link = spotifyLinkItem("artist", a.id.raw)
    return { push(Screen(a.displayName, build = { listOf(link, MenuItem("Annuler", action = { pop() })) })) }
}

/**
 * Ordre des connexions (accueil) : appui central sur une connexion pour la prendre, molette pour la déplacer,
 * appui central pour la poser. L'ordre est enregistré à chaque pose (et au retour par MENU).
 */
fun AppModel.connectionOrderScreen(): Screen {
    var picked: String? = null
    val s = Screen("Ordre de l'accueil")
    s.build = {
        connections.map { c ->
            val moving = picked == c.id
            MenuItem(c.name, if (moving) "molette : déplacer · appui central : poser" else c.kind.label + " · glisser pour déplacer",
                icon = if (moving) MenuIcon.Move else MenuIcon.Source(c.kind),
                action = {
                    if (picked == null) { picked = c.id; haptics.click() }
                    else { picked = null; saveConnections(); haptics.click(); show("Ordre enregistré") }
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
            show("Ordre enregistré")
        }
    }
    s.refresh()
    return s
}

/** Fiche d'une connexion : nom, adresse, compte, connexion, ordre, suppression. */
fun AppModel.connectionScreen(c: Connection) = Screen(c.name, build = {
    val items = mutableListOf(
        MenuItem("Type", detail = c.kind.label),
        MenuItem("Nom", "appui court : renommer", c.name, action = { sheet = SheetKind.Rename(c.id) }),
    )
    if (c.config.url.isNotEmpty()) {
        items += MenuItem("Adresse", "appui court : modifier", shortURL(c.config.url), action = { sheet = SheetKind.Address(c.id) })
    }
    items += MenuItem("Compte", detail = if (c.connected) c.config.account else "Se connecter ›",
        action = { if (!c.connected) sheet = SheetKind.Login(c.id) })
    if (c.kind == SourceKind.audioStation) {
        val perso = c.config.library == "personal"
        items += MenuItem("Bibliothèques affichées", "appui court : changer", if (perso) "Espace perso" else "Perso et partagé",
            action = { setPersonalOnly(c, !perso) })
        items += MenuItem("Double authentification",
            if (secrets[c.secretKey("did")] != null) "téléphone reconnu (jeton DSM)" else "code demandé à la connexion")
    }
    items += MenuItem("Diagnostic", healthLine(c) ?: "réponse, identifiants, essai de lecture, erreurs", c.health.symbol,
        chevron = true, action = { push(diagnosticScreen(c)) })
    if (c.connected) items += MenuItem("Se déconnecter", "session et jeton oubliés sur ce téléphone", action = { logout(c) })
    items += MenuItem("Monter dans l'accueil", action = { moveConnectionUp(c) })
    items += MenuItem("Supprimer la connexion", "identifiants et cache effacés du téléphone", action = {
        push(Screen("Supprimer ?", build = {
            listOf(
                MenuItem("Annuler", action = { pop() }),
                MenuItem("Supprimer « ${c.name} »", action = { removeConnection(c); popKeeping(); popKeeping() }),
            )
        }))
    })
    items
})

private fun cycle(q: StreamQuality): StreamQuality = q.nextValue()

fun AppModel.qualityScreen() = Screen("Qualité", build = {
    listOf(
        MenuItem("Lecture en Wi-Fi", detail = settings.wifiQuality.label, action = {
            updateSettings { it.copy(wifiQuality = cycle(it.wifiQuality)) }; top.refresh() }),
        MenuItem("Lecture en 4G / 5G", detail = settings.cellularQuality.label, action = {
            updateSettings { it.copy(cellularQuality = cycle(it.cellularQuality)) }; top.refresh() }),
        MenuItem("Titres gardés sur le téléphone", "qualité des prochains téléchargements", settings.offlineQuality.label, action = {
            updateSettings { it.copy(offlineQuality = cycle(it.offlineQuality)) }; top.refresh() }),
        MenuItem("Télécharger en 4G / 5G", "sinon, en attente du Wi-Fi", if (settings.offlineCellular) "Oui" else "Non", action = {
            updateSettings { it.copy(offlineCellular = !it.offlineCellular) }; top.refresh(); offline.resume() }),
    )
})

fun AppModel.lookScreen() = Screen("Apparence", build = {
    listOf(
        MenuItem("Style d'écran", detail = settings.style.label, action = {
            updateSettings { it.copy(style = if (it.style == ScreenStyle.classique) ScreenStyle.moderne else ScreenStyle.classique) }; top.refresh() }),
        MenuItem("Écran", detail = settings.theme.label, action = {
            updateSettings { it.copy(theme = it.theme.nextValue<ScreenTheme>()) }; top.refresh() }),
        MenuItem("Couleur du corps", detail = Palette.bodies.getOrNull(settings.body)?.name, chevron = true, action = {
            push(colorScreen("Corps", Palette.bodies.map { it.name }, Palette.bodies.map { hexColor(it.top) },
                { settings.body }, { s, i -> s.copy(body = i) }))
        }),
        MenuItem("Couleur de la molette", detail = Palette.wheels.getOrNull(settings.wheel)?.name, chevron = true, action = {
            push(colorScreen("Molette", Palette.wheels.map { it.name }, Palette.wheels.map { hexColor(it.fill) },
                { settings.wheel }, { s, i -> s.copy(wheel = i) }))
        }),
        MenuItem("Couleur de sélection", "menu actif, barres de lecture", Palette.accents.getOrNull(settings.accent)?.name, chevron = true, action = {
            push(colorScreen("Sélection", Palette.accents.map { it.name }, Palette.accents.map { hexColor(it.hex ?: "#3d86d8") },
                { settings.accent }, { s, i -> s.copy(accent = i) }))
        }),
        MenuItem("Taille du texte", "écran : listes, titres, En cours", settings.textSize.label, action = {
            updateSettings { it.copy(textSize = it.textSize.next) }; top.refresh() }),
        MenuItem("Carrousel", "albums et artistes : diapositive, 3D, fondu, grille", settings.carouselStyle.label, action = {
            updateSettings { it.copy(carouselStyle = it.carouselStyle.next) }; top.refresh() }),
        MenuItem("Mode immersif", "plein écran, sans barre d'état", if (settings.immersive) "Oui" else "Non", action = {
            updateSettings { it.copy(immersive = !it.immersive) }; top.refresh() }),
        MenuItem("Sensibilité de la molette", "lente 12 crans/tour · normale 16 · rapide 24", settings.wheelSensitivity.label, action = {
            updateSettings { it.copy(wheelSensitivity = it.wheelSensitivity.next) }; top.refresh() }),
        MenuItem("Vibrations", "intensité : crans de la molette, boutons", settings.hapticLevel.label, action = {
            updateSettings { val l = it.hapticLevel.next; it.copy(hapticLevel = l, haptics = l != me.sadjo.classicpod.core.HapticLevel.non) }
            top.refresh()
            haptics.click()   // essai au nouveau niveau
        }),
        MenuItem("Playlists", "ordre par défaut", chevron = true, action = { push(playlistPrefsScreen()) }),
    )
})

fun AppModel.playlistPrefsScreen() = Screen("Playlists", build = {
    listOf(
        MenuItem("Ordre des playlists", "par défaut, à l'ouverture", settings.defaultOrder.label, action = {
            updateSettings { it.copy(defaultOrder = it.defaultOrder.toggled) }; top.refresh() }),
        MenuItem("Ordres choisis par playlist", "appui court : tout revenir au défaut", "${settings.playlistOrders.size}", action = {
            updateSettings { it.copy(playlistOrders = emptyMap()) }; top.refresh(); show("Toutes les playlists reprennent l'ordre par défaut") }),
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
                show("$title : $n")
            })
        }
    })
    s.onSelectionChange = { i -> updateSettings { set(it, i) } }
    s.onCancel = { updateSettings { set(it, saved) } }
    return s
}
