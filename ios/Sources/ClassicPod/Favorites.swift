#if os(iOS)
import Foundation
import ClassicPodCore
import SwiftUI

/// Raccourci du menu « Favoris » vers un album ou une playlist d'une connexion.
struct Favorite: Codable, Identifiable, Equatable {
    enum Target: Codable, Equatable {
        case album(AlbumItem)
        case playlist(PlaylistItem)
    }
    var id = UUID()
    var connectionID: String
    var target: Target
    var added = Date()

    var itemKey: String {
        switch target { case .album(let a): "album|" + a.id.key; case .playlist(let p): "playlist|" + p.id.key }
    }
    var title: String {
        switch target { case .album(let a): a.displayTitle; case .playlist(let p): p.name }
    }
    var cover: CoverRef? {
        switch target { case .album(let a): a.cover; case .playlist(let p): p.cover }
    }
}

/// Favoris enregistrés dans UserDefaults (sans secret).
enum FavoriteStore {
    static let key = "classicpod.favoris"
    static func load() -> [Favorite] {
        renameKey("molette.favoris", to: key)
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Favorite].self, from: d)) ?? []
    }
    static func save(_ list: [Favorite]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }
}

extension AppModel {
    /// « Écouter sur Spotify » / « Ouvrir dans l'app Deezer » (lien universel, ouvre l'app officielle si installée).
    func openInAppItem(_ id: ItemID, _ type: String) -> MenuItem? {
        if connection(id.source)?.kind == .spotify { return spotifyLinkItem(type, id.raw) }
        return nil
    }

    func isFavorite(_ key: String) -> Bool { favorites.contains { $0.itemKey == key } }

    func toggleFavorite(_ f: Favorite) {
        if let i = favorites.firstIndex(where: { $0.itemKey == f.itemKey }) {
            favorites.remove(at: i)
            show(tr("« {0} » retiré des favoris", f.title))
        } else {
            favorites.append(f)
            show(tr("« {0} » ajouté aux favoris", f.title))
        }
        FavoriteStore.save(favorites)
        refreshAll()
        // Dernier favori retiré depuis le menu Favoris : retour à l'accueil (le menu n'existe plus).
        if favorites.isEmpty, stack.contains(where: { $0.title == tr("Favoris") }) { popToRoot() }
    }

    /// Connexion supprimée : ses favoris aussi.
    func removeFavorites(of connectionID: String) {
        favorites.removeAll { $0.connectionID == connectionID }
        FavoriteStore.save(favorites)
    }

    /// Ligne « ★ Ajouter aux favoris » / « Retirer des favoris » d'un menu d'actions. Pas pour Spotify : ses règles
    /// interdisent d'enregistrer ses contenus dans l'app (et de les mêler à ceux d'autres services).
    func favoriteAction(_ f: Favorite) -> MenuItem? {
        guard connection(f.connectionID)?.kind != .spotify else { return nil }
        let on = isFavorite(f.itemKey)
        return MenuItem(title: on ? tr("☆ Retirer des favoris") : tr("★ Ajouter aux favoris"),
                        subtitle: on ? nil : tr("raccourci dans le menu Favoris de l'accueil"),
                        action: { [unowned self] in toggleFavorite(f); pop() })
    }

    /// Actions propres à l'édition sur un album (vides dans l'édition App Store).
    func extraAlbumActions(_ a: AlbumItem) -> [MenuItem] {
        return []
    }

    /// Appui long sur un album.
    func albumActionsScreen(_ c: Connection, _ a: AlbumItem) -> Screen {
        Screen(a.displayTitle) { [unowned self] in [
            MenuItem(title: tr("▶ Lire"), action: { [unowned self] in
                pop()
                Task { do { playAndShow(try await dAlbumTracks(c, a), at: 0) } catch { show(error.localizedDescription) } }
            }),
        ] + [favoriteAction(Favorite(connectionID: c.id, target: .album(a))),
             offlineGroupAction(c, id: a.id, kind: .album, title: a.displayTitle, subtitle: a.artist, cover: a.cover,
                                tracks: { [unowned self] in try await dAlbumTracks(c, a) }),
             openInAppItem(a.id, "album")].compactMap { $0 } + localAlbumActions(c, a) + extraAlbumActions(a) + [
            MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
        ] }
    }

    /// Appui long sur une playlist.
    func playlistActionsScreen(_ c: Connection, _ p: PlaylistItem) -> Screen {
        Screen(p.name) { [unowned self] in
            var items = [
                MenuItem(title: tr("▶ Lire"), action: { [unowned self] in
                    pop()
                    Task { do { playAndShow(try await dPlaylistTracks(c, p), at: 0) } catch { show(error.localizedDescription) } }
                }),
            ]
            if let fav = favoriteAction(Favorite(connectionID: c.id, target: .playlist(p))) { items.append(fav) }
            if let keep = offlineGroupAction(c, id: p.id, kind: .playlist, title: p.name, subtitle: c.name, cover: p.cover,
                                             tracks: { [unowned self] in try await dPlaylistTracks(c, p) }) { items.append(keep) }
            if let open = openInAppItem(p.id, "playlist") { items.append(open) }
            if p.canDelete {
                items.append(MenuItem(title: tr("Supprimer la playlist"), subtitle: tr("confirmation demandée"),
                                      action: { [unowned self] in popKeeping(); confirmDeletePlaylist(c, p) }))
            }
            items.append(MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }))
            return items
        }
    }

    /// Menu « Favoris » de l'accueil : raccourcis vers des albums et des playlists, toutes connexions.
    /// Vérifie les favoris auprès de leurs serveurs (au plus toutes les 10 min, sauf « force ») : un album ou une playlist
    /// retrouvé sous un autre identifiant (fichiers déplacés sur le NAS) est mis à jour ; un élément qui n'existe plus est
    /// retiré. Sans réponse du serveur, rien n'est touché ; avec un filtre de bibliothèque (Synology « Espace perso »),
    /// un favori absent de la vue filtrée est gardé.
    func checkFavorites(force: Bool = false) {
        guard !favorites.isEmpty, network.online else { return }
        if !force, let t = favoritesCheckedAt, Date().timeIntervalSince(t) < 600 { return }
        favoritesCheckedAt = Date()
        Task { [weak self] in
            guard let self else { return }
            var updated = 0
            var removed: [String] = []
            var removedIDs = Set<UUID>()
            for c in connections where c.connected {
                let favs = favorites.filter { $0.connectionID == c.id }
                guard !favs.isEmpty else { continue }
                let wantsAlbums = favs.contains { if case .album = $0.target { true } else { false } }
                let wantsPlaylists = favs.contains { if case .playlist = $0.target { true } else { false } }
                // Listes relues sur le serveur (pas le cache) ; nil = pas de réponse : on ne touche à rien.
                let albums = wantsAlbums ? try? await call(c) { try await $0.albums(artist: nil, genre: nil) } : nil
                let playlists = wantsPlaylists ? try? await call(c) { try await $0.playlists() } : nil
                let filtered = c.config.library != nil
                for f in favs {
                    guard let i = favorites.firstIndex(where: { $0.id == f.id }) else { continue }
                    switch f.target {
                    case .album(let a):
                        guard let list = albums, !list.contains(where: { $0.id == a.id }) else { continue }
                        if let n = list.first(where: { $0.title.lowercased() == a.title.lowercased() && $0.artist.lowercased() == a.artist.lowercased() }) {
                            favorites[i].target = .album(n); updated += 1
                        } else if !filtered { removed.append(f.title); removedIDs.insert(f.id) }
                    case .playlist(let p):
                        guard let list = playlists, !list.contains(where: { $0.id == p.id }) else { continue }
                        if let n = list.first(where: { $0.name.lowercased() == p.name.lowercased() }) {
                            favorites[i].target = .playlist(n); updated += 1
                        } else if !filtered { removed.append(f.title); removedIDs.insert(f.id) }
                    }
                }
            }
            guard updated > 0 || !removed.isEmpty else { return }
            favorites.removeAll { removedIDs.contains($0.id) }
            FavoriteStore.save(favorites)
            refreshAll()
            if !removed.isEmpty {
                show(removed.count == 1 ? tr("Favori retiré : « {0} » n'est plus disponible", removed[0]) : tr("{0} favoris retirés : plus disponibles", removed.count))
            }
            if favorites.isEmpty, stack.contains(where: { $0.title == tr("Favoris") }) { popToRoot() }
        }
    }

    func favoritesScreen() -> Screen {
        checkFavorites()
        return Screen(tr("Favoris")) { [unowned self] in
            // Anciens favoris Spotify (avant la mise en conformité) : retirés.
            if favorites.contains(where: { connection($0.connectionID)?.kind == .spotify }) {
                favorites.removeAll { connection($0.connectionID)?.kind == .spotify }
                FavoriteStore.save(favorites)
            }
            if favorites.isEmpty {
                return [MenuItem(title: tr("Aucun favori"), subtitle: tr("appui long sur un album ou une playlist : ★ Ajouter aux favoris"))]
            }
            return favorites.compactMap { f in
                guard let c = connection(f.connectionID) else { return nil }
                let kind: String
                switch f.target { case .album(let a): kind = tr("Album · {0}", a.artist); case .playlist: kind = tr("Playlist") }
                let m: @MainActor () -> [RowMark] = { [unowned self] in
                    switch f.target {
                    case .album(let a): marks(c, album: a).filter { $0 != .favorite }
                    case .playlist(let p): marks(c, playlist: p).filter { $0 != .favorite }
                    }
                }
                return MenuItem(title: f.title, subtitle: kind + " · " + c.name, marks: m, chevron: true, cover: f.cover,
                                action: { [unowned self] in
                                    requireLogin(c) { [unowned self] in
                                        switch f.target {
                                        case .album(let a): push(albumScreen(c, a))
                                        case .playlist(let p): push(playlistScreen(c, p))
                                        }
                                    }
                                },
                                longAction: { [unowned self] in
                                    push(Screen(f.title) { [unowned self] in
                                        [favoriteAction(f), MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() })].compactMap { $0 }
                                    })
                                })
            }
        }
    }
}
#endif
