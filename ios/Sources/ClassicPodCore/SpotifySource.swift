import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Connexion Spotify : API web de Spotify avec l'app créée par l'utilisateur (developer.spotify.com, « Client ID »),
// connexion OAuth avec PKCE (aucun secret dans l'app). Spotify ne fournit pas de flux audio : la lecture est confiée
// à l'app Spotify officielle, pilotée par l'API (Spotify Connect, compte Premium requis) ; ClassicPod affiche l'état.

/// Jetons OAuth de Spotify (renouvelés automatiquement avec le jeton de rafraîchissement).
public actor SpotifyAuth {
    /// Schéma d'adresse de l'app : différent par édition, pour que les deux éditions cohabitent sur un iPhone
    /// (le retour de Spotify revient dans la bonne). À déclarer dans les Redirect URI de l'app Spotify.
    public static let appScheme = "classicpod"
    public static let redirectURI = appScheme + "://spotify"
    /// Accès « Business » accordé par Spotify (app ouverte à tous les comptes) : Spotify proposé dans l'édition
    /// App Store. Tant que c'est faux, seuls le propriétaire et 5 comptes déclarés peuvent se connecter.
    public static let businessAccess = false
    public static let scopes = ["user-library-read", "user-follow-read", "playlist-read-private", "playlist-read-collaborative",
                                "user-read-playback-state", "user-modify-playback-state",
                                "user-read-private", "app-remote-control"]
    /// Client ID de l'app Spotify de l'éditeur (clé « ClassicPodSpotifyClientID » de l'Info.plist, renseignée à la
    /// compilation) : pas de saisie par l'utilisateur. Ce n'est pas un secret (PKCE, aucun Client Secret dans l'app).
    public static var bundledClientID: String? {
        let v = (Bundle.main.object(forInfoDictionaryKey: "ClassicPodSpotifyClientID") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.count >= 20 ? v : nil
    }
    public let clientID: String
    private var access: String?
    private var expiry = Date.distantPast
    public private(set) var refreshToken: String
    /// Appelé quand Spotify renvoie un nouveau jeton de rafraîchissement (à ranger dans le trousseau).
    private let onRefresh: @Sendable (String) -> Void
    private let session: URLSession

    public init(clientID: String, refreshToken: String, session: URLSession = .shared, onRefresh: @escaping @Sendable (String) -> Void = { _ in }) {
        self.clientID = clientID; self.refreshToken = refreshToken; self.session = session; self.onRefresh = onRefresh
    }

    /// Page de connexion de Spotify (défi PKCE S256 calculé par l'app).
    public static func authorizeURL(clientID: String, challenge: String, state: String) -> URL {
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "response_type", value: "code"),
                        URLQueryItem(name: "redirect_uri", value: redirectURI), URLQueryItem(name: "code_challenge_method", value: "S256"),
                        URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "state", value: state),
                        URLQueryItem(name: "scope", value: scopes.joined(separator: " "))]
        return c.url!
    }

    /// Échange le code de retour contre les jetons ; renvoie le jeton de rafraîchissement.
    public static func exchange(code: String, verifier: String, clientID: String, session: URLSession = .shared) async throws -> String {
        let j = try await tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI,
                                        "client_id": clientID, "code_verifier": verifier], session).d
        guard let r = j["refresh_token"] as? String else { throw SourceError.message(tr("Spotify n'a pas renvoyé de jeton.")) }
        return r
    }

    static func tokenRequest(_ form: [String: String], _ session: URLSession) async throws -> JSON {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"; req.timeoutInterval = 12
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.urlQueryAllowed; allowed.remove(charactersIn: "&=+:/ ")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) } catch { throw SourceError.network(error) }
        let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 400 || code == 401 {
            // invalid_grant : jeton révoqué ou expiré ; invalid_client : Client ID faux.
            if str(j["error"]) == "invalid_client" { throw SourceError.message(tr("Client ID Spotify inconnu : vérifiez l'app sur developer.spotify.com.")) }
            throw SourceError.needsLogin
        }
        if let e = SourceError.http(code) { throw e }
        return JSON(j)       // enveloppe Sendable (Swift 6.1 refuse un [String: Any] entre contextes)
    }

    /// Jeton d'accès valide (renouvelé une minute avant son expiration).
    public func token() async throws -> String {
        if let access, Date() < expiry.addingTimeInterval(-60) { return access }
        let j = try await Self.tokenRequest(["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID], session).d
        guard let a = j["access_token"] as? String else { throw SourceError.needsLogin }
        access = a
        expiry = Date().addingTimeInterval(Double(int(j["expires_in"]) ?? 3600))
        if let r = j["refresh_token"] as? String, r != refreshToken { refreshToken = r; onRefresh(r) }
        return a
    }
}

/// Client de l'API web de Spotify.
public final class SpotifyAPI: @unchecked Sendable {
    let auth: SpotifyAuth
    let session: URLSession
    public init(auth: SpotifyAuth, session: URLSession = .shared) { self.auth = auth; self.session = session }

    /// Requête ; renvoie le JSON (vide pour 204). `allow404` : renvoie nil au lieu d'une erreur.
    @discardableResult
    public func request(_ path: String, _ query: [String: String] = [:], method: String = "GET", body: [String: Any]? = nil,
                        retried: Bool = false) async throws -> JSON {
        var c = URLComponents(string: path.hasPrefix("https://") ? path : "https://api.spotify.com/v1/" + path)!
        if !query.isEmpty { c.queryItems = (c.queryItems ?? []) + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: c.url!); req.httpMethod = method; req.timeoutInterval = 12
        req.setValue("Bearer " + (try await auth.token()), forHTTPHeaderField: "Authorization")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        else if method != "GET" { req.httpBody = Data(); req.setValue("0", forHTTPHeaderField: "Content-Length") }
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) } catch { throw SourceError.network(error) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if !path.hasPrefix("me/player") || method != "GET" || code != 200 {
            SpotifyLog.write("\(method) \(c.url?.path ?? path) → HTTP \(code) \(String(data: data.prefix(300), encoding: .utf8) ?? "")")
        }
        if code == 404, let e = j["error"] as? [String: Any], str(e["reason"]) == "NO_ACTIVE_DEVICE" { throw SpotifyError.noActiveDevice }
        if code == 403, let e = j["error"] as? [String: Any], str(e["reason"]) == "PREMIUM_REQUIRED" {
            throw SourceError.message(tr("Spotify : la commande de l'app nécessite un compte Premium."))
        }
        if code == 401 { throw SourceError.needsLogin }
        if code == 429 {
            // Quota de Spotify : une seule nouvelle tentative après le délai demandé (Retry-After, 5 s au plus).
            let wait = Double((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
            if !retried, wait <= 5 {
                try await Task.sleep(for: .seconds(max(1, wait)))
                return try await request(path, query, method: method, body: body, retried: true)
            }
            let delay = wait >= 5400 ? "\(Int((wait / 3600).rounded())) h" : wait >= 120 ? "\(Int((wait / 60).rounded())) min" : "\(Int(wait)) s"
            throw SourceError.message(wait > 5 ? tr("Spotify limite les requêtes de ClassicPod : réessayez dans {0}.", delay)
                                               : tr("Spotify : trop de requêtes, réessayez dans un instant."))
        }
        if !(200..<300).contains(code) {
            let msg = str((j["error"] as? [String: Any])?["message"])
            if code >= 500 { throw SourceError.server(code) }
            throw SourceError.message(tr("Spotify : {0}", msg.isEmpty ? "HTTP \(code)" : msg))
        }
        return JSON(j)
    }

    /// Liste paginée (« items » + « next »), jusqu'à `max` éléments.
    public func paged(_ path: String, _ query: [String: String] = [:], key: String? = nil, max: Int = 2000) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []
        var next: String? = path
        var q = query
        while let n = next, all.count < max {
            let r: [String: Any]
            do { r = try await request(n, q).d }
            catch SourceError.message(let m) where m.contains("Invalid limit") && n == path && q["limit"] != "10" {
                // Plafond abaissé par Spotify (apps au niveau Personal, 2026) : même demande par pages de 10.
                SpotifyLog.write("\(path) : limite \(q["limit"] ?? "?") refusée, nouvel essai par 10")
                q["limit"] = "10"; continue
            }
            let page = key.flatMap { r[$0] as? [String: Any] } ?? r
            all += page["items"] as? [[String: Any]] ?? []
            next = page["next"] as? String
            q = [:]                                   // « next » contient déjà les paramètres
        }
        return all
    }
}

public enum SpotifyError: Error, Equatable { case noActiveDevice }

/// Journal des échanges avec Spotify (branché par l'app sur le journal système, lisible depuis le poste).
public enum SpotifyLog {
    nonisolated(unsafe) public static var write: (String) -> Void = { _ in }
}

/// Connexion Spotify : artistes suivis, albums enregistrés, titres likés, playlists, recherche.
/// Lecture : StreamSource.remote (l'app Spotify joue, ClassicPod la pilote).
public final class SpotifySource: MusicSource, @unchecked Sendable {
    /// Message « quota de Spotify dépassé » (dans la langue de l'interface) : la dernière version gardée sert alors.
    public static func isQuotaMessage(_ text: String) -> Bool {
        if text == tr("Spotify : trop de requêtes, réessayez dans un instant.") { return true }
        let start = tr("Spotify limite les requêtes de ClassicPod : réessayez dans {0}.", "\u{0}").components(separatedBy: "\u{0}")[0]
        return !start.isEmpty && text.hasPrefix(start)
    }

    public let id: String
    public let kind = SourceKind.spotify
    public let api: SpotifyAPI

    public init(id: String, auth: SpotifyAuth) { self.id = id; self.api = SpotifyAPI(auth: auth) }
    /// Client ID de l'app Spotify utilisée par cette connexion (intégré à l'app ou saisi).
    public var clientID: String { api.auth.clientID }
    /// Jeton d'accès (pilotage direct de l'app Spotify par le kit iOS).
    public func accessToken() async throws -> String { try await api.auth.token() }

    static func image(_ v: Any?) -> URL? {
        let imgs = v as? [[String: Any]] ?? []
        // La plus proche de 300 px (les images sont triées de la plus grande à la plus petite).
        let pick = imgs.first { (int($0["width"]) ?? 640) <= 640 } ?? imgs.first
        return pick.flatMap { URL(string: str($0["url"])) }
    }
    func artist(_ a: [String: Any]) -> ArtistItem {
        let name = str(a["name"])
        return ArtistItem(id: ItemID(source: id, raw: str(a["id"])), name: name,
                          cover: CoverRef(source: id, kind: .artist, id: str(a["id"]), label: name, url: Self.image(a["images"])))
    }
    func album(_ a: [String: Any]) -> AlbumItem {
        let title = str(a["name"])
        let artist = (a["artists"] as? [[String: Any]])?.first.map { str($0["name"]) } ?? ""
        return AlbumItem(id: ItemID(source: id, raw: str(a["id"])), title: title, artist: artist,
                         year: Int(str(a["release_date"]).prefix(4)),
                         cover: CoverRef(source: id, kind: .album, id: str(a["id"]), label: title, url: Self.image(a["images"])))
    }
    /// Titre ; `album` : objet album quand la réponse ne le contient pas (titres d'un album).
    func track(_ t: [String: Any], album al: [String: Any]? = nil) -> Track {
        let a = (t["album"] as? [String: Any]) ?? al ?? [:]
        let artists = (t["artists"] as? [[String: Any]] ?? []).map { str($0["name"]) }
        return Track(id: ItemID(source: id, raw: str(t["id"])), title: str(t["name"]), artist: artists.joined(separator: ", "),
                     album: str(a["name"]), albumArtist: artists.first ?? "",
                     track: int(t["track_number"]) ?? 0, disc: int(t["disc_number"]) ?? 0, duration: (int(t["duration_ms"]) ?? 0) / 1000,
                     cover: CoverRef(source: id, kind: .album, id: str(a["id"]), label: str(a["name"]), url: Self.image(a["images"])),
                     explicit: (t["explicit"] as? Bool) == true ? true : nil)
    }
    private func sorted<T>(_ l: [T], _ k: (T) -> String) -> [T] { l.sorted { k($0).localizedCaseInsensitiveCompare(k($1)) == .orderedAscending } }

    public func check() async throws { try await api.request("me") }

    public func artists() async throws -> [ArtistItem] {
        // Artistes suivis : pagination par curseur (« after »).
        var all: [ArtistItem] = []
        var next: String? = "me/following"
        var q = ["type": "artist", "limit": "50"]
        while let n = next, all.count < 2000 {
            let r = (try await api.request(n, q).d["artists"] as? [String: Any]) ?? [:]
            all += (r["items"] as? [[String: Any]] ?? []).map(artist)
            next = r["next"] as? String; q = [:]
        }
        return sorted(all) { $0.name }
    }

    public func albums(artist a: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] {
        if let a {
            // 50 albums au plus (quota de requêtes partagé ; pages de 10 si Spotify refuse 50).
            return try await api.paged("artists/\(a.id.raw)/albums", ["include_groups": "album,single,compilation", "limit": "50"], max: 50)
                .map(album).sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
        return sorted(try await api.paged("me/albums", ["limit": "50"]).compactMap { ($0["album"] as? [String: Any]).map(album) }) { $0.title }
    }

    public func tracks(album a: AlbumItem) async throws -> [Track] {
        let al = try await api.request("albums/\(a.id.raw)").d
        let items = (al["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        var tracks = items.map { track($0, album: al) }
        if let next = (al["tracks"] as? [String: Any])?["next"] as? String {        // album de plus de 50 titres
            tracks += try await api.paged(next).map { track($0, album: al) }
        }
        return tracks
    }

    /// Artiste : ses titres trouvés par la recherche de Spotify (« Top Tracks » supprimé en février 2026), 30 au plus ;
    /// sans filtre : les titres likés.
    public func tracks(artist a: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        if let a {
            var found: [Track] = []
            for offset in stride(from: 0, to: 30, by: 10) {
                let r = (try await api.request("search", ["q": "artist:\"\(a.name)\"", "type": "track", "limit": "10",
                                                          "offset": "\(offset)"]).d["tracks"] as? [String: Any]) ?? [:]
                let items = (r["items"] as? [[String: Any]] ?? [])
                    // Titres de cet artiste seulement (la recherche par nom ramène parfois des homonymes).
                    .filter { t in (t["artists"] as? [[String: Any]] ?? []).contains { str($0["id"]) == a.id.raw } }
                found += items.map { track($0) }
                if (r["next"] as? String) == nil { break }
            }
            return found
        }
        return try await api.paged("me/tracks", ["limit": "50"]).compactMap { ($0["track"] as? [String: Any]).map { track($0) } }
    }

    public func playlists() async throws -> [PlaylistItem] {
        try await api.paged("me/playlists", ["limit": "50"], max: 500).map { p in
            let name = str(p["name"])
            let count = int((p["tracks"] as? [String: Any])?["total"]) ?? int((p["items"] as? [String: Any])?["total"])
            // Playlists créées par Spotify (éditoriales, Daily Mix…) : leur contenu est refusé aux apps tierces.
            let editorial = str((p["owner"] as? [String: Any])?["id"]) == "spotify"
            return PlaylistItem(id: ItemID(source: id, raw: str(p["id"])), name: name, count: count, badge: editorial ? tr("ÉDITO") : "SPOTIFY",
                                canDelete: false,
                                lockedReason: editorial ? Self.editorialMessage : tr("Playlist Spotify : à modifier dans l'app Spotify"),
                                cover: CoverRef(source: id, kind: .playlist, id: str(p["id"]), label: name, url: Self.image(p["images"])))
        }
    }

    public static var editorialMessage: String { tr("Playlist créée par Spotify : son contenu n'est pas accessible aux apps tierces (règle de Spotify). Appui long : l'ouvrir dans l'app Spotify.") }

    public func tracks(playlist p: PlaylistItem) async throws -> [Track] {
        do {
            // Adresse actuelle (2026) ; l'ancienne « /tracks » est refusée aux apps en mode développement.
            do { return try await playlistTracks(p, endpoint: "items") }
            catch SourceError.message(let m) where m.contains("HTTP 404") || m.contains("Forbidden") {
                return try await playlistTracks(p, endpoint: "tracks")
            }
        } catch SourceError.message(let m) where p.badge == tr("ÉDITO") && (m.contains("Forbidden") || m.contains("HTTP 40")) {
            throw SourceError.message(Self.editorialMessage)
        }
    }

    private func playlistTracks(_ p: PlaylistItem, endpoint: String) async throws -> [Track] {
        try await api.paged("playlists/\(p.id.raw)/\(endpoint)", ["limit": "100"], max: 3000).compactMap { e in
            guard let t = (e["item"] as? [String: Any]) ?? (e["track"] as? [String: Any]), str(t["type"]) != "episode", !str(t["id"]).isEmpty
            else { return nil }
            return track(t)
        }
    }

    public func search(_ query: String) async throws -> SearchResults {
        // Recherche : 10 résultats au plus par type depuis février 2026.
        let r = try await api.request("search", ["q": query, "type": "artist,album,track", "limit": "10"]).d
        func items(_ k: String) -> [[String: Any]] { (r[k] as? [String: Any])?["items"] as? [[String: Any]] ?? [] }
        return SearchResults(artists: items("artists").map(artist), albums: items("albums").map(album), tracks: items("tracks").map { track($0) })
    }

    public func stream(_ t: Track, quality: StreamQuality) async throws -> StreamSource { .remote("spotify:track:" + t.id.raw) }

    public func coverURLs(_ cover: CoverRef) async -> [URL] { [] }

    // MARK: - Pilotage de l'app Spotify (Spotify Connect)

    /// État de lecture de l'app Spotify.
    public struct PlaybackState: Sendable {
        public var trackURI: String?
        public var progress: Double
        public var duration: Double
        public var playing: Bool
        public var deviceName: String?
    }

    public func playbackState() async throws -> PlaybackState? {
        let r = try await api.request("me/player").d
        guard !r.isEmpty else { return nil }
        let item = r["item"] as? [String: Any] ?? [:]
        return PlaybackState(trackURI: item["uri"] as? String, progress: Double(int(r["progress_ms"]) ?? 0) / 1000,
                             duration: Double(int(item["duration_ms"]) ?? 0) / 1000, playing: r["is_playing"] as? Bool ?? false,
                             deviceName: (r["device"] as? [String: Any])?["name"] as? String)
    }

    /// Appareils Spotify disponibles (identifiant, nom, type).
    public func devices() async throws -> [(id: String, name: String, type: String, active: Bool)] {
        (try await api.request("me/player/devices").d["devices"] as? [[String: Any]] ?? []).map {
            (str($0["id"]), str($0["name"]), str($0["type"]), $0["is_active"] as? Bool ?? false)
        }
    }

    /// Lance une liste de titres à partir d'une position, sur l'appareil donné (sinon l'appareil actif).
    public func play(uris: [String], offset: Int, positionMs: Int = 0, device: String? = nil) async throws {
        try await api.request("me/player/play", device.map { ["device_id": $0] } ?? [:], method: "PUT",
                              body: ["uris": uris, "offset": ["position": offset], "position_ms": positionMs])
    }
    /// Bascule la lecture vers un appareil (et la lance).
    public func transfer(to device: String) async throws {
        try await api.request("me/player", method: "PUT", body: ["device_ids": [device], "play": true])
    }
    public func resume() async throws { try await api.request("me/player/play", method: "PUT") }
    public func pause() async throws { try await api.request("me/player/pause", method: "PUT") }
    public func next() async throws { try await api.request("me/player/next", method: "POST") }
    public func previous() async throws { try await api.request("me/player/previous", method: "POST") }
    public func seek(_ seconds: Double) async throws {
        try await api.request("me/player/seek", ["position_ms": String(Int(seconds * 1000))], method: "PUT")
    }
    public func setShuffle(_ on: Bool) async throws { try await api.request("me/player/shuffle", ["state": on ? "true" : "false"], method: "PUT") }
    /// off, context (tout), track (titre).
    public func setRepeat(_ mode: String) async throws { try await api.request("me/player/repeat", ["state": mode], method: "PUT") }
}
