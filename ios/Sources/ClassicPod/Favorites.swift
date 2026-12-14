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
    /// « Ouvrir dans l'app Spotify / Deezer » (lien universel, ouvre l'app officielle si installée).
    func openInAppItem(_ id: ItemID, _ type: String) -> MenuItem? {
        if connection(id.source)?.kind == .spotify, let url = URL(string: "https://open.spotify.com/\(type)/\(id.raw)") {
            return MenuItem(title: "↗ Ouvrir dans l'app Spotify", subtitle: "lecture dans l'app officielle",
                            action: { [unowned self] in pop(); UIApplication.shared.open(url) })
        }
        return nil
    }

    func isFavorite(_ key: String) -> Bool { favorites.contains { $0.itemKey == key } }

    func toggleFavorite(_ f: Favorite) {
        if let i = favorites.firstIndex(where: { $0.itemKey == f.itemKey }) {
            favorites.remove(at: i)
            show("« \(f.title) » retiré des favoris")
        } else {
            favorites.append(f)
            show("« \(f.title) » ajouté aux favoris")
        }
        FavoriteStore.save(favorites)
        refreshAll()
        // Dernier favori retiré depuis le menu Favoris : retour à l'accueil (le menu n'existe plus).
        if favorites.isEmpty, stack.contains(where: { $0.title == "Favoris" }) { popToRoot() }
    }

    /// Connexion supprimée : ses favoris aussi.
    func removeFavorites(of connectionID: String) {
        favorites.removeAll { $0.connectionID == connectionID }
        FavoriteStore.save(favorites)
    }

    /// Ligne « ★ Ajouter aux favoris » / « Retirer des favoris » d'un menu d'actions.
    func favoriteAction(_ f: Favorite) -> MenuItem {
        let on = isFavorite(f.itemKey)
        return MenuItem(title: on ? "☆ Retirer des favoris" : "★ Ajouter aux favoris",
                        subtitle: on ? nil : "raccourci dans le menu Favoris de l'accueil",
                        action: { [unowned self] in toggleFavorite(f); pop() })
    }

    /// Appui long sur un album.
    func albumActionsScreen(_ c: Connection, _ a: AlbumItem) -> Screen {
        Screen(a.displayTitle) { [unowned self] in [
            MenuItem(title: "▶ Lire", action: { [unowned self] in
                pop()
                Task { do { playAndShow(try await dAlbumTracks(c, a), at: 0) } catch { show(error.localizedDescription) } }
            }),
            favoriteAction(Favorite(connectionID: c.id, target: .album(a))),
        ] + [offlineGroupAction(c, id: a.id, kind: .album, title: a.displayTitle, subtitle: a.artist, cover: a.cover,
                                tracks: { [unowned self] in try await dAlbumTracks(c, a) }),
             openInAppItem(a.id, "album")].compactMap { $0 } + [
            MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
        ] }
    }

    /// Appui long sur une playlist.
    func playlistActionsScreen(_ c: Connection, _ p: PlaylistItem) -> Screen {
        Screen(p.name) { [unowned self] in
            var items = [
                MenuItem(title: "▶ Lire", action: { [unowned self] in
                    pop()
                    Task { do { playAndShow(try await dPlaylistTracks(c, p), at: 0) } catch { show(error.localizedDescription) } }
                }),
                favoriteAction(Favorite(connectionID: c.id, target: .playlist(p))),
            ]
            if let keep = offlineGroupAction(c, id: p.id, kind: .playlist, title: p.name, subtitle: c.name, cover: p.cover,
                                             tracks: { [unowned self] in try await dPlaylistTracks(c, p) }) { items.append(keep) }
            if let open = openInAppItem(p.id, "playlist") { items.append(open) }
            if p.canDelete {
                items.append(MenuItem(title: "Supprimer la playlist", subtitle: "confirmation demandée",
                                      action: { [unowned self] in popKeeping(); confirmDeletePlaylist(c, p) }))
            }
            items.append(MenuItem(title: "Annuler", action: { [unowned self] in pop() }))
            return items
        }
    }

    /// Menu « Favoris » de l'accueil : raccourcis vers des albums et des playlists, toutes connexions.
    func favoritesScreen() -> Screen {
        Screen("Favoris") { [unowned self] in
            if favorites.isEmpty {
                return [MenuItem(title: "Aucun favori", subtitle: "appui long sur un album ou une playlist : ★ Ajouter aux favoris")]
            }
            return favorites.compactMap { f in
                guard let c = connection(f.connectionID) else { return nil }
                let kind: String
                switch f.target { case .album(let a): kind = "Album · " + a.artist; case .playlist: kind = "Playlist" }
                return MenuItem(title: f.title, subtitle: kind + " · " + c.name, chevron: true, cover: f.cover,
                                action: { [unowned self] in
                                    requireLogin(c) { [unowned self] in
                                        switch f.target {
                                        case .album(let a): push(albumScreen(c, a))
                                        case .playlist(let p): push(playlistScreen(c, p))
                                        }
                                    }
                                },
                                longAction: { [unowned self] in
                                    push(Screen(f.title) { [unowned self] in [
                                        favoriteAction(f),
                                        MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
                                    ] })
                                })
            }
        }
    }
}
#endif
