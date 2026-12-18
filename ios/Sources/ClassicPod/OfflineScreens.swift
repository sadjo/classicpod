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
            sub = tr("téléchargement {0}/{1} · {2}", offline.doneInRun + 1, offline.doneInRun + offline.pendingCount, d.displayTitle)
        } else if let why = offline.pausedReason, offline.pendingCount > 0 {
            sub = tr("{0} en attente · {1}", offline.pendingCount, why)
        } else {
            sub = kept > 1 ? tr("{0} titres · {1}", kept, formatBytes(offline.index.totalSize))
                           : tr("{0} titre · {1}", kept, formatBytes(offline.index.totalSize))
        }
        return MenuItem(title: tr("Sur l'iPhone"), subtitle: sub, chevron: true, icon: .source(.local),
                        action: { [unowned self] in push(offlineScreen()) })
    }

    func offlineScreen() -> Screen {
        Screen(tr("Sur l'iPhone")) { [unowned self] in
            let idx = offline.index
            let tracks = idx.keptTracks
            var items: [MenuItem] = []
            if let d = offline.downloading {
                items.append(MenuItem(title: "↓ \(d.displayTitle)", subtitle: tr("téléchargement · encore {0} titre(s)", offline.pendingCount),
                                      detail: offline.progress > 0 ? "\(Int(offline.progress * 100)) %" : nil))
            } else if offline.pendingCount > 0 {
                let failed = offline.failures.count
                items.append(MenuItem(title: tr("{0} titre(s) en attente", offline.pendingCount),
                                      subtitle: offline.pausedReason ?? (failed > 0 ? tr("{0} en échec · appui court : réessayer", failed) : nil),
                                      action: { [unowned self] in offline.resume(retryFailed: true); top.refresh() }))
            }
            if !offline.failures.isEmpty {
                items.append(MenuItem(title: tr("Échecs"), subtitle: tr("raison de chaque échec"), detail: "\(offline.failures.count)",
                                      chevron: true, action: { [unowned self] in push(offlineFailuresScreen()) }))
            }
            if !tracks.isEmpty {
                items.append(MenuItem(title: tr("⤮ Aléatoire"), detail: "\(tracks.count)",
                                      action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) }))
            }
            let albums = idx.groups.filter { $0.kind == .album }.sorted { $0.title.lowercased() < $1.title.lowercased() }
            let playlists = idx.groups.filter { $0.kind == .playlist }.sorted { $0.title.lowercased() < $1.title.lowercased() }
            if !albums.isEmpty {
                items.append(MenuItem(title: tr("Albums"), detail: "\(albums.count)", chevron: true,
                                      action: { [unowned self] in push(offlineGroupsScreen(tr("Albums"), albums)) }))
            }
            if !playlists.isEmpty {
                items.append(MenuItem(title: tr("Playlists"), detail: "\(playlists.count)", chevron: true,
                                      action: { [unowned self] in push(offlineGroupsScreen(tr("Playlists"), playlists)) }))
            }
            if !tracks.isEmpty {
                items.append(MenuItem(title: tr("Morceaux"), detail: "\(tracks.count)", chevron: true,
                                      action: { [unowned self] in push(offlineTracksScreen(tr("Morceaux"), tracks)) }))
            }
            items.append(MenuItem(title: tr("Espace utilisé"), detail: formatBytes(idx.totalSize)))
            items.append(MenuItem(title: tr("Tout retirer de l'iPhone"), subtitle: tr("confirmation demandée"), action: { [unowned self] in
                push(Screen(tr("Tout retirer ?")) { [unowned self] in [
                    MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
                    MenuItem(title: tr("Retirer les {0} titres", idx.entries.count), action: { [unowned self] in
                        offline.removeAll(); popToRoot(); show(tr("Plus aucun titre sur l'iPhone"))
                    }),
                ] })
            }))
            return items
        }
    }

    /// Titres en échec, avec la raison donnée par le service (début en sous-titre, texte complet à l'appui).
    func offlineFailuresScreen() -> Screen {
        Screen(tr("Échecs")) { [unowned self] in
            let list = offline.failures
            guard !list.isEmpty else { return [MenuItem(title: tr("Plus aucun échec"))] }
            return [MenuItem(title: tr("Tout réessayer"), detail: "\(list.count)", action: { [unowned self] in
                offline.resume(retryFailed: true); pop()
            })] + list.map { f in
                MenuItem(title: f.track.displayTitle, subtitle: f.reason, chevron: true, action: { [unowned self] in
                    // Raison complète (la ligne n'en montre que le début).
                    push(guideScreen(tr("Échec"), [GuidePage(symbol: "exclamationmark.triangle", title: f.track.displayTitle,
                                                         lines: [f.track.artist, f.reason].filter { !$0.isEmpty })],
                                     finishLabel: tr("Retour")) { [unowned self] in pop() })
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
            [MenuItem(title: tr("▶ Tout lire"), detail: "\(tracks.count)", action: { [unowned self] in playAndShow(tracks, at: 0) }),
             MenuItem(title: tr("⤮ Aléatoire"), action: { [unowned self] in playAndShow(tracks.shuffled(), at: 0) })]
            + tracks.enumerated().map { i, t in
                MenuItem(title: t.displayTitle, subtitle: t.artist, detail: formatDuration(Double(t.duration)),
                         action: { [unowned self] in playAndShow(tracks, at: i) },
                         longAction: { [unowned self] in push(trackActionsScreen(t)) })
            }
        }
    }

    func offlineGroupActions(_ g: OfflineIndex.Group) -> Screen {
        Screen(g.title) { [unowned self] in [
            MenuItem(title: tr("▶ Lire"), action: { [unowned self] in pop(); playAndShow(offline.index.tracks(of: g), at: 0) }),
            MenuItem(title: tr("✕ Retirer de l'iPhone"), action: { [unowned self] in
                offline.remove(group: g.id); pop(); show(tr("« {0} » retiré de l'iPhone", g.title))
            }),
            MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
        ] }
    }

    // MARK: - Actions (appui long)

    /// « Garder sur l'iPhone » / « Retirer de l'iPhone » pour un titre (pas Spotify).
    func offlineTrackAction(_ t: Track) -> MenuItem? {
        guard ![.spotify, .local].contains(connection(t.id.source)?.kind) else { return nil }
        if offline.isWanted(t) {
            return MenuItem(title: tr("✕ Retirer de l'iPhone"), subtitle: offline.isKept(t) ? nil : tr("téléchargement en attente"),
                            action: { [unowned self] in offline.remove(track: t); pop(); show(tr("Titre retiré de l'iPhone")) })
        }
        return MenuItem(title: tr("↓ Garder sur l'iPhone"), subtitle: tr("écoute sans réseau"),
                        action: { [unowned self] in keepOnPhone([t]); pop() })
    }

    /// Album ou playlist entier.
    func offlineGroupAction(_ c: Connection, id: ItemID, kind: OfflineIndex.Group.Kind, title: String, subtitle: String,
                            cover: CoverRef?, tracks: @escaping @MainActor () async throws -> [Track]) -> MenuItem? {
        guard c.kind != .spotify, c.kind != .local else { return nil }
        if offline.group(id, kind: kind, title: title) != nil {
            return MenuItem(title: tr("✕ Retirer de l'iPhone"), action: { [unowned self] in
                offline.remove(group: id); pop(); show(tr("« {0} » retiré de l'iPhone", title))
            })
        }
        return MenuItem(title: tr("↓ Garder sur l'iPhone"), subtitle: tr("écoute sans réseau"), action: { [unowned self] in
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
        var msg = n == 1 ? tr("Titre gardé sur l'iPhone") : tr("{0} titres gardés sur l'iPhone", n)
        if let why = offline.pausedReason ?? offline.blocker() { msg += " (\(why))" }
        show(msg)
    }
}
#endif
