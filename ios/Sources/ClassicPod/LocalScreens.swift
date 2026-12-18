#if os(iOS)
import ClassicPodCore
import SwiftUI
import UIKit

// « Mes fichiers » : écrans de la connexion locale (bibliothèque, dossiers, ajout, transfert Wi-Fi, « À vérifier »).

extension AppModel {

    var localConnection: Connection? { connections.first { $0.kind == .local } }

    /// Connexion « Mes fichiers » (créée au premier ajout de fichiers, une seule).
    @discardableResult
    func ensureLocalConnection() -> Connection {
        if let c = localConnection { return c }
        let c = Connection(config: SourceConfig(id: LocalStore.sourceID, kind: .local, name: tr("Mes fichiers")))
        connections.append(c)
        saveConnections()
        refreshAll()
        return c
    }

    /// Fichiers présents mais connexion absente (déposés par le Finder ou Fichiers) : connexion créée.
    func adoptLocalFiles() {
        if !local.isEmpty, localConnection == nil { ensureLocalConnection() }
    }

    /// Mise à jour en ligne possible maintenant ? nil = oui, sinon la raison d'attendre.
    func localEnrichBlocker() -> String? {
        if !settings.onlineMetadata { return tr("désactivée (Réglages)") }
        if !network.online { return tr("en attente du réseau") }
        if player.onCellular && !settings.offlineCellular { return tr("en attente du Wi-Fi (4G / 5G non autorisée)") }
        return nil
    }

    // MARK: - Menu de la connexion

    func localSourceScreen(_ c: Connection) -> Screen {
        let s = Screen(c.name)
        s.build = { [unowned self] in
            var items: [MenuItem] = []
            if let i = local.importing {
                items.append(MenuItem(title: tr("Ajout de fichiers…"), detail: "\(i.done)/\(i.total)"))
            } else if let sc = local.scanning {
                items.append(MenuItem(title: tr("Lecture des fichiers…"), detail: "\(sc.done)/\(sc.total)"))
            }
            if let e = local.enriching {
                items.append(MenuItem(title: tr("Mise à jour des infos : {0}/{1} albums", local.enrichDone + 1, local.enrichTotal), subtitle: e))
            } else if let why = local.enrichPaused {
                items.append(MenuItem(title: tr("Mise à jour des infos en pause"), subtitle: why + " · " + tr("appui court : reprendre"),
                                      action: { [unowned self] in local.resumeEnrichment(); top.refresh() }))
            }
            let review = local.reviewCount
            if review > 0 {
                items.append(MenuItem(title: tr("À vérifier"), subtitle: tr("albums reconnus avec un doute"), detail: "\(review)", chevron: true,
                                      action: { [unowned self] in push(localReviewScreen()) }))
            }
            if local.isEmpty {
                items.append(MenuItem(title: tr("Aucun fichier pour l'instant"), subtitle: tr("ajoutez de la musique ci-dessous")))
            } else {
                items += [
                    MenuItem(title: tr("Artistes"), chevron: true, action: { [unowned self] in push(artistsScreen(c)) }),
                    MenuItem(title: tr("Albums"), chevron: true, action: { [unowned self] in push(albumsScreen(c, title: tr("Albums"))) }),
                    MenuItem(title: tr("Morceaux"), chevron: true, action: { [unowned self] in push(allTracksScreen(c)) }),
                ]
                if !local.library.genres.isEmpty {
                    items.append(MenuItem(title: tr("Genres"), chevron: true, action: { [unowned self] in push(genresScreen(c)) }))
                }
                items += [
                    MenuItem(title: tr("Dossiers"), chevron: true, action: { [unowned self] in push(localFolderScreen(c, "")) }),
                    MenuItem(title: tr("Rechercher"), chevron: true, action: { [unowned self] in sheet = .search(c.id) }),
                ]
            }
            items += [
                MenuItem(title: tr("Ajouter des fichiers…"), subtitle: tr("depuis l'app Fichiers (fichiers ou dossiers)"),
                         action: { [unowned self] in filePicker = true }),
                MenuItem(title: tr("Transfert Wi-Fi"), subtitle: tr("depuis le navigateur d'un ordinateur"), chevron: true,
                         action: { [unowned self] in push(wifiTransferScreen()) }),
            ]
            if !local.isEmpty {
                items.append(MenuItem(title: tr("Espace utilisé"), detail: formatBytes(local.index.totalSize)))
            }
            return items
        }
        s.sourceID = c.id
        s.isSourceRoot = true
        s.refresh()
        return s
    }

    /// Fiche de la connexion « Mes fichiers » (Réglages → Connexions).
    func localConnectionSettings(_ c: Connection) -> [MenuItem] {
        [
            MenuItem(title: tr("Compléter les infos en ligne"), subtitle: tr("pochettes, noms, photos d'artistes (MusicBrainz…)"),
                     detail: settings.onlineMetadata ? tr("Oui") : tr("Non"), action: { [unowned self] in
                settings.onlineMetadata.toggle()
                if settings.onlineMetadata { local.resumeEnrichment() } else { local.stopEnrichment() }
                top.refresh()
            }),
            MenuItem(title: tr("Fichiers"), detail: "\(local.index.files.count)"),
            MenuItem(title: tr("Espace utilisé"), detail: formatBytes(local.index.totalSize)),
            MenuItem(title: tr("Monter dans l'accueil"), action: { [unowned self] in moveConnectionUp(c) }),
            MenuItem(title: tr("Retirer de l'accueil"), subtitle: tr("garder ou supprimer les fichiers"), action: { [unowned self] in
                push(Screen(tr("Retirer ?")) { [unowned self] in [
                    MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
                    MenuItem(title: tr("Retirer, garder les fichiers"), subtitle: tr("toujours visibles dans l'app Fichiers"),
                             action: { [unowned self] in removeConnection(c); popKeeping(); popKeeping() }),
                    MenuItem(title: tr("Retirer et supprimer les fichiers"), subtitle: tr("{0} fichier(s) effacé(s) de l'iPhone", local.index.files.count),
                             action: { [unowned self] in removeConnection(c, deleteFiles: true); popKeeping(); popKeeping() }),
                ] })
            }),
        ]
    }

    // MARK: - Dossiers

    func localFolderScreen(_ c: Connection, _ path: String) -> Screen {
        let title = path.isEmpty ? tr("Dossiers") : (path as NSString).lastPathComponent
        let s = Screen(title)
        s.build = { [unowned self] in
            let (folders, tracks) = local.library.folder(path)
            let all = local.library.paths(inFolder: path)
            var items: [MenuItem] = []
            if !all.isEmpty {
                items.append(MenuItem(title: tr("▶ Tout lire"), detail: "\(all.count)", action: { [unowned self] in
                    playAndShow(local.library.folderTracks(path), at: 0)
                }))
            }
            items += folders.map { f in
                MenuItem(title: (f as NSString).lastPathComponent, detail: "\(local.library.paths(inFolder: f).count)", chevron: true,
                         action: { [unowned self] in push(localFolderScreen(c, f)) },
                         longAction: { [unowned self] in push(localFolderActions(f)) })
            }
            items += tracks.enumerated().map { i, t in
                MenuItem(title: t.displayTitle, subtitle: t.artist, detail: formatDuration(Double(t.duration)), marks: { [unowned self] in marks(t) },
                         action: { [unowned self] in playAndShow(tracks, at: i) },
                         longAction: { [unowned self] in push(trackActionsScreen(t)) })
            }
            if items.isEmpty { items.append(MenuItem(title: tr("Dossier vide"))) }
            return items
        }
        s.sourceID = c.id
        s.refresh()
        return s
    }

    func localFolderActions(_ path: String) -> Screen {
        let name = (path as NSString).lastPathComponent
        return Screen(name) { [unowned self] in [
            MenuItem(title: tr("▶ Lire"), action: { [unowned self] in pop(); playAndShow(local.library.folderTracks(path), at: 0) }),
            MenuItem(title: tr("✕ Supprimer le dossier"), subtitle: tr("{0} fichier(s) effacé(s) de l'iPhone", local.library.paths(inFolder: path).count),
                     action: { [unowned self] in
                         confirm(tr("Supprimer « {0} » ?", name)) { [unowned self] in local.deleteFolder(path); show(tr("« {0} » supprimé", name)) }
                     }),
            MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
        ] }
    }

    /// Confirmation (« Annuler » sélectionné) ; l'action revient à l'écran d'avant la question.
    func confirm(_ title: String, _ label: String = tr("Supprimer"), action: @escaping @MainActor () -> Void) {
        push(Screen(title) { [unowned self] in [
            MenuItem(title: tr("Annuler"), action: { [unowned self] in pop() }),
            MenuItem(title: label, action: { [unowned self] in popKeeping(); popKeeping(); action() }),
        ] })
    }

    // MARK: - Actions (appui long)

    /// Actions d'un album de « Mes fichiers ».
    func localAlbumActions(_ c: Connection, _ a: AlbumItem) -> [MenuItem] {
        guard c.kind == .local, let album = local.library.album(key: a.id.raw) else { return [] }
        var items: [MenuItem] = []
        let decision = local.index.decisions[album.key]
        if decision?.state == .review {
            items.append(MenuItem(title: tr("À vérifier"), subtitle: tr("choisir parmi les propositions"), chevron: true,
                                  action: { [unowned self] in popKeeping(); push(localReviewAlbumScreen(album.key)) }))
        }
        if album.entries.contains(where: \.corrected) {
            items.append(MenuItem(title: tr("Annuler les corrections"), subtitle: tr("retour aux infos des fichiers"),
                                  action: { [unowned self] in local.revert(album: album.key); pop(); show(tr("Infos des fichiers rétablies")) }))
        }
        items.append(MenuItem(title: tr("Rechercher à nouveau"), subtitle: settings.onlineMetadata ? tr("infos et pochette en ligne") : tr("mise à jour en ligne désactivée"),
                              action: { [unowned self] in local.retry(album: album.key); pop(); show(tr("Recherche relancée")) }))
        items.append(MenuItem(title: tr("✕ Supprimer l'album"), subtitle: tr("{0} fichier(s) effacé(s) de l'iPhone", album.entries.count),
                              action: { [unowned self] in
            confirm(tr("Supprimer « {0} » ?", a.displayTitle)) { [unowned self] in
                local.delete(paths: album.entries.map(\.file.path)); show(tr("« {0} » supprimé", a.displayTitle))
            }
        }))
        return items
    }

    /// Action d'un titre de « Mes fichiers ».
    func localTrackAction(_ t: Track) -> MenuItem? {
        guard t.id.source == LocalStore.sourceID else { return nil }
        return MenuItem(title: tr("✕ Supprimer le fichier"), subtitle: t.id.raw, action: { [unowned self] in
            confirm(tr("Supprimer « {0} » ?", t.displayTitle)) { [unowned self] in local.delete(paths: [t.id.raw]); show(tr("Fichier supprimé")) }
        })
    }

    // MARK: - À vérifier

    func localReviewScreen() -> Screen {
        Screen(tr("À vérifier")) { [unowned self] in
            let keys = local.index.decisions.filter { $0.value.state == .review }.keys
            let albums = local.library.rawAlbums.filter { keys.contains($0.key) }
            guard !albums.isEmpty else { return [MenuItem(title: tr("Plus rien à vérifier"))] }
            return albums.map { a in
                MenuItem(title: a.title.isEmpty ? tr("Album inconnu") : a.title, subtitle: a.artist,
                         detail: "\(local.index.decisions[a.key]?.proposals.count ?? 0)", chevron: true,
                         action: { [unowned self] in push(localReviewAlbumScreen(a.key)) })
            }
        }
    }

    /// Propositions pour un album : choisir, ou laisser tel quel.
    func localReviewAlbumScreen(_ key: String) -> Screen {
        let a = local.library.rawAlbum(key: key)
        return Screen(a?.title ?? tr("Album")) { [unowned self] in
            var items: [MenuItem] = []
            if let a { items.append(MenuItem(title: tr("Vos fichiers"), subtitle: "\(a.artist) · " + tr("{0} titre(s)", a.entries.count))) }
            items += (local.index.decisions[key]?.proposals ?? []).map { p in
                let cover = CoverRef(source: "musicbrainz", kind: .album, id: p.releaseID, label: p.title,
                                     url: URL(string: "https://coverartarchive.org/release/\(p.releaseID)/front-250"))
                return MenuItem(title: p.title, subtitle: [p.artist, p.year.map(String.init), tr("{0} titre(s)", p.trackCount)].compactMap { $0 }.joined(separator: " · "),
                                detail: "\(Int(p.score * 100)) %", chevron: true, cover: cover,
                                action: { [unowned self] in
                    show(tr("Application…"))
                    Task {
                        do { try await local.choose(p, album: key); popKeeping(); show(tr("Infos mises à jour")) }
                        catch { show(error.localizedDescription) }
                    }
                })
            }
            items.append(MenuItem(title: tr("Laisser tel quel"), subtitle: tr("garder les infos des fichiers"),
                                  action: { [unowned self] in local.keepAsIs(album: key); popKeeping(); show(tr("Album laissé tel quel")) }))
            return items
        }
    }

    // MARK: - Transfert Wi-Fi

    func wifiTransferScreen() -> Screen {
        let page = Bundle.main.url(forResource: "transfert", withExtension: "html").flatMap { try? Data(contentsOf: $0) } ?? Data("<p>ClassicPod</p>".utf8)
        let core = TransferCore(root: LocalStore.root, page: page, device: "iPhone", freeSpace: LocalStore.freeSpace)
        let server = WifiServer(core: core)
        var received: [String] = []
        var port: UInt16?
        var failed = false
        let s = Screen(tr("Transfert Wi-Fi"))
        core.onChange = { [weak self, weak s] path in Task { @MainActor in
            received.insert(path, at: 0)
            s?.refresh()
            self?.local.rescanSoon()
        } }
        s.build = {
            guard let ip = WifiServer.wifiAddress() else {
                return [MenuItem(title: tr("Pas de Wi-Fi"), subtitle: tr("connectez l'iPhone au même Wi-Fi que l'ordinateur"))]
            }
            if failed { return [MenuItem(title: tr("Serveur indisponible"), subtitle: tr("fermez et rouvrez cet écran"))] }
            guard let port else { return [MenuItem(title: tr("Démarrage…"))] }
            var items = [
                MenuItem(title: "http://\(ip)" + (port == 80 ? "" : ":\(port)"), subtitle: tr("à ouvrir dans le navigateur de l'ordinateur")),
                MenuItem(title: tr("Code : {0}", core.code), subtitle: tr("à saisir sur la page")),
                MenuItem(title: tr("Gardez cet écran ouvert"), subtitle: tr("le transfert s'arrête en le quittant")),
            ]
            if !received.isEmpty {
                items.append(MenuItem(title: tr("Reçus"), detail: "\(received.count)"))
                items += received.prefix(50).map { MenuItem(title: ($0 as NSString).lastPathComponent, subtitle: ($0 as NSString).deletingLastPathComponent) }
            }
            return items
        }
        s.onCancel = { [unowned self] in
            server.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            if !received.isEmpty { ensureLocalConnection() }
            local.rescan()
        }
        s.refresh()
        UIApplication.shared.isIdleTimerDisabled = true
        server.start { [weak s] p in Task { @MainActor in
            if let p { port = p } else { failed = true }
            s?.refresh()
        } }
        return s
    }

    /// Passage en arrière-plan : le transfert Wi-Fi s'arrête (écran fermé).
    func stopTransferIfShown() {
        if top.title == tr("Transfert Wi-Fi"), top.onCancel != nil { pop() }
    }

    // MARK: - Ajout depuis Fichiers

    func importPicked(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        ensureLocalConnection()
        show(tr("Ajout de {0} élément(s)…", urls.count))
        Task {
            let n = await local.importItems(urls)
            show(n == 1 ? tr("1 fichier ajouté") : tr("{0} fichiers ajoutés", n))
        }
    }
}

extension LocalLibrary {
    /// Titres d'un dossier et de ses sous-dossiers, dans l'ordre des chemins.
    func folderTracks(_ path: String) -> [Track] {
        let set = Set(paths(inFolder: path))
        return entries.filter { set.contains($0.file.path) }.map { track($0, album: albumOf(path: $0.file.path)) }
    }
}
#endif
