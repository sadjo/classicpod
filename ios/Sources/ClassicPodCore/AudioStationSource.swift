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
    /// Tous les titres (chargés une fois si besoin) : albums dont Audio Station ne retrouve pas les titres par son filtre.
    private let catalog = SongCatalog()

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
        let badge = p.isPredefined ? "SYNO" : p.isSmart ? tr("AUTO") : (p.isShared ? tr("PARTAGÉE") : tr("PERSO"))
        return PlaylistItem(id: ItemID(source: id, raw: p.id), name: p.name, badge: badge, canDelete: !p.isPredefined,
                            lockedReason: p.isPredefined ? tr("Liste prédéfinie d'Audio Station : non supprimable") : nil)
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
            var list = try await client.albums(artist: artist?.id.raw, genre: genre?.id.raw).items
            if artist == nil && genre == nil { await fallback.fill(list) }
            // Artiste de la bibliothèque personnelle que le filtre d'Audio Station ne relie plus à ses albums.
            if list.isEmpty, let a = artist, genre == nil { list = try await catalog.albums(ofArtist: a.id.raw, client: client) }
            return list.map(albumItem)
        }
    }

    public func tracks(album: AlbumItem) async throws -> [Track] {
        try await call {
            let al = Self.album(fromRaw: album.id.raw)
            let songs = try await client.songs(album: al).items
            if !songs.isEmpty { return songs.map(track) }
            // Album de la bibliothèque personnelle que le filtre d'Audio Station ne relie plus à ses titres :
            // titres retrouvés par leurs étiquettes dans la liste complète.
            return try await catalog.songs(of: al, client: client).map(track)
        }
    }

    public func tracks(artist: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        try await call {
            let songs = try await client.songs(artist: artist?.id.raw, genre: genre?.id.raw, limit: 5000).items
            if songs.isEmpty, let a = artist, genre == nil { return try await catalog.songs(ofArtist: a.id.raw, client: client).map(track) }
            return songs.map(track)
        }
    }

    public func genres() async throws -> [GenreItem] {
        try await call { try await client.genres().items.map { GenreItem(id: ItemID(source: id, raw: $0.name), name: $0.name) } }
    }

    public func playlists() async throws -> [PlaylistItem] {
        try await call { try await client.playlists().map(playlistItem) }
    }

    public func tracks(playlist: PlaylistItem) async throws -> [Track] {
        try await call {
            do { return try await client.playlist(id: playlist.id.raw).songs.map(track) }
            catch let e where Self.playlistGone(e) {
                // Playlist recréée sous un autre identifiant (fichiers déplacés entre bibliothèques) : retrouvée par son nom.
                guard let n = try await client.playlists().first(where: { $0.id != playlist.id.raw && $0.name.lowercased() == playlist.name.lowercased() }) else {
                    throw SourceError.message(tr("Cette playlist n'existe plus sur le serveur."))
                }
                return try await client.playlist(id: n.id).songs.map(track)
            }
        }
    }

    /// Playlist introuvable sous cet identifiant (Audio Station : erreur 412 de SYNO.AudioStation.Playlist).
    static func playlistGone(_ e: Error) -> Bool {
        switch e as? AudioStationError {
        case .api(let api, let code): api == "SYNO.AudioStation.Playlist" && (code == 412 || code == 408)
        case .decoding(let m): m.contains("introuvable")
        default: false
        }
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
            // Audio Station ne donne la pochette d'un album que si une image est posée dans son dossier (cover.jpg…) ;
            // sinon (titres de plusieurs albums rangés à plat dans un même dossier) : image intégrée à un de ses titres.
            let al = Self.album(fromRaw: c.id)
            return [try? await client.albumCoverURL(al), await songCoverURL(of: al)].compactMap { $0 }
        case .artist:
            var urls = [try? await client.artistCoverURL(c.id)].compactMap { $0 }
            if let al = await fallback.album(for: c.id) {
                if let u = try? await client.albumCoverURL(al) { urls.append(u) }
                if let u = await songCoverURL(of: al) { urls.append(u) }
            } else if let song = try? await catalog.songs(ofArtist: c.id, client: client).first(where: { $0.additional?.songTag != nil }),
                      let u = try? await client.songCoverURL(songID: song.id) {
                // Albums pas encore chargés : pochette intégrée à un titre de l'artiste.
                urls.append(u)
            }
            return urls
        case .track:
            return [try? await client.songCoverURL(songID: c.id)].compactMap { $0 }
        case .playlist:
            return []
        }
    }

    /// Pochette intégrée au premier titre d'un album (repli quand l'album n'a pas d'image dans son dossier).
    private func songCoverURL(of al: Album) async -> URL? {
        var song = try? await client.songs(album: al, limit: 1).items.first
        if song == nil { song = try? await catalog.songs(of: al, client: client).first }
        guard let song else { return nil }
        return try? await client.songCoverURL(songID: song.id)
    }

    /// Vérification : une liste minuscule (session acceptée et Audio Station joignable).
    public func check() async throws {
        try await call { _ = try await client.genres(offset: 0, limit: 1) }
    }

    public func setRating(_ t: Track, _ rating: Int) async throws {
        try await call { try await client.setRating(songID: t.id.raw, rating: rating) }
    }

    public func deletePlaylist(_ p: PlaylistItem) async throws {
        guard p.canDelete else { throw SourceError.message(p.lockedReason ?? tr("Playlist non supprimable")) }
        try await call { try await client.deletePlaylist(id: p.id.raw) }
    }
}

/// Un album par artiste (premier rencontré), pour l'image de repli des artistes.
/// Liste complète des titres d'une connexion, gardée 10 minutes, regroupée par album (nom + artiste de l'album).
actor SongCatalog {
    private var byAlbum: [String: [Song]]?
    /// Titres par artiste (artiste du titre et artiste de l'album, en minuscules).
    private var byArtist: [String: [Song]] = [:]
    private var loadedAt = Date.distantPast
    private var loading: Task<[String: [Song]], Error>?

    static func key(_ name: String, _ artist: String) -> String { name.lowercased() + "\u{1F}" + artist.lowercased() }

    func songs(of al: Album, client: AudioStationClient) async throws -> [Song] {
        let map = try await load(client)
        let artist = al.mainArtist
        if !artist.isEmpty, let s = map[Self.key(al.name, artist)] { return s }
        // Artiste de l'album absent ou différent : même nom d'album, quel que soit l'artiste.
        return map.filter { $0.key.hasPrefix(al.name.lowercased() + "\u{1F}") }.flatMap(\.value)
            .sorted { ($0.disc, $0.track, $0.displayTitle) < ($1.disc, $1.track, $1.displayTitle) }
    }

    func songs(ofArtist name: String, client: AudioStationClient) async throws -> [Song] {
        _ = try await load(client)
        return byArtist[name.lowercased()] ?? []
    }

    /// Albums d'un artiste, déduits de ses titres (année du titre le plus récent de l'album).
    func albums(ofArtist name: String, client: AudioStationClient) async throws -> [Album] {
        var seen: [String: Album] = [:]
        for s in try await songs(ofArtist: name, client: client) {
            let aa = s.albumArtist.isEmpty ? s.artist : s.albumArtist
            let k = Self.key(s.album, aa)
            let year = s.additional?.songTag?.year
            if var al = seen[k] { if let y = year, y > (al.year ?? 0) { al.year = y; seen[k] = al } }
            else { seen[k] = Album(name: s.album, albumArtist: aa, displayArtist: aa, year: year) }
        }
        return seen.values.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func load(_ client: AudioStationClient) async throws -> [String: [Song]] {
        if let byAlbum, Date().timeIntervalSince(loadedAt) < 600 { return byAlbum }
        if let loading { return try await loading.value }
        let t = Task { () throws -> [String: [Song]] in
            var all: [Song] = [], offset = 0
            while true {
                let page = try await client.songs(offset: offset, limit: 5000)
                all += page.items; offset += page.items.count
                if page.items.count < 5000 || offset >= page.total { break }
            }
            var map: [String: [Song]] = [:]
            for s in all { map[Self.key(s.album, s.albumArtist.isEmpty ? s.artist : s.albumArtist), default: []].append(s) }
            for k in map.keys { map[k]!.sort { ($0.disc, $0.track, $0.displayTitle) < ($1.disc, $1.track, $1.displayTitle) } }
            return map
        }
        loading = t
        defer { loading = nil }
        let map = try await t.value
        var arts: [String: [Song]] = [:]
        for songs in map.values {
            for s in songs {
                for n in Set([s.artist, s.albumArtist].filter { !$0.isEmpty }.map { $0.lowercased() }) { arts[n, default: []].append(s) }
            }
        }
        byAlbum = map; byArtist = arts; loadedAt = Date()
        return map
    }
}

actor FallbackAlbums {
    private var map: [String: Album] = [:]
    func fill(_ albums: [Album]) {
        for al in albums {
            for n in [al.albumArtist, al.artist, al.displayArtist].compactMap({ $0 }) where !n.isEmpty && map[n] == nil { map[n] = al }
        }
    }
    func album(for artist: String) -> Album? { map[artist] }
}
