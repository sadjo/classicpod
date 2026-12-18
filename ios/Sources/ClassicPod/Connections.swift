#if os(iOS)
import ClassicPodCore
import SwiftUI

/// Une connexion de l'app : réglages + adaptateur + état (connecté ou identifiants à saisir).
@MainActor @Observable
final class Connection {
    var config: SourceConfig
    private(set) var source: MusicSource
    var connected: Bool
    /// État vérifié (accueil, diagnostic) et erreurs récentes.
    var health: Health = .unknown
    var lastCheck: Date?
    var responseMs: Int?
    var errors: [LoggedError] = []

    var id: String { config.id }
    var name: String { config.name }
    var kind: SourceKind { config.kind }

    init(config: SourceConfig) {
        self.config = config
        (source, connected) = Connection.makeSource(config)
    }

    /// Recrée l'adaptateur (adresse changée, nouvelle session).
    func rebuild() { (source, connected) = Connection.makeSource(config) }

    /// Préfixe des listes en cache : inclut le filtre de bibliothèque (Synology « Espace perso »), pour que les listes
    /// filtrées et complètes ne se mélangent jamais (chargement en cours au moment du changement de réglage).
    var cacheKey: String { config.library.map { "\(id)~\($0)" } ?? id }

    /// Clé du trousseau propre à cette connexion.
    func secretKey(_ name: String) -> String { "\(config.id).\(name)" }

    static func makeSource(_ c: SourceConfig) -> (MusicSource, Bool) {
        switch c.kind {
        case .audioStation:
            let sid = Keychain.get("\(c.id).sid")
            let url = URL(string: c.url) ?? URL(string: "https://invalide.local")!
            return (AudioStationSource(id: c.id, client: AudioStationClient(baseURL: url, sid: sid, library: c.library ?? "all")), sid != nil)
        case .subsonic:
            guard let pw = Keychain.get("\(c.id).password"), let url = URL(string: c.url) else { return (UnavailableSource(id: c.id, kind: c.kind), false) }
            return (SubsonicSource(id: c.id, baseURL: url, user: c.account, password: pw), true)
        case .jellyfin:
            guard let t = Keychain.get("\(c.id).token"), let u = Keychain.get("\(c.id).user"), let url = URL(string: c.url) else {
                return (UnavailableSource(id: c.id, kind: c.kind), false)
            }
            return (JellyfinSource(id: c.id, baseURL: url, token: t, userID: u), true)
        case .spotify:
            guard let t = Keychain.get("\(c.id).token"), let cid = c.clientID else { return (UnavailableSource(id: c.id, kind: c.kind), false) }
            let key = "\(c.id).token"
            return (SpotifySource(id: c.id, auth: SpotifyAuth(clientID: cid, refreshToken: t) { Keychain.set(key, $0) }), true)
        case .local:
            return (LocalStore.source, true)
        default:
            return (UnavailableSource(id: c.id, kind: c.kind), false)
        }
    }

    static let persoSecrets: [String] = []

    /// Efface tous les secrets de la connexion.
    func forgetSecrets() {
        for k in ["sid", "did", "token", "user", "password"] + Connection.persoSecrets { Keychain.set(secretKey(k), nil) }
    }
}

/// Type de connexion pas encore disponible dans cette version.
final class UnavailableSource: MusicSource, @unchecked Sendable {
    let id: String
    let kind: SourceKind
    init(id: String, kind: SourceKind) { self.id = id; self.kind = kind }
    func artists() async throws -> [ArtistItem] { throw SourceError.unsupported }
    func albums(artist: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] { throw SourceError.unsupported }
    func tracks(album: AlbumItem) async throws -> [Track] { throw SourceError.unsupported }
    func tracks(artist: ArtistItem?, genre: GenreItem?) async throws -> [Track] { throw SourceError.unsupported }
    func playlists() async throws -> [PlaylistItem] { throw SourceError.unsupported }
    func tracks(playlist: PlaylistItem) async throws -> [Track] { throw SourceError.unsupported }
    func search(_ query: String) async throws -> SearchResults { throw SourceError.unsupported }
    func stream(_ track: Track, quality: StreamQuality) async throws -> StreamSource { throw SourceError.unsupported }
    func coverURLs(_ cover: CoverRef) async -> [URL] { [] }
}

/// Liste des connexions, enregistrée dans UserDefaults (sans secret).
enum ConnectionStore {
    static let key = "classicpod.connexions"

    static func load() -> [SourceConfig]? {
        renameKey("molette.connexions", to: key)
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode([SourceConfig].self, from: d)
    }

    static func save(_ list: [SourceConfig]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// Première ouverture de la v2 : la connexion Synology de la v1 (adresse, compte, session et jeton d'appareil)
    /// devient une connexion « Synology Audio » ; les ordres de playlists choisis sont repris.
    static func migrateFromV1(_ settings: inout AppSettings) -> [SourceConfig] {
        let sid = Keychain.get("sid"), did = Keychain.get("did")
        guard sid != nil || did != nil || !settings.account.isEmpty, !settings.serverURL.isEmpty else { return [] }
        let c = SourceConfig(id: "synology", kind: .audioStation, name: "Synology Audio", url: settings.serverURL, account: settings.account)
        if let sid { Keychain.set("synology.sid", sid) }
        if let did { Keychain.set("synology.did", did) }
        Keychain.set("sid", nil); Keychain.set("did", nil)
        settings.playlistOrders = Dictionary(uniqueKeysWithValues: settings.playlistOrders.map {
            ($0.key.contains("|") ? $0.key : "synology|" + $0.key, $0.value)
        })
        return [c]
    }
}

extension AppModel {
    func connection(_ id: String?) -> Connection? { connections.first { $0.id == id } }

    func saveConnections() { ConnectionStore.save(connections.map(\.config)) }

    /// Nom de la connexion d'un élément (affiché s'il y a plusieurs connexions).
    func sourceName(_ id: ItemID) -> String? {
        connections.count > 1 ? connection(id.source)?.name : nil
    }

    /// Ouvre la connexion si besoin, puis reprend l'action.
    func requireLogin(_ c: Connection, then action: @escaping @MainActor () -> Void) {
        if c.connected { action(); return }
        afterLogin = action
        sheet = .login(c.id)
    }

    /// Session refusée par le service : la connexion repasse en « identifiants à saisir ».
    func sessionLost(_ c: Connection) {
        Keychain.set(c.secretKey("sid"), nil)
        Keychain.set(c.secretKey("token"), nil)
        Keychain.set(c.secretKey("password"), nil)  // Subsonic : mot de passe refusé
        c.connected = false
        stack.forEach { $0.refresh() }
    }

    // MARK: - Synology Audio Station

    /// Connexion à Audio Station ; lève .otpRequired si le code à 6 chiffres est demandé.
    func loginAudioStation(_ c: Connection, account: String, password: String, otp: String?, remember: Bool) async throws {
        guard let src = c.source as? AudioStationSource else { return }
        let r = try await src.client.login(account: account, password: password, otp: otp,
                                           deviceID: Keychain.get(c.secretKey("did")), rememberDevice: remember)
        Keychain.set(c.secretKey("sid"), r.sid)
        if let did = r.deviceID { Keychain.set(c.secretKey("did"), did) }
        c.config.account = account
        c.connected = true
        saveConnections()
        loginDone(c)
    }

    // MARK: - Subsonic, Jellyfin (identifiant + mot de passe)

    /// Vérifie l'adresse et les identifiants ; renvoie les secrets à ranger dans le trousseau.
    /// Subsonic : le mot de passe (jeton salé recalculé à chaque requête) ; Jellyfin : jeton d'accès + utilisateur.
    private func verifyServer(_ kind: SourceKind, url: URL, account: String, password: String, deviceID: String) async throws -> [String: String] {
        switch kind {
        case .subsonic:
            _ = try await SubsonicSource(id: deviceID, baseURL: url, user: account, password: password).ping()
            return ["password": password]
        case .jellyfin:
            let a = try await JellyfinSource.authenticate(baseURL: url, user: account, password: password, deviceID: deviceID)
            return ["token": a.token, "user": a.userID]
        default:
            throw SourceError.unsupported
        }
    }

    func createServer(_ kind: SourceKind, name: String, url: URL, account: String, password: String) async throws {
        let cfg = SourceConfig(kind: kind, name: name.trimmingCharacters(in: .whitespaces), url: url.absoluteString, account: account)
        do {
            for (k, v) in try await verifyServer(kind, url: url, account: account, password: password, deviceID: cfg.id) {
                Keychain.set("\(cfg.id).\(k)", v)
            }
        } catch SourceError.needsLogin { throw SourceError.message(tr("Identifiant ou mot de passe incorrect.")) }
        addConnection(Connection(config: cfg))
    }

    func loginServer(_ c: Connection, account: String, password: String) async throws {
        guard let url = URL(string: c.config.url) else { throw SourceError.message(tr("Adresse invalide")) }
        do {
            for (k, v) in try await verifyServer(c.kind, url: url, account: account, password: password, deviceID: c.id) {
                Keychain.set(c.secretKey(k), v)
            }
        } catch SourceError.needsLogin { throw SourceError.message(tr("Identifiant ou mot de passe incorrect.")) }
        c.config.account = account
        c.rebuild()
        saveConnections()
        loginDone(c)
    }


    /// Nouvelle connexion Audio Station : adresse vérifiée, connexion (code à 6 chiffres si demandé), puis ajout.
    func createAudioStation(name: String, url: URL, account: String, password: String, otp: String?, remember: Bool) async throws {
        let client = AudioStationClient(baseURL: url)
        try await client.check()
        let r = try await client.login(account: account, password: password, otp: otp, deviceID: nil, rememberDevice: remember)
        let cfg = SourceConfig(kind: .audioStation, name: name.trimmingCharacters(in: .whitespaces), url: url.absoluteString, account: account)
        Keychain.set("\(cfg.id).sid", r.sid)
        if let did = r.deviceID { Keychain.set("\(cfg.id).did", did) }
        addConnection(Connection(config: cfg))
    }

    func loginDone(_ c: Connection) {
        sheet = nil
        show(tr("Connecté à « {0} »", c.name))
        stack.forEach { $0.refresh() }
        let a = afterLogin; afterLogin = nil
        a?()
        warmConnections()
    }

    func logout(_ c: Connection) {
        if let src = c.source as? AudioStationSource { Task { await src.client.logout() } }
        c.forgetSecrets()
        c.connected = false
        dataCache.clear()
        show(tr("Déconnecté de « {0} »", c.name))
        stack.forEach { $0.refresh() }
    }

    /// Nouvelle connexion (déjà testée) ajoutée en fin de liste.
    func addConnection(_ c: Connection) {
        connections.append(c)
        saveConnections()
        sheet = nil
        show(tr("« {0} » ajoutée à l'accueil", c.name))
        stack.forEach { $0.refresh() }
    }

    func removeConnection(_ c: Connection, deleteFiles: Bool = false) {
        if c.kind == .local, deleteFiles { local.deleteAll() }
        if let src = c.source as? AudioStationSource { Task { await src.client.logout() } }
        c.forgetSecrets()
        connections.removeAll { $0.id == c.id }
        removeFavorites(of: c.id)
        offline.removeSource(c.id)
        settings.playlistOrders = settings.playlistOrders.filter { !$0.key.hasPrefix(c.id + "|") }
        saveConnections()
        dataCache.clear()
        show(tr("« {0} » supprimée", c.name))
    }

    func moveConnectionUp(_ c: Connection) {
        guard let i = connections.firstIndex(where: { $0.id == c.id }), i > 0 else { return }
        connections.swapAt(i, i - 1)
        saveConnections()
        show(tr("Ordre enregistré"))
    }

    /// Nouvelle adresse (vérifiée avant) ; la session est oubliée si l'adresse change.
    func setAddress(_ c: Connection, _ url: URL) async throws {
        if c.kind == .audioStation { try await AudioStationClient(baseURL: url).check() }
        let same = url.absoluteString == c.config.url
        if !same { Keychain.set(c.secretKey("sid"), nil); Keychain.set(c.secretKey("token"), nil) }
        c.config.url = url.absoluteString
        c.rebuild()
        saveConnections()
        sheet = nil
        show(c.connected ? tr("Adresse enregistrée") : tr("Adresse enregistrée — reconnectez-vous"))
        stack.forEach { $0.refresh() }
    }

    /// Synology Audio Station : espace personnel seulement, ou personnel et partagé.
    func setPersonalOnly(_ c: Connection, _ on: Bool) {
        c.config.library = on ? "personal" : nil
        c.rebuild()
        saveConnections()
        dataCache.clear()                      // listes déjà vues : recalculées avec le nouveau filtre
        show(on ? tr("« {0} » : espace personnel seulement", c.name) : tr("« {0} » : espaces personnel et partagé", c.name))
        refreshAll()
    }

    func rename(_ c: Connection, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        c.config.name = n
        saveConnections()
        sheet = nil
        stack.forEach { $0.title = $0.sourceID == c.id && $0.isSourceRoot ? n : $0.title; $0.refresh() }
    }
}
#endif
