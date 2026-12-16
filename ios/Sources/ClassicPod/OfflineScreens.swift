#if os(iOS)
import ClassicPodCore
import SwiftUI

// « Sur l'iPhone » : écoute hors ligne. Appui long sur un titre, un album ou une playlist → « Garder sur l'iPhone ».

extension AppModel {

    /// Pastille des titres gardés (listes de titres).
    func offlineBadge(_ t: Track) -> String? {
        // Gardé ou en attente : icônes à droite du titre (marks), mises à jour à l'affichage.
        nil
    }

    /// Ligne d'accueil « Sur l'iPhone » (si des titres sont gardés ou en cours).
    func offlineHomeItem() -> MenuItem? {
        guard !offline.index.isEmpty else { return nil }
        let kept = offline.index.keptTracks.count
        let sub: String
        if let d = offline.downloading {
            sub = "téléchargement \(offline.doneInRun + 1)/\(offline.doneInRun + offline.pendingCount) · \(d.displayTitle)"
        } else if let why = offline.pausedReason, offline.pendingCount > 0 {
            sub = "\(offline.pendingCount) en attente · \(why)"
        } else {
            sub = "\(kept) titre\(kept > 1 ? "s" : "") · \(formatBytes(offline.index.totalSize))"
        }
        return MenuItem(title: "Sur l'iPhone", subtitle: sub, chevron: true, icon: .source(.local),
                        action: { [unowned self] in push(offlineScreen()) })
    }

    func offlineScreen() -> Screen {
        Screen("Sur l'iPhone") { [unowned self] in
            let idx = offline.index
            let tracks = idx.keptTracks
            var items: [MenuItem] = []
            if let d = offline.downloading {
                items.append(MenuItem(title: "↓ \(d.displayTitle)", subtitle: "téléchargement · encore \(offline.pendingCount) titre(s)",
                                      detail: offline.progress > 0 ? "\(Int(offline.progress * 100)) %" : nil))
            } else if offline.pendingCount > 0 {
                let failed = offline.failures.count
                items.append(MenuItem(title: "\(offline.pendingCount) titre(s) en attente",
                                      subtitle: offline.pausedReason ?? (failed > 0 ? "\(failed) en échec · appui court : réessayer" : nil),
                                      action: { [unowned self] in offline.resume(retryFailed: true); top.refresh() }))
            }
            if !offline.failures.isEmpty {
                items.append(MenuItem(title: "Échecs", subtitle: "raison de chaque échec", detail: "\(offline.failures.count)",
                                      chevron: true, action: { [unowned self] in push(offlineFailuresScreen()) }))
            }
            if !tracks.isEmpty {
                items.append(MenuItem(title: "⤮ Aléatoire", detail: "\(tracks.count)",
                                      action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) }))
            }
            let albums = idx.groups.filter { $0.kind == .album }.sorted { $0.title.lowercased() < $1.title.lowercased() }
            let playlists = idx.groups.filter { $0.kind == .playlist }.sorted { $0.title.lowercased() < $1.title.lowercased() }
            if !albums.isEmpty {
                items.append(MenuItem(title: "Albums", detail: "\(albums.count)", chevron: true,
                                      action: { [unowned self] in push(offlineGroupsScreen("Albums", albums)) }))
            }
            if !playlists.isEmpty {
                items.append(MenuItem(title: "Playlists", detail: "\(playlists.count)", chevron: true,
                                      action: { [unowned self] in push(offlineGroupsScreen("Playlists", playlists)) }))
            }
            if !tracks.isEmpty {
                items.append(MenuItem(title: "Morceaux", detail: "\(tracks.count)", chevron: true,
                                      action: { [unowned self] in push(offlineTracksScreen("Morceaux", tracks)) }))
            }
            items.append(MenuItem(title: "Espace utilisé", detail: formatBytes(idx.totalSize)))
            items.append(MenuItem(title: "Tout retirer de l'iPhone", subtitle: "confirmation demandée", action: { [unowned self] in
                push(Screen("Tout retirer ?") { [unowned self] in [
                    MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
                    MenuItem(title: "Retirer les \(idx.entries.count) titres", action: { [unowned self] in
                        offline.removeAll(); popToRoot(); show("Plus aucun titre sur l'iPhone")
                    }),
                ] })
            }))
            return items
        }
    }

    /// Titres en échec, avec la raison donnée par le service (début en sous-titre, texte complet à l'appui).
    func offlineFailuresScreen() -> Screen {
        Screen("Échecs") { [unowned self] in
            let list = offline.failures
            guard !list.isEmpty else { return [MenuItem(title: "Plus aucun échec")] }
            return [MenuItem(title: "Tout réessayer", detail: "\(list.count)", action: { [unowned self] in
                offline.resume(retryFailed: true); pop()
            })] + list.map { f in
                MenuItem(title: f.track.displayTitle, subtitle: f.reason, chevron: true, action: { [unowned self] in
                    // Raison complète (la ligne n'en montre que le début).
                    push(guideScreen("Échec", [GuidePage(symbol: "exclamationmark.triangle", title: f.track.displayTitle,
                                                         lines: [f.track.artist, f.reason].filter { !$0.isEmpty })],
                                     finishLabel: "Retour") { [unowned self] in pop() })
                })
            }
        }
    }

    func offlineGroupsScreen(_ title: String, _ groups: [OfflineIndex.Group]) -> Screen {
        Screen(title) { [unowned self] in
            groups.compactMap { g in
                guard offline.index.group(g.id) != nil else { return nil }       // retiré entre-temps
                let n = offline.index.tracks(of: g).count
                return MenuItem(title: g.title, subtitle: g.subtitle.isEmpty ? nil : g.subtitle,
                                detail: n < g.trackKeys.count ? "\(n)/\(g.trackKeys.count)" : "\(n)", chevron: true, cover: g.cover,
                                action: { [unowned self] in push(offlineTracksScreen(g.title, offline.index.tracks(of: g), group: g)) },
                                longAction: { [unowned self] in push(offlineGroupActions(g)) })
            }
        }
    }

    func offlineTracksScreen(_ title: String, _ tracks: [Track], group: OfflineIndex.Group? = nil) -> Screen {
        Screen(title) { [unowned self] in
            [MenuItem(title: "▶ Tout lire", detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks, at: 0) }),
             MenuItem(title: "⤮ Aléatoire", action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) })]
            + tracks.enumerated().map { i, t in
                MenuItem(title: t.displayTitle, subtitle: t.artist, detail: formatDuration(Double(t.duration)),
                         action: { [unowned self] in playAndShow(tracks, at: i) },
                         longAction: { [unowned self] in push(trackActionsScreen(t)) })
            }
        }
    }

    func offlineGroupActions(_ g: OfflineIndex.Group) -> Screen {
        Screen(g.title) { [unowned self] in [
            MenuItem(title: "▶ Lire", action: { [unowned self] in pop(); playAndShow(offline.index.tracks(of: g), at: 0) }),
            MenuItem(title: "✕ Retirer de l'iPhone", action: { [unowned self] in
                offline.remove(group: g.id); pop(); show("« \(g.title) » retiré de l'iPhone")
            }),
            MenuItem(title: "Annuler", action: { [unowned self] in pop() }),
        ] }
    }

    // MARK: - Actions (appui long)

    /// « Garder sur l'iPhone » / « Retirer de l'iPhone » pour un titre (pas Spotify).
    func offlineTrackAction(_ t: Track) -> MenuItem? {
        guard connection(t.id.source)?.kind != .spotify else { return nil }
        if offline.isWanted(t) {
            return MenuItem(title: "✕ Retirer de l'iPhone", subtitle: offline.isKept(t) ? nil : "téléchargement en attente",
                            action: { [unowned self] in offline.remove(track: t); pop(); show("Titre retiré de l'iPhone") })
        }
        return MenuItem(title: "↓ Garder sur l'iPhone", subtitle: "écoute sans réseau",
                        action: { [unowned self] in keepOnPhone([t]); pop() })
    }

    /// Album ou playlist entier.
    func offlineGroupAction(_ c: Connection, id: ItemID, kind: OfflineIndex.Group.Kind, title: String, subtitle: String,
                            cover: CoverRef?, tracks: @escaping @MainActor () async throws -> [Track]) -> MenuItem? {
        guard c.kind != .spotify else { return nil }
        if offline.group(id, kind: kind, title: title) != nil {
            return MenuItem(title: "✕ Retirer de l'iPhone", action: { [unowned self] in
                offline.remove(group: id); pop(); show("« \(title) » retiré de l'iPhone")
            })
        }
        return MenuItem(title: "↓ Garder sur l'iPhone", subtitle: "écoute sans réseau", action: { [unowned self] in
            pop()
            Task { [unowned self] in
                do {
                    let list = try await tracks()
                    self.keepOnPhone(list, group: OfflineIndex.Group(id: id, kind: kind, title: title, subtitle: subtitle, cover: cover,
                                                                     trackKeys: list.map(\.id.key)))
                } catch { self.show(error.localizedDescription) }
            }
        })
    }

    func keepOnPhone(_ tracks: [Track], group: OfflineIndex.Group? = nil) {
        offline.keep(tracks, group: group)
        covers.prefetch(([group?.cover] + tracks.map(\.cover)).compactMap { $0 })   // pochettes en cache pour le hors-ligne
        let n = tracks.count
        var msg = n == 1 ? "Titre gardé sur l'iPhone" : "\(n) titres gardés sur l'iPhone"
        if let why = offline.pausedReason ?? offline.blocker() { msg += " (\(why))" }
        show(msg)
    }
}
#endif
