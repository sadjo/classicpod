import Foundation

/// Connexion Synology Audio Station : adaptateur de AudioStationClient vers le modèle commun.
/// La session (sid) et le jeton d'appareil DSM sont gérés par l'app (trousseau) ; ici, seulement l'API.
public final class AudioStationSource: MusicSource, @unchecked Sendable {
    public let id: String
    public let kind = SourceKind.audioStation
    public let client: AudioStationClient
    public var hasGenres: Bool { true }
    public var canRate: Bool { true }

    /// Artiste → un de ses albums (image de repli quand Audio Station n'a pas d'image d'artiste).
    private let fallback = FallbackAlbums()

    public init(id: String, client: AudioStationClient) { self.id = id; self.client = client }

    // MARK: - Conversion

    /// Identifiant d'album : nom + artiste de l'album (Audio Station n'a pas d'identifiant d'album).
    static let sep = "\u{1F}"
    func albumItem(_ a: Album) -> AlbumItem {
        let raw = a.name + Self.sep + a.mainArtist
        return AlbumItem(id: ItemID(source: id, raw: raw), title: a.displayName, artist: a.mainArtist,
                         year: (a.year ?? 0) > 0 ? a.year : nil,
                         cover: CoverRef(source: id, kind: .album, id: raw, label: a.displayName))
    }
    static func album(fromRaw raw: String) -> Album {
        let p = raw.components(separatedBy: sep)
        return Album(name: p.first ?? raw, albumArtist: p.count > 1 ? p[1] : nil)
    }
    func artistItem(_ a: Artist) -> ArtistItem {
        ArtistItem(id: ItemID(source: id, raw: a.name), name: a.name,
                   cover: CoverRef(source: id, kind: .artist, id: a.name, label: a.displayName))
    }
    func track(_ s: Song) -> Track {
        Track(id: ItemID(source: id, raw: s.id), title: s.displayTitle, artist: s.artist, album: s.album,
              albumArtist: s.albumArtist, track: s.track, disc: s.disc, duration: s.duration, rating: s.rating,
              cover: CoverRef(source: id, kind: .track, id: s.id, label: s.album.isEmpty ? s.displayTitle : s.album))
    }
    func playlistItem(_ p: Playlist) -> PlaylistItem {
        let badge = p.isPredefined ? "SYNO" : p.isSmart ? "AUTO" : (p.isShared ? "PARTAGÉE" : "PERSO")
        return PlaylistItem(id: ItemID(source: id, raw: p.id), name: p.name, badge: badge, canDelete: !p.isPredefined,
                            lockedReason: p.isPredefined ? "Liste prédéfinie d'Audio Station : non supprimable" : nil)
    }

    /// Erreurs d'Audio Station → erreurs communes (session expirée = se reconnecter).
    private func call<T>(_ op: () async throws -> T) async throws -> T {
        do { return try await op() }
        catch AudioStationError.notLoggedIn { throw SourceError.needsLogin }
        catch AudioStationError.timeout { throw SourceError.timeout }
        catch AudioStationError.network(let m) { throw SourceError.unreachable(m) }
        catch AudioStationError.http(let c) { throw SourceError.http(c) ?? .server(c) }
    }

    // MARK: - MusicSource

    public func artists() async throws -> [ArtistItem] {
        try await call { try await client.artists().items.map(artistItem) }
    }

    public func albums(artist: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] {
        try await call {
            let list = try await client.albums(artist: artist?.id.raw, genre: genre?.id.raw).items
            if artist == nil && genre == nil { await fallback.fill(list) }
            return list.map(albumItem)
        }
    }

    public func tracks(album: AlbumItem) async throws -> [Track] {
        try await call { try await client.songs(album: Self.album(fromRaw: album.id.raw)).items.map(track) }
    }

    public func tracks(artist: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        try await call { try await client.songs(artist: artist?.id.raw, genre: genre?.id.raw, limit: 5000).items.map(track) }
    }

    public func genres() async throws -> [GenreItem] {
        try await call { try await client.genres().items.map { GenreItem(id: ItemID(source: id, raw: $0.name), name: $0.name) } }
    }

    public func playlists() async throws -> [PlaylistItem] {
        try await call { try await client.playlists().map(playlistItem) }
    }

    public func tracks(playlist: PlaylistItem) async throws -> [Track] {
        try await call { try await client.playlist(id: playlist.id.raw).songs.map(track) }
    }

    public func search(_ query: String) async throws -> SearchResults {
        try await call {
            let r = try await client.search(query)
            return SearchResults(artists: r.artists.map(artistItem), albums: r.albums.map(albumItem), tracks: r.songs.map(track))
        }
    }

    public func stream(_ t: Track, quality: StreamQuality) async throws -> StreamSource {
        try await call { .http(try await client.streamURL(songID: t.id.raw, quality: quality)) }
    }

    public func coverURLs(_ c: CoverRef) async -> [URL] {
        switch c.kind {
        case .album:
            return [try? await client.albumCoverURL(Self.album(fromRaw: c.id))].compactMap { $0 }
        case .artist:
            var urls = [try? await client.artistCoverURL(c.id)].compactMap { $0 }
            if let al = await fallback.album(for: c.id), let u = try? await client.albumCoverURL(al) { urls.append(u) }
            return urls
        case .track:
            return [try? await client.songCoverURL(songID: c.id)].compactMap { $0 }
        case .playlist:
            return []
        }
    }

    /// Vérification : une liste minuscule (session acceptée et Audio Station joignable).
    public func check() async throws {
        try await call { _ = try await client.genres(offset: 0, limit: 1) }
    }

    public func setRating(_ t: Track, _ rating: Int) async throws {
        try await call { try await client.setRating(songID: t.id.raw, rating: rating) }
    }

    public func deletePlaylist(_ p: PlaylistItem) async throws {
        guard p.canDelete else { throw SourceError.message(p.lockedReason ?? "Playlist non supprimable") }
        try await call { try await client.deletePlaylist(id: p.id.raw) }
    }
}

/// Un album par artiste (premier rencontré), pour l'image de repli des artistes.
actor FallbackAlbums {
    private var map: [String: Album] = [:]
    func fill(_ albums: [Album]) {
        for al in albums {
            for n in [al.albumArtist, al.artist, al.displayArtist].compactMap({ $0 }) where !n.isEmpty && map[n] == nil { map[n] = al }
        }
    }
    func album(for artist: String) -> Album? { map[artist] }
}
