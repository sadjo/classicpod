import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Connexion Jellyfin / Emby : connexion par identifiant + mot de passe (AuthenticateByName) → jeton d'accès,
/// puis API REST de la bibliothèque musicale. Le mot de passe n'est pas conservé, seulement le jeton.
public final class JellyfinSource: MusicSource, @unchecked Sendable {
    public let id: String
    public let kind = SourceKind.jellyfin
    public var hasGenres: Bool { true }
    let baseURL: URL
    let token: String
    let userID: String
    let session: URLSession

    public init(id: String, baseURL: URL, token: String, userID: String, session: URLSession = .shared) {
        self.id = id; self.baseURL = baseURL; self.token = token; self.userID = userID; self.session = session
    }

    static func authHeader(deviceID: String, token: String? = nil) -> String {
        var h = #"MediaBrowser Client="ClassicPod", Device="iPhone", DeviceId="\#(deviceID)", Version="2.0""#
        if let token { h += #", Token="\#(token)""# }
        return h
    }

    /// Connexion : renvoie (jeton, identifiant de l'utilisateur).
    public static func authenticate(baseURL: URL, user: String, password: String, deviceID: String,
                                    session: URLSession = .shared) async throws -> (token: String, userID: String) {
        var req = URLRequest(url: baseURL.appendingPathComponent("Users/AuthenticateByName"))
        req.httpMethod = "POST"; req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(authHeader(deviceID: deviceID), forHTTPHeaderField: "Authorization")
        req.setValue(authHeader(deviceID: deviceID), forHTTPHeaderField: "X-Emby-Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["Username": user, "Pw": password])
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch { throw SourceError.network(error) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 400 { throw SourceError.message(tr("Identifiant ou mot de passe incorrect.")) }
        if code >= 500 { throw SourceError.server(code) }
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = j["AccessToken"] as? String, let u = (j["User"] as? [String: Any])?["Id"] as? String else {
            throw SourceError.message(tr("Ce serveur ne répond pas comme Jellyfin ou Emby (HTTP {0}).", code))
        }
        return (t, u)
    }

    // MARK: - Requêtes

    func url(_ path: String, _ params: [String: String] = [:]) -> URL {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        let q = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.queryItems = q.isEmpty ? nil : q
        return c.url!
    }

    func request(_ path: String, _ params: [String: String] = [:], method: String = "GET") async throws -> [String: Any] {
        var req = URLRequest(url: url(path, params)); req.httpMethod = method; req.timeoutInterval = 12
        // Jellyfin 12 : en-tête Authorization « MediaBrowser Token=… » ; Emby et anciens Jellyfin : X-Emby-Token.
        req.setValue(#"MediaBrowser Client="ClassicPod", Token="\#(token)""#, forHTTPHeaderField: "Authorization")
        req.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch { throw SourceError.network(error) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if let e = SourceError.http(code) { throw e }
        if data.isEmpty { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Éléments de la bibliothèque de l'utilisateur.
    func items(_ params: [String: String]) async throws -> [[String: Any]] {
        var p = ["Recursive": "true", "Fields": "ProductionYear,ParentId,SortName", "EnableImageTypes": "Primary"]
        p.merge(params) { $1 }
        return try await request("Users/\(userID)/Items", p)["Items"] as? [[String: Any]] ?? []
    }

    // MARK: - Conversion

    func image(_ itemID: String, _ label: String, _ kind: CoverRef.Kind) -> CoverRef {
        CoverRef(source: id, kind: kind, id: itemID, label: label)
    }
    func artist(_ a: [String: Any]) -> ArtistItem {
        let name = str(a["Name"])
        return ArtistItem(id: ItemID(source: id, raw: str(a["Id"])), name: name, cover: image(str(a["Id"]), name, .artist))
    }
    func album(_ a: [String: Any]) -> AlbumItem {
        let title = str(a["Name"])
        let artist = str(a["AlbumArtist"]).isEmpty ? ((a["Artists"] as? [String])?.first ?? "") : str(a["AlbumArtist"])
        return AlbumItem(id: ItemID(source: id, raw: str(a["Id"])), title: title, artist: artist,
                         year: int(a["ProductionYear"]), cover: image(str(a["Id"]), title, .album))
    }
    func track(_ t: [String: Any]) -> Track {
        let ticks = (t["RunTimeTicks"] as? Int64) ?? Int64(int(t["RunTimeTicks"]) ?? 0)
        let albumID = str(t["AlbumId"])
        return Track(id: ItemID(source: id, raw: str(t["Id"])), title: str(t["Name"]),
                     artist: (t["Artists"] as? [String])?.joined(separator: ", ") ?? str(t["AlbumArtist"]),
                     album: str(t["Album"]), albumArtist: str(t["AlbumArtist"]),
                     track: int(t["IndexNumber"]) ?? 0, disc: int(t["ParentIndexNumber"]) ?? 0, duration: Int(ticks / 10_000_000),
                     cover: image(albumID.isEmpty ? str(t["Id"]) : albumID, str(t["Album"]), albumID.isEmpty ? .track : .album))
    }

    // MARK: - MusicSource

    public func artists() async throws -> [ArtistItem] {
        let r = try await request("Artists/AlbumArtists", ["UserId": userID, "SortBy": "SortName", "Recursive": "true"])
        return (r["Items"] as? [[String: Any]] ?? []).map(artist)
    }

    public func albums(artist a: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] {
        var p = ["IncludeItemTypes": "MusicAlbum", "SortBy": a == nil ? "SortName" : "ProductionYear,SortName",
                 "SortOrder": a == nil ? "Ascending" : "Descending"]
        if let a { p["AlbumArtistIds"] = a.id.raw }
        if let genre { p["GenreIds"] = genre.id.raw }
        return try await items(p).map(album)
    }

    public func tracks(album a: AlbumItem) async throws -> [Track] {
        try await items(["ParentId": a.id.raw, "IncludeItemTypes": "Audio", "SortBy": "ParentIndexNumber,IndexNumber,SortName"]).map(track)
    }

    public func tracks(artist a: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        var p = ["IncludeItemTypes": "Audio", "SortBy": a == nil ? "SortName" : "Album,ParentIndexNumber,IndexNumber", "Limit": "5000"]
        if let a { p["ArtistIds"] = a.id.raw }
        if let genre { p["GenreIds"] = genre.id.raw }
        return try await items(p).map(track)
    }

    public func genres() async throws -> [GenreItem] {
        let r = try await request("MusicGenres", ["UserId": userID, "SortBy": "SortName"])
        return (r["Items"] as? [[String: Any]] ?? []).map { GenreItem(id: ItemID(source: id, raw: str($0["Id"])), name: str($0["Name"])) }
    }

    public func playlists() async throws -> [PlaylistItem] {
        try await items(["IncludeItemTypes": "Playlist", "SortBy": "SortName"]).map { p in
            let name = str(p["Name"])
            return PlaylistItem(id: ItemID(source: id, raw: str(p["Id"])), name: name, count: int(p["ChildCount"]),
                                badge: tr("PERSO"), canDelete: true, cover: image(str(p["Id"]), name, .playlist))
        }
    }

    public func tracks(playlist p: PlaylistItem) async throws -> [Track] {
        let r = try await request("Playlists/\(p.id.raw)/Items", ["UserId": userID])
        return (r["Items"] as? [[String: Any]] ?? []).map(track)
    }

    public func search(_ query: String) async throws -> SearchResults {
        async let artists = request("Artists", ["UserId": userID, "searchTerm": query, "Limit": "20"])
        async let albums = items(["IncludeItemTypes": "MusicAlbum", "searchTerm": query, "Limit": "30"])
        async let tracks = items(["IncludeItemTypes": "Audio", "searchTerm": query, "Limit": "60"])
        return SearchResults(artists: ((try await artists)["Items"] as? [[String: Any]] ?? []).map(artist),
                             albums: try await albums.map(album), tracks: try await tracks.map(track))
    }

    public func stream(_ t: Track, quality: StreamQuality) async throws -> StreamSource {
        var p = ["UserId": userID, "ApiKey": token, "api_key": token, "DeviceId": id, "Container": "mp3,aac,m4a|aac,m4b|aac,flac,alac,wav,ogg",
                 "TranscodingContainer": "mp3", "TranscodingProtocol": "http", "AudioCodec": "mp3"]
        switch quality {
        case .original: p["MaxStreamingBitrate"] = "140000000"
        case .mp3_320: p["MaxStreamingBitrate"] = "320000"
        case .mp3_192: p["MaxStreamingBitrate"] = "192000"
        case .mp3_128: p["MaxStreamingBitrate"] = "128000"
        }
        return .http(url("Audio/\(t.id.raw)/universal", p))
    }

    public func coverURLs(_ c: CoverRef) async -> [URL] {
        // ApiKey : Jellyfin récent ; api_key : Emby et anciens Jellyfin.
        [url("Items/\(c.id)/Images/Primary", ["maxHeight": "500", "quality": "90", "ApiKey": token, "api_key": token])]
    }

    public func check() async throws { _ = try await request("Users/\(userID)") }

    public func deletePlaylist(_ p: PlaylistItem) async throws {
        _ = try await request("Items/\(p.id.raw)", method: "DELETE")
    }
}
