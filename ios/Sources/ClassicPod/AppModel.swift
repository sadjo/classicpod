#if os(iOS)
import AVFoundation
import os
import ClassicPodCore
import SwiftUI

/// Ligne d'un menu.
struct MenuItem: Identifiable {
    let id = UUID()
    var title: String
    var subtitle: String? = nil
    var detail: String? = nil
    var badge: String? = nil
    /// Icônes à droite du titre : favori, gardé sur l'iPhone, présent sur le NAS (Deezer). Calculées à l'affichage :
    /// la ligne se met à jour d'elle-même après « Ajouter aux favoris » ou « Garder sur l'iPhone ».
    var marks: (@MainActor () -> [RowMark])? = nil
    var chevron = false
    var swatch: Color? = nil
    /// Pochette (carrousel des albums et des artistes).
    var cover: CoverKey? = nil
    /// Icône dessinée devant le titre, sur la même ligne.
    var icon: MenuIcon? = nil
    /// Ligne d'avertissement ajoutée en tête d'une liste (service injoignable).
    var banner = false
    var action: (@MainActor () -> Void)? = nil
    /// Chargement anticipé de l'écran ouvert par cette ligne (molette arrêtée dessus).
    var prefetch: (@MainActor () async throws -> Void)? = nil
    var longAction: (@MainActor () -> Void)? = nil
}

/// Un écran de la pile : menu (chargé éventuellement depuis le NAS) ou « En cours ».
@MainActor @Observable
final class Screen: Identifiable {
    enum Kind { case menu, nowPlaying, carousel, guide }
    let id = UUID()
    var title: String
    var kind: Kind
    var items: [MenuItem] = []
    /// Pages d'une fiche (guide de première utilisation, aide).
    var guide: [GuidePage] = []
    var selection = 0 { didSet { if selection != oldValue { selectionChanged?() } } }
    @ObservationIgnored var selectionChanged: (@MainActor () -> Void)?
    var offset = 0
    /// Index alphabétique en cache (voir AlphabetIndex.swift).
    @ObservationIgnored var letterCache: (count: Int, firstID: UUID?, index: LetterIndex)?
    var loading = false
    var error: String?
    /// Reconstruit les lignes (écrans dont le contenu dépend de l'état : réglages, accueil…).
    var build: (@MainActor () -> [MenuItem])?
    /// Charge les lignes depuis le NAS.
    var loader: (@MainActor () async throws -> [MenuItem])?
    /// Aperçu pendant le défilement (choix de couleur), et annulation au retour par MENU.
    var onSelectionChange: (@MainActor (Int) -> Void)?
    var onCancel: (@MainActor () -> Void)?
    /// Lignes déplaçables au doigt (ordre des connexions) : appelé au lâcher avec l'ancienne et la nouvelle place.
    var onMove: (@MainActor (Int, Int) -> Void)?
    /// Rechargement périodique tant que l'écran est affiché (progression d'une synchronisation, file d'attente).
    var pollInterval: TimeInterval?
    /// Connexion dont l'écran affiche les données (reconnexion en cas de session refusée).
    var sourceID: String?
    /// Menu principal d'une connexion (renommé avec elle).
    var isSourceRoot = false

    init(_ title: String, kind: Kind = .menu, selection: Int = 0,
         build: (@MainActor () -> [MenuItem])? = nil, loader: (@MainActor () async throws -> [MenuItem])? = nil) {
        self.title = title; self.kind = kind; self.selection = selection; self.build = build; self.loader = loader
        if let build { items = build() }
    }

    func refresh() { if let build { items = build(); selection = min(selection, max(items.count - 1, 0)) } }
}


enum SheetKind: Identifiable {
    /// Paramètre : identifiant de la connexion.
    case login(String), address(String), search(String), rename(String), addConnection, deezerLogin(String?), spotifyLogin(String?), gatewayAddress
    var id: String {
        switch self {
        case .login(let c): "login-" + c
        case .address(let c): "address-" + c
        case .search(let c): "search-" + c
        case .rename(let c): "rename-" + c
        case .addConnection: "add"
        case .deezerLogin(let c): "deezer-" + (c ?? "nouveau")
        case .spotifyLogin(let c): "spotify-" + (c ?? "nouveau")
        case .gatewayAddress: "gateway"
        }
    }
}

@MainActor @Observable
final class AppModel {
    var settings = AppSettings.load() {
        didSet {
            settings.save()
            if Haptics.level != settings.hapticLevel { Haptics.level = settings.hapticLevel }
        }
    }
    private(set) var stack: [Screen] = []
    var sheet: SheetKind?
    /// Marges de sécurité mesurées (affichées dans Réglages → À propos, pour vérifier la mise en page).
    var safeInsets = EdgeInsets()
    var toast: String?
    private var toastTask: Task<Void, Never>?
    let player = Player()
    let covers = CoverStore()
    /// Titres gardés sur l'iPhone (écoute hors ligne).
    let offline = OfflineStore()
    /// Mes fichiers : musique ajoutée par l'utilisateur (Fichiers, Finder / iTunes, transfert Wi-Fi).
    let local = LocalStore()
    /// Sélecteur de l'app Fichiers ouvert (« Ajouter des fichiers… »).
    var filePicker = false

    /// Connexions, dans l'ordre de l'accueil.
    var connections: [Connection] = []
    /// Raccourcis du menu « Favoris ».
    var favorites: [Favorite] = FavoriteStore.load()
    /// Dernière vérification des favoris auprès des serveurs (voir checkFavorites).
    @ObservationIgnored var favoritesCheckedAt: Date?
    private var pollTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    let dataCache = DataCache()
    let network = NetworkWatch()
    let battery = BatteryWatch()
    /// Action à reprendre après une connexion (ex. ouvrir un menu).
    var afterLogin: (@MainActor () -> Void)?

    var top: Screen { stack.last! }

    init() {
        var st = AppSettings.load()
        let configs: [SourceConfig]
        if let saved = ConnectionStore.load() { configs = saved }
        else { configs = ConnectionStore.migrateFromV1(&st); ConnectionStore.save(configs); st.save() }
        settings = st
        connections = configs.map(Connection.init)
        Haptics.level = st.hapticLevel
        player.streamURL = { [weak self] t in
            // Titre gardé sur l'iPhone : fichier local, sans réseau.
            if let f = self?.offline.file(for: t) { return .file(f) }
            guard let self, let c = self.connection(t.id.source) else { throw SourceError.message(tr("Connexion supprimée")) }
            let q = self.player.onCellular ? self.settings.cellularQuality : self.settings.wifiQuality
            do { return try await c.source.stream(t, quality: q) }
            catch SourceError.needsLogin { self.sessionLost(c); throw SourceError.needsLogin }
        }
        player.coverFor = { [weak self] t in
            guard let cover = t.cover else { return nil }
            if let u = cover.url { return u }
            return await self?.connection(t.id.source)?.source.coverURLs(cover).first
        }
        covers.source = { [weak self] id in self?.connection(id)?.source }
        covers.artistPhotos = { [weak self] in self?.artistPhotosEnabled ?? false }
        let spotifyLogger = Logger(subsystem: "me.sadjo.classicpod", category: "spotify")
        SpotifyLog.write = { spotifyLogger.notice("SPOTIFY \($0, privacy: .public)") }
        let asLogger = Logger(subsystem: "me.sadjo.classicpod", category: "audiostation")
        AudioStationLog.write = { asLogger.notice("AUDIOSTATION \($0, privacy: .public)") }
        player.remoteFor = { [weak self] t in self?.connection(t.id.source)?.source as? SpotifySource }
        player.sourceName = { [weak self] t in self?.connection(t.id.source)?.name ?? "" }
        player.errorNote = { [weak self] m in self?.show(m) }
        network.onReconnect = { [weak self] in self?.show(tr("Réseau rétabli")); self?.checkAll(); self?.offline.resume(); self?.local.resumeEnrichment() }
        offline.fetch = { [weak self] t in
            guard let self, let c = self.connection(t.id.source) else { throw SourceError.message(tr("Connexion supprimée")) }
            if c.kind == .spotify { throw SourceError.unsupported }
            do { return try await c.source.stream(t, quality: self.settings.offlineQuality) }
            catch SourceError.needsLogin { self.sessionLost(c); throw SourceError.needsLogin }
        }
        offline.needsPause = { [weak self] t in self?.connection(t.id.source)?.kind == .deezer }
        offline.resolve = { [weak self] t in
            guard let self, let c = self.connection(t.id.source), let r = try? await c.source.search(t.title) else { return nil }
            let sig = OfflineIndex.signature(t)
            return r.tracks.first { $0.id != t.id && OfflineIndex.signature($0) == sig }
        }
        offline.blocker = { [weak self] in
            guard let self else { return nil }
            if !self.network.online { return tr("en attente du réseau") }
            if self.player.onCellular && !self.settings.offlineCellular { return tr("en attente du Wi-Fi (4G / 5G non autorisée)") }
            return nil
        }
        offline.onChange = { [weak self] in self?.refreshAll() }
        local.onChange = { [weak self] in self?.adoptLocalFiles(); self?.refreshAll() }
        local.onError = { [weak self] m in self?.show(m) }
        local.enrichBlocker = { [weak self] in self?.localEnrichBlocker() }
        player.restore()
        stack = [homeScreen()]
        watch(stack[0])
        if !settings.guideSeen { stack.append(onboardingScreen()) }   // première utilisation
        warmConnections()
    }

    /// Molette (ou doigt) arrêtée 0,3 s sur une ligne : son écran est chargé à l'avance.
    private func watch(_ s: Screen) {
        s.selectionChanged = { [weak self, unowned s] in self?.schedulePrefetch(s) }
    }

    func schedulePrefetch(_ s: Screen) {
        prefetchTask?.cancel()
        // Spotify : pas de chargement anticipé (quota de requêtes par compte, vite épuisé).
        guard !isSpotify(s.sourceID), let p = s.items[safe: s.selection]?.prefetch else { return }
        prefetchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, self.top === s else { return }
            await LoadContext.$prefetch.withValue(true) { try? await p() }
        }
    }

    // MARK: - Navigation (molette)

    func push(_ s: Screen) {
        // Écran ouvert depuis un écran d'une connexion (actions d'un album, d'un titre…) : même connexion, donc même
        // attribution (logo Spotify). Pas « En cours », qui peut montrer un titre d'une autre source.
        if s.sourceID == nil, s.kind != .nowPlaying { s.sourceID = top.sourceID }
        stack.append(s)
        watch(s)
        if s.kind == .nowPlaying { player.wheelMode = .position }   // avancement sélectionné à l'ouverture
        if s.loader != nil { Task { await load(s) } } else { schedulePrefetch(s) }
        startPolling()
    }

    /// Recharge l'écran du dessus à intervalle régulier s'il le demande (sans perdre la sélection).
    func startPolling() {
        pollTask?.cancel()
        guard let interval = top.pollInterval else { return }
        let s = top
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard let self, !Task.isCancelled, self.top === s, let loader = s.loader else { return }
                if let items = try? await loader() {
                    s.items = items
                    s.selection = min(s.selection, max(items.count - 1, 0))
                }
            }
        }
    }

    func pop() {
        guard stack.count > 1 else { return }
        let s = stack.removeLast()
        s.onCancel?()
        top.refresh()
        startPolling()
    }

    func popToRoot() { while stack.count > 1 { pop() } }

    /// Retour sans annulation (choix validé : l'aperçu est gardé).
    func popKeeping() {
        guard stack.count > 1 else { return }
        stack.removeLast()
        top.refresh()
        startPolling()
    }

    /// Premier passage : version en cache si elle existe (affichage immédiat) ; si elle n'est pas toute récente,
    /// second passage par le réseau en arrière-plan, la sélection restant sur la même ligne.
    func load(_ s: Screen, fresh: Bool = false) async {
        guard let loader = s.loader else { return }
        s.loading = s.items.isEmpty; s.error = nil
        let stale = StaleFlag()
        do {
            let items = try await LoadContext.$stale.withValue(stale) {
                try await LoadContext.$cacheFirst.withValue(!fresh) { try await loader() }
            }
            replaceItems(s, items)
            s.loading = false
            schedulePrefetch(s)
            if stale.value {
                do { replaceItems(s, try await loader()) }
                catch SourceError.needsLogin { if let c = connection(s.sourceID) { sessionLost(c) } }
                catch {
                    // Service injoignable : la version gardée reste affichée, avec un avertissement en tête.
                    if let c = connection(s.sourceID), !(s.items.first?.banner ?? false) {
                        s.items.insert(staleBanner(c, s), at: 0)
                    }
                }
            }
            return
        } catch SourceError.needsLogin {
            if let c = connection(s.sourceID) { sessionLost(c) }
            s.error = tr("Connexion requise")
        } catch {
            if let c = connection(s.sourceID) { noteFailure(c, s.title, error) }
            s.error = error.localizedDescription
        }
        s.loading = false
    }

    /// Un cran de molette (+1 = sens horaire).
    func scroll(_ delta: Int) {
        let s = top
        if s.kind == .nowPlaying { player.wheel(delta); Haptics.tick(); return }
        // Carrousel : un cran = une pochette.
        guard !s.items.isEmpty else { return }
        let n = max(0, min(s.items.count - 1, s.selection + delta))
        if n != s.selection {
            s.selection = n
            s.onSelectionChange?(n)
            Haptics.tick()
        }
    }

    func select() {
        Haptics.click()
        let s = top
        if s.kind == .nowPlaying {
            guard player.current != nil else { return }
            if player.pendingSkip || player.errorMessage != nil { player.retry(); return }
            let all = Player.WheelMode.allCases
            player.wheelMode = all[((all.firstIndex(of: player.wheelMode) ?? 0) + 1) % all.count]
            return
        }
        if s.error != nil, s.items.isEmpty {
            if s.error == tr("Connexion requise"), let c = connection(s.sourceID) { requireLogin(c) { [weak self] in self?.reload(s) } }
            else { reload(s) }
            return
        }
        s.items[safe: s.selection]?.action?()
    }

    /// Nouvelles lignes ; la sélection reste sur la ligne de même titre si elle existe encore.
    private func replaceItems(_ s: Screen, _ items: [MenuItem]) {
        let title = s.items[safe: s.selection]?.title
        let sel = s.selection
        s.items = items
        if let title, items[safe: sel]?.title != title, let i = items.firstIndex(where: { $0.title == title }) { s.selection = i }
        else { s.selection = min(sel, max(items.count - 1, 0)) }
    }

    func longPress() {
        Haptics.click()
        let s = top
        if s.kind == .nowPlaying { if let t = player.current { push(trackActionsScreen(t)) }; return }
        s.items[safe: s.selection]?.longAction?()
    }

    func menu() { Haptics.click(); pop() }

    /// Retour au menu principal (MENU maintenu).
    func home() {
        guard stack.count > 1 else { return }
        Haptics.click()
        popToRoot()
    }

    /// Ouvre « En cours » (bouton ▶❚❚ maintenu, indicateur de lecture de la barre de titre).
    func openNowPlaying() {
        guard player.current != nil else { return }
        Haptics.click()
        if top.kind != .nowPlaying { push(nowPlayingScreen()) }
    }

    /// Rechargement par le réseau (après une modification, ou pour réessayer).
    func reload(_ s: Screen) { Task { await load(s, fresh: true) } }

    // MARK: - Messages

    func show(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { toast = nil } }
    }

}
#endif
