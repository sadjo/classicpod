package me.sadjo.classicpod

import me.sadjo.classicpod.core.AlbumDecision
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.LINKED_PREFIX
import me.sadjo.classicpod.core.LocalAlbum
import me.sadjo.classicpod.core.LocalLibrary
import me.sadjo.classicpod.core.SourceConfig
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.formatDuration
import me.sadjo.classicpod.core.tr

// Écrans de « Mes fichiers » : menu de la connexion (Artistes, Albums, Morceaux, Genres et Rechercher comme les autres
// connexions, plus Dossiers, import, dossiers liés, transfert Wi-Fi, « À vérifier »), actions sur les albums et titres.

/** La connexion « Mes fichiers » (une seule). */
fun AppModel.localConnection(): Connection? = connections.firstOrNull { it.kind == SourceKind.local }

/** Crée la connexion « Mes fichiers » au premier import (ou depuis « Ajouter une connexion »). */
fun AppModel.ensureLocalConnection(): Connection {
    localConnection()?.let { return it }
    val c = Connection(SourceConfig(kind = SourceKind.local, name = tr("Mes fichiers")), this)
    c.health = Health.Ok
    connections.add(c)
    saveConnections()
    refreshAll()
    return c
}

fun AppModel.isLocal(sourceID: String?) = sourceID != null && connection(sourceID)?.kind == SourceKind.local

/** Ligne d'état (accueil et menu) : copie, lecture des fichiers, mise à jour en ligne, sinon contenu. */
fun AppModel.localSummary(): String {
    local.status?.let { return it }
    if (local.enriching && local.enrichTotal > 0) return tr("Mise à jour des infos : {0}/{1} albums", local.enrichDone, local.enrichTotal)
    val lib = local.library
    val n = lib?.entries?.size ?: 0
    if (n == 0) return if (local.scanning) tr("lecture des fichiers…") else tr("aucun fichier · appui court : ajouter")
    return if (n > 1) tr("{0} titres · {1} albums", n, lib!!.albums.size) else tr("1 titre")
}

fun AppModel.openLocal(c: Connection) {
    local.rescan()
    push(localScreen(c))
}

fun AppModel.localScreen(c: Connection): Screen {
    val s = Screen(c.name, build = {
        val lib = local.library
        val items = mutableListOf<MenuItem>()
        local.status?.let { items += MenuItem(it, tr("en cours")) }
        if (local.enriching && local.enrichTotal > 0) {
            items += MenuItem(tr("Mise à jour des infos : {0}/{1} albums", local.enrichDone, local.enrichTotal), tr("MusicBrainz, pochettes, photos d'artistes"))
        } else local.enrichPaused?.let { items += MenuItem(tr("Mise à jour des infos en pause"), it, action = { local.enrich(); top.refresh() }) }
        if (lib == null || lib.entries.isEmpty()) {
            items += MenuItem(if (local.scanning) tr("Lecture des fichiers…") else tr("Aucun fichier pour l'instant"),
                tr("ajoutez des fichiers, liez un dossier ou utilisez le transfert Wi-Fi"))
        } else {
            items += MenuItem(tr("Artistes"), chevron = true, action = { push(artistsScreen(c)) })
            items += MenuItem(tr("Albums"), detail = "${lib.albums.size}", chevron = true, action = { push(albumsScreen(c, tr("Albums"))) })
            items += MenuItem(tr("Morceaux"), detail = "${lib.entries.size}", chevron = true, action = { push(allTracksScreen(c)) })
            if (lib.genres.isNotEmpty()) items += MenuItem(tr("Genres"), chevron = true, action = { push(genresScreen(c)) })
            items += MenuItem(tr("Dossiers"), chevron = true, action = { push(localFolderScreen(c, "")) })
            items += MenuItem(tr("Rechercher"), chevron = true, action = { sheet = SheetKind.Search(c.id) })
            val review = local.reviewAlbums().size
            if (review > 0) items += MenuItem(tr("À vérifier"), tr("albums reconnus avec un doute"), "$review", chevron = true,
                action = { push(localReviewScreen(c)) })
        }
        items += MenuItem(tr("Ajouter des fichiers…"), tr("copiés dans l'app"), chevron = true, action = { pickAudioFiles?.invoke() })
        items += MenuItem(tr("Ajouter un dossier…"), tr("copié en entier dans l'app"), chevron = true, action = { pickFolderToCopy?.invoke() })
        items += MenuItem(tr("Lier un dossier…"), tr("lu sur place, sans copie"), chevron = true, action = { pickFolderToLink?.invoke() })
        if (local.linked.isNotEmpty()) items += MenuItem(tr("Dossiers liés"), detail = "${local.linked.size}", chevron = true,
            action = { push(linkedFoldersScreen()) })
        items += MenuItem(tr("Transfert Wi-Fi"), tr("depuis le navigateur d'un ordinateur"), chevron = true, action = { push(transferScreen()) })
        items += onlineMetadataItem()
        items += MenuItem(tr("Espace utilisé"), tr("fichiers copiés dans l'app"), formatBytes(local.copiedSize))
        items
    })
    s.sourceID = c.id
    s.isSourceRoot = true
    return s
}

/** Réglage « Compléter les infos en ligne » (menu « Mes fichiers » et fiche de la connexion). */
fun AppModel.onlineMetadataItem() = MenuItem(tr("Compléter les infos en ligne"), tr("pochettes, noms, photos d'artistes (MusicBrainz)"),
    if (settings.onlineMetadata) tr("Oui") else tr("Non"), action = {
        updateSettings { it.copy(onlineMetadata = !it.onlineMetadata) }
        if (settings.onlineMetadata) local.enrich() else local.stopEnrich()
        top.refresh()
    })

// MARK: - Dossiers

fun AppModel.localFolderScreen(c: Connection, path: String): Screen {
    val s = Screen(if (path.isEmpty()) tr("Dossiers") else local.folderLabel(path), build = build@{
        val lib = local.library ?: return@build emptyList()
        val (folders, tracks) = lib.folder(path)
        val items = mutableListOf<MenuItem>()
        if (tracks.size > 1) {
            items += MenuItem(tr("▶ Tout lire"), detail = "${tracks.size}", action = { playAndShow(tracks, 0) })
            items += MenuItem(tr("⤮ Aléatoire"), action = { playAndShow(tracks.shuffled(), 0) })
        }
        items += folders.map { f ->
            MenuItem(local.folderLabel(f), if (f.startsWith(LINKED_PREFIX) && !f.contains('/')) tr("dossier lié") else null,
                "${lib.paths(f).size}", chevron = true, action = { push(localFolderScreen(c, f)) }, longAction = { push(localFolderActions(c, f)) })
        }
        items += tracks.mapIndexed { i, t ->
            MenuItem(t.displayTitle, t.artist, formatDuration(t.duration.toDouble()), marks = { marks(t) },
                action = { playAndShow(tracks, i) }, longAction = { push(trackActionsScreen(t)) })
        }
        items.ifEmpty { listOf(MenuItem(tr("Dossier vide"))) }
    })
    s.sourceID = c.id
    return s
}

private fun AppModel.folderTracks(path: String): List<Track> {
    val lib = local.library ?: return emptyList()
    val set = lib.paths(path).toSet()
    return lib.entries.filter { it.file.path in set }.map { lib.track(it, lib.albumOf(it.file.path)) }
}

fun AppModel.localFolderActions(c: Connection, path: String) = Screen(local.folderLabel(path), build = {
    val items = mutableListOf(
        MenuItem(tr("▶ Lire"), action = { pop(); playAndShow(folderTracks(path), 0) }),
        MenuItem(tr("⤮ Aléatoire"), action = { pop(); playAndShow(folderTracks(path).shuffled(), 0) }),
    )
    val linkedRoot = local.linked.firstOrNull { it.prefix == path }
    when {
        linkedRoot != null -> items += MenuItem(tr("Retirer le dossier lié"), tr("ses fichiers ne sont pas touchés"), action = {
            local.unlink(linkedRoot); popKeeping()
        })
        !path.startsWith(LINKED_PREFIX) -> items += MenuItem(tr("Supprimer"), tr("confirmation demandée"), action = {
            val paths = local.library?.paths(path) ?: emptyList()
            popKeeping()
            confirmLocalDelete(local.folderLabel(path), paths)
        })
    }
    items += MenuItem(tr("Annuler"), action = { pop() })
    items
})

/** Suppression de fichiers copiés (jamais ceux d'un dossier lié), à confirmer : « Annuler » est sélectionné. */
fun AppModel.confirmLocalDelete(title: String, paths: List<String>, after: () -> Unit = {}) {
    val copied = paths.filter { !it.startsWith(LINKED_PREFIX) }
    if (copied.isEmpty()) { show(tr("Fichiers d'un dossier lié : jamais supprimés par l'app")); return }
    push(Screen(tr("Supprimer ?"), build = {
        listOf(
            MenuItem(tr("Annuler"), action = { pop() }),
            MenuItem(tr("Supprimer « {0} »", title), if (copied.size > 1) tr("{0} fichiers effacés du téléphone", copied.size) else tr("fichier effacé du téléphone"),
                action = {
                    val (n, kept) = local.delete(copied)
                    popKeeping()
                    after()
                    show(if (kept > 0) tr("{0} fichier(s) supprimé(s), {1} d'un dossier lié gardé(s)", n, kept) else tr("{0} fichier(s) supprimé(s)", n))
                }),
        )
    }))
}

// MARK: - Actions (appui long)

/** Actions propres à « Mes fichiers » pour un album : nouvelle recherche, annulation des corrections, suppression. */
fun AppModel.localAlbumActions(c: Connection, a: AlbumItem): List<MenuItem> {
    if (c.kind != SourceKind.local) return emptyList()
    val lib = local.library ?: return emptyList()
    val album = lib.album(a.id.raw) ?: return emptyList()
    val items = mutableListOf<MenuItem>()
    lib.rawAlbum(a.id.raw)?.let { raw ->
        items += MenuItem(tr("Rechercher à nouveau"), tr("infos et pochette en ligne"), action = { local.retry(raw); pop() })
    }
    if (album.entries.any { it.corrected }) {
        items += MenuItem(tr("Annuler les corrections"), tr("retour aux tags des fichiers"), action = {
            local.revert(album); pop(); show(tr("Corrections de « {0} » annulées", a.displayTitle))
        })
    }
    if (album.entries.any { !it.file.path.startsWith(LINKED_PREFIX) }) {
        items += MenuItem(tr("Supprimer"), tr("fichiers copiés dans l'app"), action = {
            popKeeping(); confirmLocalDelete(a.displayTitle, album.entries.map { it.file.path })
        })
    }
    return items
}

/** « Supprimer le fichier » pour un titre copié dans l'app. */
fun AppModel.localTrackAction(t: Track): MenuItem? {
    if (!isLocal(t.id.source) || t.id.raw.startsWith(LINKED_PREFIX)) return null
    return MenuItem(tr("Supprimer le fichier"), tr("confirmation demandée"), action = {
        popKeeping(); confirmLocalDelete(t.displayTitle, listOf(t.id.raw))
    })
}

// MARK: - Dossiers liés

fun AppModel.linkedFoldersScreen() = Screen(tr("Dossiers liés"), build = {
    local.linked.map { f ->
        val n = local.library?.paths(f.prefix)?.size ?: 0
        MenuItem(f.name, tr("{0} titre(s) · lu sur place", n), chevron = true, action = {
            push(Screen(f.name, build = {
                listOf(
                    MenuItem(tr("Annuler"), action = { pop() }),
                    MenuItem(tr("Retirer le dossier lié"), tr("ses fichiers ne sont pas touchés"), action = { local.unlink(f); popKeeping() }),
                )
            }))
        })
    } + MenuItem(tr("+ Lier un dossier…"), chevron = true, action = { pickFolderToLink?.invoke() })
})

// MARK: - À vérifier

fun AppModel.localReviewScreen(c: Connection): Screen {
    val s = Screen(tr("À vérifier"), build = {
        val list = local.reviewAlbums()
        if (list.isEmpty()) listOf(MenuItem(tr("Plus rien à vérifier"))) else list.map { (a, d) ->
            MenuItem(a.title.ifEmpty { LocalLibrary.folderName(a) }, listOf(a.artist, tr("{0} titre(s)", a.entries.size)).filter { it.isNotEmpty() }.joinToString(" · "),
                "${d.proposals.size}", chevron = true, action = { push(localReviewAlbumScreen(c, a, d)) })
        }
    })
    s.sourceID = c.id
    return s
}

/** Propositions pour un album : choisir, laisser tel quel ou rechercher à nouveau. */
fun AppModel.localReviewAlbumScreen(c: Connection, a: LocalAlbum, d: AlbumDecision): Screen {
    val s = Screen(a.title.ifEmpty { LocalLibrary.folderName(a) }, build = {
        listOf(MenuItem(tr("Vos fichiers"), listOf(a.artist, tr("{0} titre(s)", a.entries.size)).filter { it.isNotEmpty() }.joinToString(" · "))) +
            d.proposals.map { p ->
                MenuItem(p.title, listOfNotNull(p.artist, p.year?.toString(), tr("{0} pistes", p.trackCount)).joinToString(" · "),
                    "${(p.score * 100).toInt()} %",
                    cover = if (settings.onlineMetadata) CoverRef(c.id, CoverRef.Kind.album, "proposition:" + p.releaseID, p.title,
                        "https://coverartarchive.org/release/${p.releaseID}/front-250") else null,
                    action = { local.choose(a, p.releaseID); popKeeping(); show(tr("Mise à jour de « {0} »…", p.title)) })
            } + listOf(
                MenuItem(tr("Laisser tel quel"), tr("plus jamais modifié automatiquement"), action = { local.keep(a); popKeeping() }),
                MenuItem(tr("Rechercher à nouveau"), action = { local.retry(a); popKeeping() }),
            )
    })
    s.sourceID = c.id
    return s
}
