import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Connexion Subsonic / OpenSubsonic (Navidrome, Airsonic, Gonic, Ampache…) : API REST « /rest/*.view » en JSON.
/// Authentification par jeton salé (t = md5(mot de passe + s)) : le mot de passe ne circule jamais en clair.
public final class SubsonicSource: MusicSource, @unchecked Sendable {
    public let id: String
    public let kind = SourceKind.subsonic
    public var hasGenres: Bool { true }
    public var canRate: Bool { true }
    let baseURL: URL
    let user: String
    let password: String
    let session: URLSession

    public init(id: String, baseURL: URL, user: String, password: String, session: URLSession = .shared) {
        self.id = id; self.baseURL = baseURL; self.user = user; self.password = password; self.session = session
    }

    // MARK: - Requêtes

    func url(_ method: String, _ params: [String: String] = [:]) -> URL {
        let salt = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        var c = URLComponents(url: baseURL.appendingPathComponent("rest/\(method).view"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "u", value: user), URLQueryItem(name: "t", value: MD5.hex(password + salt)),
                        URLQueryItem(name: "s", value: salt), URLQueryItem(name: "v", value: "1.16.1"),
                        URLQueryItem(name: "c", value: "ClassicPod"), URLQueryItem(name: "f", value: "json")]
            + params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    func get(_ method: String, _ params: [String: String] = [:]) async throws -> [String: Any] {
        var req = URLRequest(url: url(method, params)); req.timeoutInterval = 12
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch { throw SourceError.network(error) }
        if let h = resp as? HTTPURLResponse, let e = SourceError.http(h.statusCode) { throw e }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = j["subsonic-response"] as? [String: Any] else {
            throw SourceError.message(tr("Ce serveur ne répond pas comme un serveur Subsonic."))
        }
        if str(r["status"]) != "ok" {
            let e = r["error"] as? [String: Any] ?? [:]
            // 40 : identifiants incorrects ; 41 : jeton non accepté ; 44 : clé d'API invalide.
            if [40, 41, 42, 43, 44].contains(int(e["code"]) ?? 0) { throw SourceError.needsLogin }
            throw SourceError.message(tr("Subsonic : {0}", str(e["message"])))
        }
        return r
    }

    /// Vérifie l'adresse et les identifiants ; renvoie le nom et la version du serveur.
    public func ping() async throws -> String {
        let r = try await get("ping")
        let name = str(r["type"]).isEmpty ? "Subsonic" : str(r["type"]).capitalized
        return name + " " + (str(r["serverVersion"]).isEmpty ? str(r["version"]) : str(r["serverVersion"]))
    }

    // MARK: - Conversion

    func coverRef(_ coverArt: Any?, _ label: String, _ kind: CoverRef.Kind) -> CoverRef? {
        let c = str(coverArt)
        return c.isEmpty ? nil : CoverRef(source: id, kind: kind, id: c, label: label)
    }
    func artist(_ a: [String: Any]) -> ArtistItem {
        let name = str(a["name"])
        return ArtistItem(id: ItemID(source: id, raw: str(a["id"])), name: name,
                          cover: coverRef(a["coverArt"] ?? (str(a["id"]).isEmpty ? nil : "ar-" + str(a["id"])), name, .artist))
    }
    func album(_ a: [String: Any]) -> AlbumItem {
        let title = str(a["name"]).isEmpty ? str(a["title"]) : str(a["name"])
        return AlbumItem(id: ItemID(source: id, raw: str(a["id"])), title: title, artist: str(a["artist"]),
                         year: int(a["year"]).flatMap { $0 > 0 ? $0 : nil }, cover: coverRef(a["coverArt"], title, .album))
    }
    func track(_ s: [String: Any]) -> Track {
        Track(id: ItemID(source: id, raw: str(s["id"])), title: str(s["title"]), artist: str(s["artist"]), album: str(s["album"]),
              albumArtist: str(s["displayAlbumArtist"]), track: int(s["track"]) ?? 0, disc: int(s["discNumber"]) ?? 0,
              duration: int(s["duration"]) ?? 0, rating: int(s["userRating"]),
              cover: coverRef(s["coverArt"], str(s["album"]).isEmpty ? str(s["title"]) : str(s["album"]), .album))
    }
    private func list(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }
    private func sorted<T>(_ l: [T], _ k: (T) -> String) -> [T] { l.sorted { k($0).localizedCaseInsensitiveCompare(k($1)) == .orderedAscending } }

    // MARK: - MusicSource

    public func artists() async throws -> [ArtistItem] {
        let r = try await get("getArtists")
        let index = list((r["artists"] as? [String: Any])?["index"])
        return sorted(index.flatMap { list($0["artist"]) }.map(artist)) { $0.name }
    }

    public func albums(artist a: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] {
        if let a {
            let r = try await get("getArtist", ["id": a.id.raw])
            return list((r["artist"] as? [String: Any])?["album"]).map(album).sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
        var all: [AlbumItem] = [], offset = 0
        var params = ["type": genre == nil ? "alphabeticalByName" : "byGenre", "size": "500"]
        if let genre { params["genre"] = genre.id.raw }
        while offset < 20000 {
            params["offset"] = String(offset)
            let page = list((try await get("getAlbumList2", params)["albumList2"] as? [String: Any])?["album"]).map(album)
            all += page
            if page.count < 500 { break }
            offset += 500
        }
        return all
    }

    public func tracks(album a: AlbumItem) async throws -> [Track] {
        let r = try await get("getAlbum", ["id": a.id.raw])
        return list((r["album"] as? [String: Any])?["song"]).map(track)
    }

    /// Artiste : tous ses titres (ses albums, en parallèle) ; genre : getSongsByGenre ; sinon tous les titres.
    public func tracks(artist a: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        if let a {
            let albums = try await albums(artist: a, genre: nil)
            return try await withThrowingTaskGroup(of: (Int, [Track]).self) { g in
                for (i, al) in albums.prefix(60).enumerated() { g.addTask { (i, try await self.tracks(album: al)) } }
                var parts: [(Int, [Track])] = []
                for try await p in g { parts.append(p) }
                return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }
        }
        if let genre {
            return list((try await get("getSongsByGenre", ["genre": genre.id.raw, "count": "500"])["songsByGenre"] as? [String: Any])?["song"]).map(track)
        }
        // Tous les titres : search3 avec une requête vide (Navidrome, OpenSubsonic), par pages.
        var all: [Track] = [], offset = 0
        while offset < 5000 {
            let r = try await get("search3", ["query": "", "songCount": "500", "songOffset": String(offset), "artistCount": "0", "albumCount": "0"])
            let page = list((r["searchResult3"] as? [String: Any])?["song"]).map(track)
            all += page
            if page.count < 500 { break }
            offset += 500
        }
        return sorted(all) { $0.title }
    }

    public func genres() async throws -> [GenreItem] {
        let r = try await get("getGenres")
        return sorted(list((r["genres"] as? [String: Any])?["genre"]).map { g in
            GenreItem(id: ItemID(source: id, raw: str(g["value"])), name: str(g["value"]))
        }) { $0.name }
    }

    public func playlists() async throws -> [PlaylistItem] {
        let r = try await get("getPlaylists")
        return list((r["playlists"] as? [String: Any])?["playlist"]).map { p in
            let name = str(p["name"])
            let mine = str(p["owner"]).isEmpty || str(p["owner"]) == user
            return PlaylistItem(id: ItemID(source: id, raw: str(p["id"])), name: name, count: int(p["songCount"]),
                                badge: mine ? tr("PERSO") : tr("PARTAGÉE"), canDelete: mine,
                                lockedReason: mine ? nil : tr("Playlist d'un autre utilisateur : non supprimable"),
                                cover: coverRef(p["coverArt"], name, .playlist))
        }
    }

    public func tracks(playlist p: PlaylistItem) async throws -> [Track] {
        let r = try await get("getPlaylist", ["id": p.id.raw])
        return list((r["playlist"] as? [String: Any])?["entry"]).map(track)
    }

    public func search(_ query: String) async throws -> SearchResults {
        let r = try await get("search3", ["query": query, "artistCount": "20", "albumCount": "30", "songCount": "60"])
        let s = r["searchResult3"] as? [String: Any] ?? [:]
        return SearchResults(artists: list(s["artist"]).map(artist), albums: list(s["album"]).map(album), tracks: list(s["song"]).map(track))
    }

    public func stream(_ t: Track, quality: StreamQuality) async throws -> StreamSource {
        var p = ["id": t.id.raw]
        switch quality {
        case .original: break
        case .mp3_320: p["format"] = "mp3"; p["maxBitRate"] = "320"
        case .mp3_192: p["format"] = "mp3"; p["maxBitRate"] = "192"
        case .mp3_128: p["format"] = "mp3"; p["maxBitRate"] = "128"
        }
        return .http(url("stream", p))
    }

    public func coverURLs(_ c: CoverRef) async -> [URL] { [url("getCoverArt", ["id": c.id, "size": "500"])] }

    public func check() async throws { _ = try await ping() }

    public func setRating(_ t: Track, _ rating: Int) async throws {
        _ = try await get("setRating", ["id": t.id.raw, "rating": String(rating)])
    }

    public func deletePlaylist(_ p: PlaylistItem) async throws {
        guard p.canDelete else { throw SourceError.message(p.lockedReason ?? tr("Playlist non supprimable")) }
        _ = try await get("deletePlaylist", ["id": p.id.raw])
    }
}
