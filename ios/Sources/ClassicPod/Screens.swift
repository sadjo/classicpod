#if os(iOS)
import ClassicPodCore
import SwiftUI

// Écrans de l'app (maquettes/app-classicpod.html) : les mêmes pour toutes les connexions.

extension AppModel {

    // MARK: - Accueil

    func homeScreen() -> Screen {
        Screen("ClassicPod") { [unowned self] in
            var items: [MenuItem] = []
            // Favoris en premier, seulement s'il y en a.
            if !favorites.isEmpty {
                items.append(MenuItem(title: "Favoris", detail: "\(favorites.count)", chevron: true, icon: .star,
                                      action: { [unowned self] in push(favoritesScreen()) }))
            }
            if let o = offlineHomeItem() { items.append(o) }
            if connections.isEmpty {
                items.append(MenuItem(title: "Ajouter une connexion", subtitle: "Synology Audio Station…", chevron: true,
                                      action: { [unowned self] in sheet = .addConnection }))
            }
            if !network.online {
                items.append(MenuItem(title: "⚠ Hors ligne", subtitle: "pas de réseau : listes déjà vues seulement"))
            }
            for c in connections where !c.connected {
                items.append(MenuItem(title: "⚠ \(c.name)", subtitle: "connexion requise · appui court",
                                      action: { [unowned self] in sheet = .login(c.id) }))
            }
            items += connections.map { c in
                MenuItem(title: c.name, subtitle: healthLine(c) ?? c.kind.label, detail: c.connected ? c.health.symbol : nil, chevron: true,
                         icon: .source(c.kind),
                         action: { [unowned self] in
                             switch c.health {
                             case .unreachable, .slow: push(connectionProblemScreen(c))
                             default: requireLogin(c) { [unowned self] in push(sourceScreen(c)) }
                             }
                         },
                         prefetch: { [unowned self] in if c.connected { _ = try await dPlaylists(c) } })
            }
            items += [
                MenuItem(title: "En cours", subtitle: player.queue.isEmpty ? nil : "\(player.queue.count) titre(s) · maintenir : vider",
                         chevron: true, icon: .nowPlaying, action: { [unowned self] in push(nowPlayingScreen()) },
                         longAction: { [unowned self] in
                             guard !player.queue.isEmpty else { return }
                             player.clear(); top.refresh(); show("Liste de lecture vidée")
                         }),
                MenuItem(title: "Lecture aléatoire", subtitle: connections.contains { $0.connected } ? nil : "aucune connexion", icon: .shuffle,
                         action: { [unowned self] in shuffleAll() }),
                MenuItem(title: "Réglages", chevron: true, icon: .gear, action: { [unowned self] in push(settingsScreen()) }),
            ]
            return items
        }
    }

    /// Sous-titre d'une connexion en difficulté (accueil).
    func healthLine(_ c: Connection) -> String? {
        switch c.health {
        case .unreachable(let m): return "injoignable" + (m.isEmpty ? "" : " · " + m)
        case .slow: return "lent · \(c.responseMs.map { "\($0) ms" } ?? "")"
        default: return nil
        }
    }

    func nowPlayingScreen() -> Screen { Screen("En cours", kind: .nowPlaying) }

    func playAndShow(_ tracks: [Track], at i: Int) {
        guard !tracks.isEmpty else { return }
        player.play(tracks, at: i)
        push(nowPlayingScreen())
    }

    /// Tous les morceaux des connexions ouvertes, mélangés.
    func shuffleAll() {
        // Spotify exclu : ses titres ne sont jamais mêlés à ceux d'autres services (règles de Spotify).
        let open = connections.filter { $0.connected && $0.kind != .spotify }
        guard !open.isEmpty else { show("Aucune connexion ouverte"); return }
        show("Lecture aléatoire…")
        Task {
            var all: [Track] = []
            for c in open { all += (try? await dTracks(c)) ?? [] }
            if all.isEmpty { show("Aucun morceau") } else { playAndShow(all.shuffled(), at: 0) }
        }
    }

    /// Écran rattaché à une connexion (reconnexion si la session est refusée).
    func sourceScreen(_ title: String, _ c: Connection, loader: @escaping @MainActor () async throws -> [MenuItem]) -> Screen {
        let s = Screen(title, loader: loader)
        s.sourceID = c.id
        return s
    }

    // MARK: - Menu d'une connexion

    func sourceScreen(_ c: Connection) -> Screen {
        let s = Screen(c.name) { [unowned self] in
            var items = [
                MenuItem(title: "Artistes", chevron: true, action: { [unowned self] in push(artistsScreen(c)) },
                         prefetch: { [unowned self] in _ = try await dArtists(c) }),
                MenuItem(title: "Albums", chevron: true, action: { [unowned self] in push(albumsScreen(c, title: "Albums")) },
                         prefetch: { [unowned self] in _ = try await dAlbums(c) }),
                MenuItem(title: "Morceaux", subtitle: c.kind == .deezer ? "Coups de cœur" : nil, chevron: true,
                         action: { [unowned self] in push(allTracksScreen(c)) },
                         prefetch: { [unowned self] in _ = try await dTracks(c) }),
            ]
            if c.source.hasGenres {
                items.append(MenuItem(title: "Genres", chevron: true, action: { [unowned self] in push(genresScreen(c)) },
                                      prefetch: { [unowned self] in _ = try await dGenres(c) }))
            }
            items += [
                MenuItem(title: "Playlists", chevron: true, action: { [unowned self] in push(playlistsScreen(c)) },
                         prefetch: { [unowned self] in _ = try await dPlaylists(c) }),
            ]
            // Spotify : pas de recherche pour l'instant (quota de requêtes du niveau Personal vite épuisé).
            if c.kind != .spotify {
                items.append(MenuItem(title: "Rechercher", chevron: true, action: { [unowned self] in sheet = .search(c.id) }))
            }
            items += extraSourceItems(c)
            return items
        }
        s.sourceID = c.id
        s.isSourceRoot = true
        return s
    }

    func artistsScreen(_ c: Connection) -> Screen {
        sourceScreen("Artistes", c) { [unowned self] in
            let artists = try await dArtists(c)
            if c.kind == .audioStation { warm { [unowned self] in _ = try await dAlbums(c) } }  // images de repli des artistes
            let items = artists.map { a in
                MenuItem(title: a.displayName, chevron: true, cover: a.cover,
                         action: { [unowned self] in push(artistScreen(c, a)) },
                         prefetch: { [unowned self] in _ = try await dAlbums(c, artist: a) },
                         longAction: artistLongAction(c, a))
            }
            covers.prefetch(items.compactMap(\.cover))
            return [carouselEntry("Artistes", items)] + items
        }
    }

    /// Artiste : Albums, Morceaux (Deezer : titres les plus écoutés).
    func artistScreen(_ c: Connection, _ a: ArtistItem) -> Screen {
        let s = Screen(a.displayName) { [unowned self] in
            var items = [
                MenuItem(title: "Albums", chevron: true, action: { [unowned self] in push(albumsScreen(c, title: a.displayName, artist: a)) },
                         prefetch: { [unowned self] in _ = try await dAlbums(c, artist: a) }),
            ]
            // Spotify : les titres d'un artiste passent par la recherche, retirée pour l'instant (quota).
            if c.kind != .spotify {
                items.append(MenuItem(title: "Morceaux", subtitle: c.kind == .deezer ? "les plus écoutés" : nil, chevron: true,
                                      action: { [unowned self] in push(artistTracksScreen(c, a)) },
                                      prefetch: { [unowned self] in _ = try await dTracks(c, artist: a) }))
            }
            return items
        }
        s.sourceID = c.id
        return s
    }

    func artistTracksScreen(_ c: Connection, _ a: ArtistItem) -> Screen {
        sourceScreen("Morceaux · \(a.displayName)", c) { [unowned self] in
            let tracks = try await dTracks(c, artist: a)
            return [
                MenuItem(title: "▶ Tout lire", detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks, at: 0) }),
                MenuItem(title: "⤮ Aléatoire", action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) }),
            ] + trackItems(tracks)
        }
    }

    /// Ligne « Carrousel » en tête d'une liste d'artistes ou d'albums.
    func carouselEntry(_ title: String, _ items: [MenuItem]) -> MenuItem {
        MenuItem(title: "Carrousel", chevron: true, icon: .carousel, action: { [unowned self] in
                     let s = Screen(title, kind: .carousel)
                     s.sourceID = top.sourceID      // même connexion que la liste (règles de Spotify, logo)
                     s.items = items
                     push(s)
                 })
    }

    func albumsScreen(_ c: Connection, title: String, artist: ArtistItem? = nil, genre: GenreItem? = nil) -> Screen {
        sourceScreen(title, c) { [unowned self] in
            let albums = try await dAlbums(c, artist: artist, genre: genre)
            var items: [MenuItem] = []
            if genre != nil {
                items.append(MenuItem(title: "▶ Tous les morceaux",
                                      action: { [unowned self] in
                    Task {
                        do { playAndShow(try await dTracks(c, artist: artist, genre: genre), at: 0) }
                        catch { show(error.localizedDescription) }
                    }
                }))
            }
            let albumItems = albums.map { al in
                MenuItem(title: al.displayTitle,
                         subtitle: [al.artist, al.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                         marks: { [unowned self] in marks(c, album: al) }, chevron: true, cover: al.cover,
                         action: { [unowned self] in push(albumScreen(c, al)) },
                         prefetch: { [unowned self] in _ = try await dAlbumTracks(c, al) },
                         longAction: { [unowned self] in push(albumActionsScreen(c, al)) })
            }
            covers.prefetch(albumItems.compactMap(\.cover))
            if albumItems.count > 1 { items.append(carouselEntry(title, albumItems)) }
            return items + albumItems
        }
    }

    /// Album : Tout lire, Aléatoire, puis les titres numérotés (disque-piste si plusieurs disques) avec leur durée.
    func albumScreen(_ c: Connection, _ album: AlbumItem) -> Screen {
        sourceScreen(album.displayTitle, c) { [unowned self] in
            let tracks = try await dAlbumTracks(c, album)
            let multiDisc = Set(tracks.map(\.disc)).count > 1
            return [
                MenuItem(title: "▶ Tout lire", detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks, at: 0) }),
                MenuItem(title: "⤮ Aléatoire", action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) }),
            ] + tracks.enumerated().map { i, t in
                let n = t.track > 0 ? (multiDisc ? "\(t.disc)-\(t.track)" : "\(t.track)") : "\(i + 1)"
                return MenuItem(title: "\(n). \(t.displayTitle)",
                                subtitle: t.artist != album.artist && !t.artist.isEmpty ? t.artist : nil,
                                detail: formatDuration(Double(t.duration)), badge: offlineBadge(t), marks: { [unowned self] in marks(t) },
                                action: { [unowned self] in playAndShow(tracks, at: i) },
                                longAction: { [unowned self] in push(trackActionsScreen(t)) })
            }
        }
    }

    func allTracksScreen(_ c: Connection) -> Screen {
        sourceScreen(c.kind == .deezer ? "Coups de cœur" : "Morceaux", c) { [unowned self] in
            let tracks = try await dTracks(c)
            return [MenuItem(title: "⤮ Aléatoire", detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) })]
                + trackItems(tracks)
        }
    }

    func trackItems(_ tracks: [Track]) -> [MenuItem] {
        tracks.enumerated().map { i, t in
            MenuItem(title: t.displayTitle, subtitle: t.artist, badge: offlineBadge(t), marks: { [unowned self] in marks(t) },
                     action: { [unowned self] in playAndShow(tracks, at: i) },
                     longAction: { [unowned self] in push(trackActionsScreen(t)) })
        }
    }

    func genresScreen(_ c: Connection) -> Screen {
        sourceScreen("Genres", c) { [unowned self] in
            try await dGenres(c).map { g in
                MenuItem(title: g.displayName, chevron: true,
                         action: { [unowned self] in push(albumsScreen(c, title: g.displayName, genre: g)) },
                         prefetch: { [unowned self] in _ = try await dAlbums(c, genre: g) })
            }
        }
    }

    func searchResultsScreen(_ c: Connection, _ keyword: String) -> Screen {
        sourceScreen("« \(keyword) »", c) { [unowned self] in
            let r = try await call(c) { try await $0.search(keyword) }
            var items: [MenuItem] = []
            items += r.artists.map { a in MenuItem(title: a.displayName, badge: "ARTISTE", chevron: true,
                action: { [unowned self] in push(artistScreen(c, a)) }) }
            items += r.albums.map { al in MenuItem(title: al.displayTitle, subtitle: al.artist, badge: "ALBUM", marks: { [unowned self] in marks(c, album: al) }, chevron: true,
                action: { [unowned self] in push(albumScreen(c, al)) },
                longAction: { [unowned self] in push(albumActionsScreen(c, al)) }) }
            items += trackItems(r.tracks)
            return items.isEmpty ? [MenuItem(title: "Aucun résultat")] : items
        }
    }

    /// Actions sur un titre (appui long).
    func trackActionsScreen(_ t: Track) -> Screen {
        Screen(t.displayTitle) { [unowned self] in
            var items = [MenuItem(title: "Lire maintenant", action: { [unowned self] in pop(); playAndShow([t], at: 0) })]
            if let c = connection(t.id.source), c.source.canRate {
                let r = t.rating ?? 0
                items.append(MenuItem(title: "Note", detail: String(repeating: "★", count: r) + String(repeating: "☆", count: 5 - r),
                                      chevron: true, action: { [unowned self] in push(ratingScreen(c, t)) }))
            }
            if let keep = offlineTrackAction(t) { items.append(keep) }
            if let open = openInAppItem(t.id, "track") { items.append(open) }
            items.append(MenuItem(title: "Annuler", action: { [unowned self] in pop() }))
            return items
        }
    }

    func ratingScreen(_ c: Connection, _ t: Track) -> Screen {
        Screen("Note", selection: t.rating ?? 0) { [unowned self] in
            (0...5).map { n in
                MenuItem(title: n == 0 ? "Aucune" : String(repeating: "★", count: n), action: { [unowned self] in
                    Task {
                        do { try await call(c) { try await $0.setRating(t, n) }; show("Note enregistrée") }
                        catch { show(error.localizedDescription) }
                    }
                    pop(); pop()
                })
            }
        }
    }

    // MARK: - Playlists

    func playlistsScreen(_ c: Connection) -> Screen {
        sourceScreen("Playlists", c) { [unowned self] in
            try await dPlaylists(c).map { p in
                MenuItem(title: p.name, badge: p.badge, marks: { [unowned self] in marks(c, playlist: p) }, chevron: true,
                         action: { [unowned self] in push(playlistScreen(c, p)) },
                         prefetch: { [unowned self] in _ = try await dPlaylistTracks(c, p) },
                         longAction: { [unowned self] in push(playlistActionsScreen(c, p)) })
            }
        }
    }

    /// Suppression d'une playlist (appui long sur le bouton central), à confirmer : « Annuler » est sélectionné.
    func confirmDeletePlaylist(_ c: Connection, _ p: PlaylistItem) {
        let s = Screen("Supprimer ?")
        s.build = { [unowned self] in [
            MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
            MenuItem(title: "Supprimer « \(p.name) »", subtitle: "les morceaux restent sur le serveur",
                     action: { [unowned self] in Task { await deletePlaylist(c, p) } }),
        ] }
        s.refresh()
        push(s)
    }

    private func deletePlaylist(_ c: Connection, _ p: PlaylistItem) async {
        do {
            try await call(c) { try await $0.deletePlaylist(p) }
            settings.playlistOrders[p.id.key] = nil
            Haptics.click()
            show("« \(p.name) » supprimée")
            popKeeping()
            if top.loader != nil { reload(top) }
        } catch {
            show(error.localizedDescription)
        }
    }

    /// Playlist : Tout lire, Aléatoire, ⇅ Ordre (gardé pour cette playlist), puis les titres numérotés.
    func playlistScreen(_ c: Connection, _ p: PlaylistItem) -> Screen {
        let deezer = c.kind == .deezer
        let key = p.id.key
        var loaded: [Track] = []
        let screen = Screen(p.name)
        screen.sourceID = c.id
        screen.loader = { [unowned self, unowned screen] in
            loaded = try await dPlaylistTracks(c, p)
            screen.build = { [unowned self, unowned screen] in
                let order = settings.order(for: key, deezer: deezer)
                let numbered = Array(loaded.enumerated())
                let shown = order == .recents ? Array(numbered.reversed()) : numbered
                let tracks = shown.map(\.element)
                return [
                    MenuItem(title: "▶ Tout lire", detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks, at: 0) }),
                    MenuItem(title: "⤮ Aléatoire", action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) }),
                    MenuItem(title: "⇅ Ordre", subtitle: settings.playlistOrders[key] == nil ? "ordre par défaut (Réglages)" : "choisi pour cette playlist",
                             detail: order.label, action: { [unowned self] in
                                 settings.setOrder(order.toggled, for: key, deezer: deezer)
                                 screen.refresh()
                                 show(order.toggled == .recents ? "Récents d'abord — gardé pour la prochaine fois" : "Ordre de la playlist — gardé pour la prochaine fois")
                             }),
                ] + shown.enumerated().map { i, e in
                    MenuItem(title: "\(e.offset + 1). \(e.element.displayTitle)", subtitle: e.element.artist,
                             detail: formatDuration(Double(e.element.duration)), badge: offlineBadge(e.element), marks: { [unowned self] in marks(e.element) },
                             action: { [unowned self] in playAndShow(tracks, at: i) },
                             longAction: { [unowned self] in push(trackActionsScreen(e.element)) })
                }
            }
            return screen.build!()
        }
        return screen
    }

    // MARK: - Réglages

    func settingsScreen() -> Screen {
        Screen("Réglages") { [unowned self] in [
            MenuItem(title: "Connexions", subtitle: "ajouter, modifier, ordre de l'accueil", detail: "\(connections.count)",
                     chevron: true, action: { [unowned self] in push(connectionsScreen()) }),
            MenuItem(title: "Qualité", subtitle: "lecture Wi-Fi et 4G / 5G", chevron: true, action: { [unowned self] in push(qualityScreen()) }),
            MenuItem(title: "Apparence", subtitle: "écran, couleurs, vibrations, playlists", chevron: true, action: { [unowned self] in push(lookScreen()) }),
            MenuItem(title: "Aide", subtitle: "molette, connexions, écoute, hors ligne…", chevron: true,
                     action: { [unowned self] in push(helpScreen()) }),
            MenuItem(title: "À propos", subtitle: "version, mentions légales, confidentialité",
                     detail: "v" + appVersion, chevron: true, action: { [unowned self] in push(aboutScreen()) }),
        ] }
    }

    var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    /// À propos : version, éditeur, site, confidentialité et mentions légales (marques des services).
    func aboutScreen() -> Screen {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let site = "https://sadjo.github.io/classicpod/"
        func open(_ s: String) -> (@MainActor () -> Void) { { if let u = URL(string: s) { UIApplication.shared.open(u) } } }
        return Screen("À propos") { [unowned self] in
            var items = [
                MenuItem(title: "ClassicPod", subtitle: "lecteur de musique à molette", detail: "v\(appVersion) (\(build))"),
                MenuItem(title: "© 2026 sadjo", subtitle: "tous droits réservés"),
                MenuItem(title: "Site et documentation", subtitle: shortURL(site), chevron: true, action: open(site)),
                MenuItem(title: "Confidentialité", subtitle: "aucune donnée collectée par l'éditeur", chevron: true,
                         action: open(site + "confidentialite.html")),
                MenuItem(title: "Mentions légales", subtitle: "marques et services tiers", chevron: true,
                         action: { [unowned self] in push(legalScreen()) }),
            ]
            return items
        }
    }

    /// Mentions légales : éditeur, licence, indépendance vis-à-vis des services et marques citées.
    func legalScreen() -> Screen {
        Screen("Mentions légales") {
            var items = [
                MenuItem(title: "Éditeur", subtitle: "sadjo — © 2026, tous droits réservés"),
                MenuItem(title: "App indépendante", subtitle: "non affiliée aux services ci-dessous, ni approuvée par eux"),
                MenuItem(title: "Spotify", subtitle: "Spotify® est une marque de Spotify AB ; compte Premium requis"),
                MenuItem(title: "Synology", subtitle: "Synology® et Audio Station sont des marques de Synology Inc."),
                MenuItem(title: "Subsonic, Navidrome", subtitle: "marques de leurs auteurs respectifs"),
                MenuItem(title: "Jellyfin, Emby", subtitle: "marques de leurs auteurs respectifs"),
                MenuItem(title: "Apple, iPhone", subtitle: "marques d'Apple Inc., déposées aux États-Unis et ailleurs"),
            ]
            items.append(MenuItem(title: "Vos données", subtitle: "restent sur l'iPhone (trousseau) et vos serveurs"))
            return items
        }
    }

    func shortURL(_ s: String) -> String { s.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "") }

    func connectionsScreen() -> Screen {
        Screen("Connexions") { [unowned self] in
            connections.map { c in
                MenuItem(title: c.name, subtitle: c.kind.label, detail: c.connected ? "✓" : "⚠", chevron: true,
                         action: { [unowned self] in push(connectionScreen(c)) })
            } + (connections.count > 1 ? [MenuItem(title: "Ordre de l'accueil", subtitle: "déplacer les connexions", chevron: true, icon: .move,
                                                   action: { [unowned self] in push(connectionOrderScreen()) })] : [])
              + [MenuItem(title: "+ Ajouter une connexion", chevron: true, action: { [unowned self] in sheet = .addConnection })]
        }
    }

    /// Réglages d'une connexion propres à l'édition (aucun dans l'édition App Store).
    func extraConnectionSettings(_ c: Connection) -> [MenuItem] {
        return []
    }

    /// Dernières lignes du menu d'une connexion, propres à l'édition (aucune dans l'édition App Store).
    func extraSourceItems(_ c: Connection) -> [MenuItem] {
        return []
    }

    /// Appui long sur un artiste : actions propres à l'édition (aucune dans l'édition App Store).
    func artistLongAction(_ c: Connection, _ a: ArtistItem) -> (@MainActor () -> Void)? {
        // Spotify : lien vers l'artiste dans Spotify (règles de la marque).
        if c.kind == .spotify, let link = spotifyLinkItem("artist", a.id.raw) {
            return { [unowned self] in
                push(Screen(a.displayName) { [unowned self] in [link, MenuItem(title: "Annuler", action: { [unowned self] in pop() })] })
            }
        }
        return nil
    }

    /// Ordre des connexions (accueil) : appui central sur une connexion pour la prendre, molette pour la déplacer,
    /// appui central pour la poser. L'ordre est enregistré à chaque pose (et au retour par MENU).
    func connectionOrderScreen() -> Screen {
        var picked: String?
        let s = Screen("Ordre de l'accueil")
        s.build = { [unowned self, unowned s] in
            connections.map { c in
                let moving = picked == c.id
                return MenuItem(title: c.name,
                                subtitle: moving ? "molette : déplacer · appui central : poser" : c.kind.label + " · glisser pour déplacer",
                                icon: moving ? .move : .source(c.kind),
                                action: { [unowned self, unowned s] in
                                    if picked == nil { picked = c.id; Haptics.click() }
                                    else { picked = nil; saveConnections(); Haptics.click(); show("Ordre enregistré") }
                                    s.refresh()
                                })
            }
        }
        s.onSelectionChange = { [unowned self, unowned s] i in
            guard let id = picked, let from = connections.firstIndex(where: { $0.id == id }) else { return }
            let to = min(max(i, 0), connections.count - 1)
            guard from != to else { return }
            connections.insert(connections.remove(at: from), at: to)
            s.refresh()
        }
        s.onCancel = { [unowned self] in if picked != nil { picked = nil; saveConnections() } }
        // Au doigt : glisser une connexion à sa nouvelle place.
        s.onMove = { [unowned self, unowned s] from, to in
            guard connections.indices.contains(from), connections.indices.contains(to) else { return }
            connections.insert(connections.remove(at: from), at: to)
            picked = nil
            saveConnections()
            s.refresh()
            show("Ordre enregistré")
        }
        s.refresh()
        return s
    }

    /// Fiche d'une connexion : nom, adresse, compte, connexion, ordre, suppression.
    func connectionScreen(_ c: Connection) -> Screen {
        Screen(c.name) { [unowned self] in
            var items = [
                MenuItem(title: "Type", detail: c.kind.label),
                MenuItem(title: "Nom", subtitle: "appui court : renommer", detail: c.name, action: { [unowned self] in sheet = .rename(c.id) }),
            ]
            if !c.config.url.isEmpty {
                items.append(MenuItem(title: "Adresse", subtitle: "appui court : modifier", detail: shortURL(c.config.url),
                                      action: { [unowned self] in sheet = .address(c.id) }))
            }
            items.append(MenuItem(title: "Compte", detail: c.connected ? c.config.account : "Se connecter ›",
                                  action: { [unowned self] in if !c.connected { sheet = .login(c.id) } }))
            if c.kind == .audioStation {
                let perso = c.config.library == "personal"
                items.append(MenuItem(title: "Bibliothèques affichées", subtitle: "appui court : changer",
                                      detail: perso ? "Espace perso" : "Perso et partagé",
                                      action: { [unowned self] in setPersonalOnly(c, !perso) }))
                items.append(MenuItem(title: "Double authentification",
                                      subtitle: Keychain.get(c.secretKey("did")) != nil ? "iPhone reconnu (jeton DSM)" : "code demandé à la connexion"))
            }
            items += extraConnectionSettings(c)
            items.append(MenuItem(title: "Diagnostic", subtitle: healthLine(c) ?? "réponse, identifiants, essai de lecture, erreurs",
                                  detail: c.health.symbol, chevron: true, action: { [unowned self] in push(diagnosticScreen(c)) }))
            if c.connected {
                items.append(MenuItem(title: "Se déconnecter", subtitle: "session et jeton oubliés sur cet iPhone",
                                      action: { [unowned self] in logout(c) }))
            }
            items.append(MenuItem(title: "Monter dans l'accueil", action: { [unowned self] in moveConnectionUp(c) }))
            items.append(MenuItem(title: "Supprimer la connexion", subtitle: "identifiants et cache effacés de l'iPhone",
                                  action: { [unowned self] in
                let s = Screen("Supprimer ?") { [unowned self] in [
                    MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
                    MenuItem(title: "Supprimer « \(c.name) »", action: { [unowned self] in
                        removeConnection(c); popKeeping(); popKeeping()
                    }),
                ] }
                push(s)
            }))
            return items
        }
    }

    func qualityScreen() -> Screen {
        Screen("Qualité") { [unowned self] in [
            MenuItem(title: "Lecture en Wi-Fi", detail: settings.wifiQuality.label, action: { [unowned self] in
                settings.wifiQuality = cycle(settings.wifiQuality); top.refresh() }),
            MenuItem(title: "Lecture en 4G / 5G", detail: settings.cellularQuality.label, action: { [unowned self] in
                settings.cellularQuality = cycle(settings.cellularQuality); top.refresh() }),
            MenuItem(title: "Titres gardés sur l'iPhone", subtitle: "qualité des prochains téléchargements",
                     detail: settings.offlineQuality.label, action: { [unowned self] in
                settings.offlineQuality = cycle(settings.offlineQuality); top.refresh() }),
            MenuItem(title: "Télécharger en 4G / 5G", subtitle: "sinon, en attente du Wi-Fi",
                     detail: settings.offlineCellular ? "Oui" : "Non", action: { [unowned self] in
                settings.offlineCellular.toggle(); top.refresh(); offline.resume() }),
        ] }
    }

    private func cycle(_ q: StreamQuality) -> StreamQuality {
        let all = StreamQuality.allCases
        return all[(all.firstIndex(of: q)! + 1) % all.count]
    }

    func lookScreen() -> Screen {
        Screen("Apparence") { [unowned self] in [
            MenuItem(title: "Style d'écran", detail: settings.style.label, action: { [unowned self] in
                settings.style = settings.style == .classique ? .moderne : .classique; top.refresh() }),
            MenuItem(title: "Écran", detail: settings.theme.label, action: { [unowned self] in
                let all = ScreenTheme.allCases; settings.theme = all[(all.firstIndex(of: settings.theme)! + 1) % all.count]; top.refresh() }),
            MenuItem(title: "Couleur du corps", detail: Palette.bodies[safe: settings.body]?.name, chevron: true,
                     action: { [unowned self] in push(colorScreen("Corps", names: Palette.bodies.map(\.name),
                         colors: Palette.bodies.map { Color(hex: $0.top) }, key: \.body)) }),
            MenuItem(title: "Couleur de la molette", detail: Palette.wheels[safe: settings.wheel]?.name, chevron: true,
                     action: { [unowned self] in push(colorScreen("Molette", names: Palette.wheels.map(\.name),
                         colors: Palette.wheels.map { Color(hex: $0.fill) }, key: \.wheel)) }),
            MenuItem(title: "Couleur de sélection", subtitle: "menu actif, barres de lecture", detail: Palette.accents[safe: settings.accent]?.name, chevron: true,
                     action: { [unowned self] in push(colorScreen("Sélection", names: Palette.accents.map(\.name),
                         colors: Palette.accents.map { Color(hex: $0.hex ?? "#3d86d8") }, key: \.accent)) }),
            MenuItem(title: "Taille du texte", subtitle: "écran : listes, titres, En cours", detail: settings.textSize.label,
                     action: { [unowned self] in settings.textSize = settings.textSize.next; top.refresh() }),
            MenuItem(title: "Carrousel", subtitle: "albums et artistes : diapositive, 3D, fondu, grille", detail: settings.carouselStyle.label,
                     action: { [unowned self] in settings.carouselStyle = settings.carouselStyle.next; top.refresh() }),
        ] + artistPhotosItems() + [
            MenuItem(title: "Mode immersif", subtitle: "plein écran, sans barre d'état", detail: settings.immersive ? "Oui" : "Non",
                     action: { [unowned self] in settings.immersive.toggle(); top.refresh() }),
            MenuItem(title: "Sensibilité de la molette", subtitle: "lente 12 crans/tour · normale 16 · rapide 24",
                     detail: settings.wheelSensitivity.label,
                     action: { [unowned self] in settings.wheelSensitivity = settings.wheelSensitivity.next; top.refresh() }),
            MenuItem(title: "Vibrations", subtitle: "intensité : crans de la molette, boutons", detail: settings.hapticLevel.label,
                     action: { [unowned self] in
                         settings.hapticLevel = settings.hapticLevel.next
                         settings.haptics = settings.hapticLevel != .non
                         top.refresh()
                         Haptics.click()   // essai au nouveau niveau
                     }),
            MenuItem(title: "Playlists", subtitle: "ordre par défaut", chevron: true, action: { [unowned self] in push(playlistPrefsScreen()) }),
        ] }
    }

    func playlistPrefsScreen() -> Screen {
        Screen("Playlists") { [unowned self] in
            var items = [
                MenuItem(title: "Ordre des playlists", subtitle: "par défaut, à l'ouverture", detail: settings.defaultOrder.label,
                         action: { [unowned self] in settings.defaultOrder = settings.defaultOrder.toggled; top.refresh() }),
            ]
            items.append(MenuItem(title: "Ordres choisis par playlist", subtitle: "appui court : tout revenir au défaut",
                                  detail: "\(settings.playlistOrders.count)",
                                  action: { [unowned self] in settings.playlistOrders = [:]; top.refresh(); show("Toutes les playlists reprennent l'ordre par défaut") }))
            return items
        }
    }

    /// Choix d'une couleur : la molette fait défiler avec aperçu en direct ; centre = garder, MENU = annuler.
    func colorScreen(_ title: String, names: [String], colors: [Color], key: WritableKeyPath<AppSettings, Int>) -> Screen {
        let saved = settings[keyPath: key]
        let s = Screen(title, selection: saved) {
            names.enumerated().map { i, n in
                MenuItem(title: n, detail: i == saved ? "✓" : nil, swatch: colors[i], action: { [unowned self] in
                    settings[keyPath: key] = i
                    popKeeping()
                    show("\(title) : \(n)")
                })
            }
        }
        s.onSelectionChange = { [unowned self] i in settings[keyPath: key] = i }
        s.onCancel = { [unowned self] in settings[keyPath: key] = saved }
        return s
    }
}
#endif
