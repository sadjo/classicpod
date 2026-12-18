import Foundation

// Modèle commun à toutes les connexions (Synology Audio Station, Deezer, Subsonic, Jellyfin, fichiers de l'iPhone) :
// l'app ne connaît que ces types et le protocole MusicSource ; chaque service a son adaptateur.

/// Type de connexion.
public enum SourceKind: String, Codable, CaseIterable, Sendable {
    case audioStation, deezer, subsonic, jellyfin, spotify, local

    public var label: String {
        switch self {
        case .audioStation: "Synology Audio Station"
        case .deezer: "Deezer"
        case .subsonic: "Subsonic / OpenSubsonic"
        case .jellyfin: "Jellyfin / Emby"
        case .spotify: "Spotify"
        case .local: tr("Mes fichiers")
        }
    }
    /// Pastille courte (listes de la vue unifiée).
    public var badge: String {
        switch self {
        case .audioStation: "SYNOLOGY"; case .deezer: "DEEZER"; case .subsonic: "SUBSONIC"; case .jellyfin: "JELLYFIN"; case .spotify: "SPOTIFY"; case .local: "IPHONE"
        }
    }
}

/// Réglages d'une connexion (sans secret : identifiants dans le trousseau, clés « <id>.<nom> »).
public struct SourceConfig: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: SourceKind
    public var name: String
    public var url: String
    public var account: String
    /// Spotify : identifiant de l'app créée par l'utilisateur (developer.spotify.com), pas un secret.
    public var clientID: String?
    /// Synology Audio Station : bibliothèques affichées, « personal » = espace personnel seulement (nil = perso et partagé).
    public var library: String?

    public init(id: String = UUID().uuidString, kind: SourceKind, name: String, url: String = "", account: String = "") {
        self.id = id; self.kind = kind; self.name = name; self.url = url; self.account = account
    }
}

/// Identifiant d'un élément : connexion + identifiant propre au service.
public struct ItemID: Hashable, Codable, Sendable {
    public var source: String
    public var raw: String
    public init(source: String, raw: String) { self.source = source; self.raw = raw }
    public var key: String { source + "|" + raw }
}

/// Image d'un album, d'un artiste, d'un titre ou d'une playlist. `url` : adresse publique directe si le service en donne.
public struct CoverRef: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case album, artist, track, playlist }
    public var source: String
    public var kind: Kind
    public var id: String
    public var label: String
    public var url: URL?

    public init(source: String, kind: Kind, id: String, label: String, url: URL? = nil) {
        self.source = source; self.kind = kind; self.id = id; self.label = label; self.url = url
    }
    // Identité : connexion + type + identifiant (le libellé et l'adresse ne comptent pas).
    public static func == (a: CoverRef, b: CoverRef) -> Bool { a.source == b.source && a.kind == b.kind && a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(source); h.combine(kind); h.combine(id) }
    public var cacheKey: String { "\(source)|\(kind.rawValue)|\(id)" }
}

public struct ArtistItem: Codable, Hashable, Sendable {
    public var id: ItemID
    public var name: String
    public var cover: CoverRef?
    public init(id: ItemID, name: String, cover: CoverRef? = nil) { self.id = id; self.name = name; self.cover = cover }
    public var displayName: String { name.isEmpty ? tr("Artiste inconnu") : name }
}

public struct AlbumItem: Codable, Hashable, Sendable {
    public var id: ItemID
    public var title: String
    public var artist: String
    public var year: Int?
    public var cover: CoverRef?
    public init(id: ItemID, title: String, artist: String, year: Int? = nil, cover: CoverRef? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.year = year; self.cover = cover
    }
    public var displayTitle: String { title.isEmpty ? tr("Album inconnu") : title }
}

public struct GenreItem: Codable, Hashable, Sendable {
    public var id: ItemID
    public var name: String
    public init(id: ItemID, name: String) { self.id = id; self.name = name }
    public var displayName: String { name.isEmpty ? tr("Genre inconnu") : name }
}

public struct Track: Codable, Hashable, Identifiable, Sendable {
    public var id: ItemID
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var track: Int
    public var disc: Int
    public var duration: Int
    public var rating: Int?
    public var cover: CoverRef?
    /// Contenu explicite (Spotify) : badge « E » obligatoire dans certains pays.
    public var explicit: Bool?

    public init(id: ItemID, title: String, artist: String = "", album: String = "", albumArtist: String = "",
                track: Int = 0, disc: Int = 0, duration: Int = 0, rating: Int? = nil, cover: CoverRef? = nil, explicit: Bool? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist
        self.track = track; self.disc = disc; self.duration = duration; self.rating = rating; self.cover = cover
        self.explicit = explicit
    }
    public var displayTitle: String { title.isEmpty ? tr("Sans titre") : title }
}

public struct PlaylistItem: Codable, Hashable, Sendable {
    public var id: ItemID
    public var name: String
    public var count: Int?
    /// Pastille : PERSO, PARTAGÉE, AUTO, SYNO…
    public var badge: String?
    public var canDelete: Bool
    /// Raison affichée si la playlist ne peut pas être supprimée.
    public var lockedReason: String?
    public var cover: CoverRef?

    public init(id: ItemID, name: String, count: Int? = nil, badge: String? = nil, canDelete: Bool = true,
                lockedReason: String? = nil, cover: CoverRef? = nil) {
        self.id = id; self.name = name; self.count = count; self.badge = badge; self.canDelete = canDelete
        self.lockedReason = lockedReason; self.cover = cover
    }
}

public struct SearchResults: Codable, Sendable {
    public var artists: [ArtistItem] = []
    public var albums: [AlbumItem] = []
    public var tracks: [Track] = []
    public init(artists: [ArtistItem] = [], albums: [AlbumItem] = [], tracks: [Track] = []) {
        self.artists = artists; self.albums = albums; self.tracks = tracks
    }
    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && tracks.isEmpty }
}

/// Comment lire un titre.
public enum StreamSource: Sendable {
    /// Flux HTTP(S), avec en-têtes éventuels.
    case http(URL, headers: [String: String] = [:])
    /// Fichier sur l'iPhone (gardé hors ligne, importé).
    case file(URL)
    /// Flux chiffré, déchiffré pendant la lecture (édition personnelle) ; keyID = clé du titre.
    case encrypted(URL, keyID: String)
    /// Lecture confiée à une autre app, pilotée à distance (Spotify : URI du titre).
    case remote(String)
}

public enum SourceError: Error, LocalizedError, Equatable, Sendable {
    /// Identifiants absents, refusés ou expirés : se (re)connecter.
    case needsLogin
    case unsupported
    case message(String)
    /// Aucune réponse : réseau coupé, adresse fausse, serveur arrêté.
    case unreachable(String)
    /// Le serveur n'a pas répondu dans le délai.
    case timeout
    /// Le serveur répond mais échoue (HTTP 5xx…).
    case server(Int)
    /// Trop de demandes : le service ralentit le client (HTTP 429).
    case rateLimited
    /// Titre jamais lisible par l'app (ex. MP3 importé dans Deezer) : on le saute sans attendre, sans le télécharger.
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .needsLogin: tr("Identifiants refusés : reconnexion nécessaire.")
        case .unsupported: tr("Non disponible pour ce service.")
        case .message(let m): m
        case .unreachable(let m): m.isEmpty ? tr("Serveur injoignable.") : tr("Serveur injoignable ({0}).", m)
        case .timeout: tr("Le serveur ne répond pas à temps.")
        case .server(let c): tr("Erreur du serveur (HTTP {0}).", c)
        case .rateLimited: tr("Trop de demandes : le service ralentit (HTTP 429).")
        case .unavailable(let m): m
        }
    }

    /// Problème de réseau (relance automatique possible, liste gardée affichée).
    public var isNetwork: Bool {
        switch self { case .unreachable, .timeout, .server: true; default: false }
    }

    /// Erreur réseau de URLSession → erreur commune.
    public static func network(_ error: Error) -> SourceError {
        if let e = error as? SourceError { return e }
        guard let u = error as? URLError else { return .unreachable(error.localizedDescription) }
        switch u.code {
        case .timedOut: return .timeout
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return .unreachable(tr("pas de réseau"))
        case .cannotFindHost, .dnsLookupFailed: return .unreachable(tr("adresse inconnue"))
        case .cannotConnectToHost: return .unreachable(tr("connexion refusée"))
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate: return .unreachable(tr("certificat"))
        default: return .unreachable(u.localizedDescription)
        }
    }

    /// Statut HTTP → erreur commune (nil si succès).
    public static func http(_ code: Int) -> SourceError? {
        switch code {
        case 200..<300: nil
        case 401, 403: .needsLogin
        case 429: .rateLimited
        case 500...: .server(code)
        default: .message(tr("Réponse inattendue du serveur (HTTP {0}).", code))
        }
    }
}

/// Une connexion musicale. Toutes offrent les mêmes écrans : artistes, albums, morceaux, playlists, recherche,
/// lecture et pochettes ; le reste (genres, notes, suppression de playlist) dépend du service.
public protocol MusicSource: AnyObject, Sendable {
    var id: String { get }
    var kind: SourceKind { get }
    var hasGenres: Bool { get }
    var canRate: Bool { get }

    func artists() async throws -> [ArtistItem]
    /// Albums, éventuellement d'un artiste ou d'un genre.
    func albums(artist: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem]
    func tracks(album: AlbumItem) async throws -> [Track]
    /// Morceaux d'un artiste, d'un genre, ou tous (nil, nil).
    func tracks(artist: ArtistItem?, genre: GenreItem?) async throws -> [Track]
    func genres() async throws -> [GenreItem]
    func playlists() async throws -> [PlaylistItem]
    func tracks(playlist: PlaylistItem) async throws -> [Track]
    func search(_ query: String) async throws -> SearchResults
    func stream(_ track: Track, quality: StreamQuality) async throws -> StreamSource
    /// Adresses à essayer, dans l'ordre, pour une image.
    func coverURLs(_ cover: CoverRef) async -> [URL]
    func setRating(_ track: Track, _ rating: Int) async throws
    func deletePlaylist(_ playlist: PlaylistItem) async throws
    /// Vérification légère : service joignable et identifiants acceptés.
    func check() async throws
}

public extension MusicSource {
    var hasGenres: Bool { false }
    var canRate: Bool { false }
    func genres() async throws -> [GenreItem] { [] }
    func setRating(_ track: Track, _ rating: Int) async throws { throw SourceError.unsupported }
    func deletePlaylist(_ playlist: PlaylistItem) async throws { throw SourceError.unsupported }
    func check() async throws { _ = try await playlists() }
}

// MARK: - Lecture des réponses JSON (valeurs nombre ou texte selon les services)

/// Objet JSON (dictionnaire non typé) transmis entre tâches.
public struct JSON: @unchecked Sendable {
    public var d: [String: Any]
    public init(_ d: [String: Any]) { self.d = d }
}

func int(_ v: Any?) -> Int? { if let i = v as? Int { return i }; if let s = v as? String { return Int(s) }; return nil }
func str(_ v: Any?) -> String { if let s = v as? String { return s }; if let i = v as? Int { return String(i) }; return "" }
