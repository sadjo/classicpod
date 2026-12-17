import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Client de l'API web de DSM pour Audio Station (https://<NAS>/webapi/…).
// Chemins et versions découverts par SYNO.API.Info ; session « AudioStation » (paramètre _sid).

/// Journal de diagnostic (erreurs de l'API, sans la session) : branché par l'app sur le journal système.
public enum AudioStationLog {
    nonisolated(unsafe) public static var write: (String) -> Void = { _ in }
}

public enum AudioStationError: Error, LocalizedError, Equatable, Sendable {
    /// Code de vérification (double authentification) demandé.
    case otpRequired
    case wrongOTP
    case wrongCredentials
    case accountDisabled
    case permissionDenied
    case ipBlocked
    /// Session expirée ou inconnue : reconnexion nécessaire.
    case notLoggedIn
    case badAddress
    case http(Int)
    case api(api: String, code: Int)
    case network(String)
    case timeout
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .otpRequired: tr("Code de vérification demandé.")
        case .wrongOTP: tr("Code de vérification incorrect.")
        case .wrongCredentials: tr("Identifiant ou mot de passe incorrect.")
        case .accountDisabled: tr("Ce compte DSM est désactivé.")
        case .permissionDenied: tr("Ce compte n'a pas accès à Audio Station.")
        case .ipBlocked: tr("Adresse IP bloquée par DSM (trop d'échecs).")
        case .notLoggedIn: tr("Session expirée : reconnexion nécessaire.")
        case .badAddress: tr("Adresse du serveur invalide.")
        case .http(let c): tr("Le serveur a répondu HTTP {0}.", c)
        case .api(let api, let code): tr("Erreur {0} de {1}.", code, api)
        case .network(let m): tr("Réseau : {0}", m)
        case .timeout: tr("Le serveur ne répond pas à temps.")
        case .decoding(let m): tr("Réponse inattendue : {0}", m)
        }
    }

    /// Codes d'erreur de SYNO.API.Auth.
    static func auth(_ code: Int) -> AudioStationError {
        switch code {
        case 400: .wrongCredentials
        case 401: .accountDisabled
        case 402: .permissionDenied
        case 403, 406: .otpRequired
        case 404: .wrongOTP
        case 407: .ipBlocked
        default: .api(api: "SYNO.API.Auth", code: code)
        }
    }
}

/// Qualité de diffusion.
public enum StreamQuality: String, CaseIterable, Codable, Sendable {
    case original, mp3_320, mp3_192, mp3_128
    public var label: String {
        switch self {
        case .original: tr("Original")
        case .mp3_320: "MP3 320"
        case .mp3_192: "MP3 192"
        case .mp3_128: "MP3 128"
        }
    }
    var bitrate: Int? {
        switch self {
        case .original: nil
        case .mp3_320: 320_000
        case .mp3_192: 192_000
        case .mp3_128: 128_000
        }
    }
}

public struct LoginResult: Sendable {
    public var sid: String
    /// Jeton d'appareil (« Se souvenir de cet iPhone ») : évite le code à 6 chiffres aux connexions suivantes.
    public var deviceID: String?
}

struct Envelope<T: Decodable>: Decodable {
    var success: Bool
    var data: T?
    var error: ErrorBody?
    struct ErrorBody: Decodable { var code: Int }
}

struct Empty: Decodable {}

public actor AudioStationClient {
    public let baseURL: URL
    public private(set) var sid: String?
    private var apis: [String: (path: String, max: Int)] = [:]
    private let session: URLSession
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    /// Bibliothèque interrogée : "all" = personnelle + partagée.
    public var library = "all"

    public init(baseURL: URL, sid: String? = nil, library: String = "all", session: URLSession = .shared) {
        self.baseURL = baseURL
        self.sid = sid
        self.library = library
        self.session = session
    }

    /// Normalise une adresse saisie : https:// ajouté si absent, barre finale retirée.
    /// http:// n'est accepté que pour une adresse locale (192.168.x.x, 10.x.x.x, 172.16-31.x.x, *.local, localhost).
    public static func normalize(_ raw: String) -> URL? {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while v.hasSuffix("/") { v.removeLast() }
        if v.isEmpty { return nil }
        if !v.lowercased().hasPrefix("http://") && !v.lowercased().hasPrefix("https://") { v = "https://" + v }
        guard let url = URL(string: v), let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        if url.scheme?.lowercased() == "http" && !isLocal(host) { return nil }
        return url
    }

    public static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }

    // MARK: - Découverte des API

    /// Interroge SYNO.API.Info (public) : chemins et versions de SYNO.API.Auth et SYNO.AudioStation.*.
    public func discover() async throws {
        if !apis.isEmpty { return }
        struct Info: Decodable { var path: String; var maxVersion: Int }
        let url = try makeURL(path: "query.cgi", query: [
            "api": "SYNO.API.Info", "version": "1", "method": "query",
            "query": "SYNO.API.Auth,SYNO.AudioStation.",
        ])
        // Les noms d'API contiennent des points : pas de conversion snake_case sur les clés du dictionnaire.
        let raw: [String: Info] = try await fetch(url, decoder: JSONDecoder(), api: "SYNO.API.Info", snakeKeys: true)
        apis = raw.mapValues { ($0.path, $0.maxVersion) }
        if apis["SYNO.AudioStation.Song"] == nil {
            throw AudioStationError.decoding(tr("Audio Station n'est pas installé sur ce NAS"))
        }
    }

    /// Ouvre (ou garde ouverte) la connexion HTTPS : requête légère, résultat ignoré.
    public func warmUp() async {
        guard let url = try? makeURL(path: "query.cgi", query: ["api": "SYNO.API.Info", "version": "1", "method": "query", "query": "SYNO.API.Auth"]) else { return }
        var req = URLRequest(url: url); req.timeoutInterval = 10
        _ = try? await session.data(for: req)
    }

    /// Vérifie qu'une adresse répond comme un DSM avec Audio Station (sans connexion).
    public func check() async throws { apis = [:]; try await discover() }

    // MARK: - Connexion

    public func login(account: String, password: String, otp: String? = nil,
                      deviceID: String? = nil, rememberDevice: Bool = true,
                      deviceName: String = "ClassicPod (iPhone)") async throws -> LoginResult {
        try await discover()
        let auth = apis["SYNO.API.Auth"] ?? ("entry.cgi", 6)
        var form: [String: String] = [
            "api": "SYNO.API.Auth", "version": String(min(auth.max, 6)), "method": "login",
            "account": account, "passwd": password, "session": "AudioStation", "format": "sid",
        ]
        if let otp, !otp.isEmpty {
            form["otp_code"] = otp
            if rememberDevice { form["enable_device_token"] = "yes"; form["device_name"] = deviceName }
        }
        if let deviceID, !deviceID.isEmpty { form["device_id"] = deviceID; form["device_name"] = deviceName }

        var req = URLRequest(url: try makeURL(path: auth.path, query: [:]))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(Self.formEncode(form).utf8)

        struct LoginData: Decodable { var sid: String; var did: String?; var deviceId: String? }
        let data = try await send(req)
        let env: Envelope<LoginData>
        do { env = try decoder.decode(Envelope<LoginData>.self, from: data) }
        catch { throw AudioStationError.decoding(String(describing: error)) }
        guard env.success, let d = env.data else { throw AudioStationError.auth(env.error?.code ?? 0) }
        sid = d.sid
        return LoginResult(sid: d.sid, deviceID: d.did ?? d.deviceId ?? deviceID)
    }

    public func logout() async {
        guard sid != nil else { return }
        let auth = apis["SYNO.API.Auth"] ?? ("entry.cgi", 6)
        if let url = try? makeURL(path: auth.path, query: ["api": "SYNO.API.Auth", "version": "6", "method": "logout",
                                                          "session": "AudioStation", "_sid": sid ?? ""]) {
            _ = try? await session.data(from: url)
        }
        sid = nil
    }

    public func setSID(_ sid: String?) { self.sid = sid }

    // MARK: - Bibliothèque

    public func artists(offset: Int = 0, limit: Int = 5000) async throws -> Page<Artist> {
        struct R: Decodable { var artists: [Artist]; var offset: Int?; var total: Int? }
        let r: R = try await call("SYNO.AudioStation.Artist", "list", [
            "library": library, "offset": "\(offset)", "limit": "\(limit)", "sort_by": "name", "sort_direction": "ASC",
        ])
        return Page(items: r.artists, offset: r.offset ?? offset, total: r.total ?? r.artists.count)
    }

    public func albums(artist: String? = nil, genre: String? = nil, offset: Int = 0, limit: Int = 5000,
                       sortBy: String = "name") async throws -> Page<Album> {
        struct R: Decodable { var albums: [Album]; var offset: Int?; var total: Int? }
        var p = ["library": library, "offset": "\(offset)", "limit": "\(limit)", "sort_by": sortBy, "sort_direction": "ASC"]
        if let artist { p["artist"] = artist }
        if let genre { p["genre"] = genre }
        let r: R = try await call("SYNO.AudioStation.Album", "list", p)
        return Page(items: r.albums, offset: r.offset ?? offset, total: r.total ?? r.albums.count)
    }

    public func genres(offset: Int = 0, limit: Int = 5000) async throws -> Page<Genre> {
        struct R: Decodable { var genres: [Genre]; var offset: Int?; var total: Int? }
        let r: R = try await call("SYNO.AudioStation.Genre", "list", [
            "library": library, "offset": "\(offset)", "limit": "\(limit)", "sort_by": "name", "sort_direction": "ASC",
        ])
        return Page(items: r.genres, offset: r.offset ?? offset, total: r.total ?? r.genres.count)
    }

    static let songAdditional = "song_tag,song_audio,song_rating"

    /// Morceaux, filtrés par album (+ artiste de l'album), artiste ou genre.
    public func songs(album: Album? = nil, artist: String? = nil, genre: String? = nil,
                      offset: Int = 0, limit: Int = 5000) async throws -> Page<Song> {
        struct R: Decodable { var songs: [Song]; var offset: Int?; var total: Int? }
        var p = ["library": library, "offset": "\(offset)", "limit": "\(limit)", "additional": Self.songAdditional]
        if let album {
            p["album"] = album.name
            if !album.mainArtist.isEmpty { p["album_artist"] = album.mainArtist }
            p["sort_by"] = "track"; p["sort_direction"] = "ASC"
        } else {
            p["sort_by"] = "title"; p["sort_direction"] = "ASC"
        }
        if let artist { p["artist"] = artist }
        if let genre { p["genre"] = genre }
        let r: R = try await call("SYNO.AudioStation.Song", "list", p)
        var songs = r.songs
        if album != nil { songs.sort { ($0.disc, $0.track, $0.displayTitle) < ($1.disc, $1.track, $1.displayTitle) } }
        return Page(items: songs, offset: r.offset ?? offset, total: r.total ?? r.songs.count)
    }

    public func playlists() async throws -> [Playlist] {
        struct R: Decodable { var playlists: [Playlist] }
        let r: R = try await call("SYNO.AudioStation.Playlist", "list", [
            "library": library, "offset": "0", "limit": "5000",
        ])
        // Liste prédéfinie __SYNO_AUDIO_SHARED_SONGS__ : nom affiché par Audio Station (texte « shared_songs_playlist »).
        return r.playlists.map { p in
            var p = p
            if p.isPredefined { p.name = tr("Morceaux partagés") }
            return p
        }
    }

    public func playlist(id: String) async throws -> Playlist {
        struct R: Decodable { var playlists: [Playlist] }
        let r: R = try await call("SYNO.AudioStation.Playlist", "getinfo", [
            "library": library, "id": id, "additional": "songs,songs_song_tag,songs_song_audio,songs_song_rating",
            "songs_offset": "0", "songs_limit": "5000",
        ])
        guard let p = r.playlists.first else { throw AudioStationError.decoding("playlist \(id) introuvable") }
        return p
    }

    /// Supprime une playlist d'Audio Station (les morceaux ne sont pas touchés).
    public func deletePlaylist(id: String) async throws {
        let _: Empty = try await call("SYNO.AudioStation.Playlist", "delete", ["id": id])
    }

    public func search(_ keyword: String) async throws -> SearchResult {
        struct R: Decodable { var artists: [Artist]?; var albums: [Album]?; var songs: [Song]? }
        let r: R = try await call("SYNO.AudioStation.Search", "list", [
            "library": library, "keyword": keyword, "offset": "0", "limit": "100",
            "additional": Self.songAdditional, "sort_by": "title", "sort_direction": "ASC",
        ])
        return SearchResult(artists: r.artists ?? [], albums: r.albums ?? [], songs: r.songs ?? [])
    }

    /// Note de 0 à 5.
    public func setRating(songID: String, rating: Int) async throws {
        let _: Empty = try await call("SYNO.AudioStation.Song", "setrating", ["id": songID, "rating": "\(rating)"])
    }

    // MARK: - Adresses de lecture et pochettes (le _sid est dans l'URL : AVPlayer et AsyncImage n'ont rien à ajouter)

    public func streamURL(songID: String, quality: StreamQuality) async throws -> URL {
        try await discover()
        guard let sid else { throw AudioStationError.notLoggedIn }
        let a = apis["SYNO.AudioStation.Stream"] ?? ("AudioStation/stream.cgi", 2)
        var q = ["api": "SYNO.AudioStation.Stream", "version": String(min(a.max, 2)), "id": songID, "_sid": sid]
        if let br = quality.bitrate {
            q["method"] = "transcode"; q["format"] = "mp3"; q["bitrate"] = "\(br)"
        } else {
            q["method"] = "stream"
        }
        // Le suffixe « /0.mp3 » aide AVPlayer à reconnaître un flux audio.
        return try makeURL(path: a.path + "/0.mp3", query: q)
    }

    public func songCoverURL(songID: String) async throws -> URL {
        try await discover()
        let a = apis["SYNO.AudioStation.Cover"] ?? ("AudioStation/cover.cgi", 3)
        return try makeURL(path: a.path, query: ["api": "SYNO.AudioStation.Cover", "version": String(min(a.max, 3)),
                                                 "method": "getsongcover", "id": songID, "_sid": sid ?? ""])
    }

    public func albumCoverURL(_ album: Album) async throws -> URL {
        try await discover()
        let a = apis["SYNO.AudioStation.Cover"] ?? ("AudioStation/cover.cgi", 3)
        return try makeURL(path: a.path, query: ["api": "SYNO.AudioStation.Cover", "version": String(min(a.max, 3)),
                                                 "method": "getcover", "album_name": album.name,
                                                 "album_artist_name": album.mainArtist, "_sid": sid ?? ""])
    }

    /// Image d'un artiste (si Audio Station en a une ; sinon la réponse n'est pas une image).
    public func artistCoverURL(_ name: String) async throws -> URL {
        try await discover()
        let a = apis["SYNO.AudioStation.Cover"] ?? ("AudioStation/cover.cgi", 3)
        return try makeURL(path: a.path, query: ["api": "SYNO.AudioStation.Cover", "version": String(min(a.max, 3)),
                                                 "method": "getcover", "artist_name": name, "_sid": sid ?? ""])
    }

    /// Télécharge une image ; nil si la réponse n'est pas une image (pas de pochette).
    public func imageData(_ url: URL) async -> Data? {
        var req = URLRequest(url: url); req.timeoutInterval = 12
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("image"), data.count > 200 else { return nil }
        return data
    }

    // MARK: - Mécanique

    func call<T: Decodable>(_ api: String, _ method: String, _ params: [String: String]) async throws -> T {
        try await discover()
        guard let sid else { throw AudioStationError.notLoggedIn }
        let a = apis[api] ?? ("entry.cgi", 1)
        var q = params
        q["api"] = api; q["method"] = method; q["version"] = String(a.max); q["_sid"] = sid
        return try await fetch(try makeURL(path: a.path, query: q), decoder: decoder, api: api)
    }

    private func fetch<T: Decodable>(_ url: URL, decoder: JSONDecoder, api: String, snakeKeys: Bool = false) async throws -> T {
        let data = try await send(URLRequest(url: url))
        let dec: JSONDecoder
        if snakeKeys {
            // SYNO.API.Info : clés de dictionnaire à garder telles quelles, mais champs internes en snake_case.
            dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
        } else { dec = decoder }
        let env: Envelope<T>
        do { env = try dec.decode(Envelope<T>.self, from: data) }
        catch { throw AudioStationError.decoding("\(api) : \(error)") }
        guard env.success else {
            let code = env.error?.code ?? 0
            if [105, 106, 107, 119].contains(code) { sid = nil; throw AudioStationError.notLoggedIn }
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .filter { $0.name != "_sid" }.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&") ?? ""
            AudioStationLog.write("erreur \(code) : \(url.path) ? \(q)")
            throw AudioStationError.api(api: api, code: code)
        }
        if let d = env.data { return d }
        if let e = Empty() as? T { return e }
        throw AudioStationError.decoding("\(api) : réponse sans données")
    }

    private func send(_ req: URLRequest) async throws -> Data {
        var req = req
        req.timeoutInterval = 12
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch let e as URLError where e.code == .timedOut { throw AudioStationError.timeout }
        catch { throw AudioStationError.network(error.localizedDescription) }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AudioStationError.http(http.statusCode)
        }
        return data
    }

    func makeURL(path: String, query: [String: String]) throws -> URL {
        guard var c = URLComponents(url: baseURL.appendingPathComponent("webapi/" + path), resolvingAgainstBaseURL: false)
        else { throw AudioStationError.badAddress }
        if !query.isEmpty {
            c.percentEncodedQuery = Self.formEncode(query)
        }
        guard let url = c.url else { throw AudioStationError.badAddress }
        return url
    }

    /// Encodage application/x-www-form-urlencoded, clés triées (stable pour les tests).
    static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.sorted { $0.key < $1.key }.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
    }
}
