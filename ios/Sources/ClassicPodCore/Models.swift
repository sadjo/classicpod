import Foundation

// Modèles renvoyés par l'API Audio Station (SYNO.AudioStation.*), décodés avec .convertFromSnakeCase.

public struct Artist: Codable, Hashable, Sendable {
    public var name: String
    public init(name: String) { self.name = name }
    /// Nom affiché : Audio Station renvoie "" pour les morceaux sans artiste.
    public var displayName: String { name.isEmpty ? tr("Artiste inconnu") : name }
}

public struct Genre: Codable, Hashable, Sendable {
    public var name: String
    public init(name: String) { self.name = name }
    public var displayName: String { name.isEmpty ? tr("Genre inconnu") : name }
}

public struct Album: Codable, Hashable, Sendable {
    public var name: String
    public var artist: String?
    public var albumArtist: String?
    public var displayArtist: String?
    public var year: Int?

    public init(name: String, artist: String? = nil, albumArtist: String? = nil, displayArtist: String? = nil, year: Int? = nil) {
        self.name = name; self.artist = artist; self.albumArtist = albumArtist
        self.displayArtist = displayArtist; self.year = year
    }

    public var displayName: String { name.isEmpty ? tr("Album inconnu") : name }
    /// Artiste à afficher et à utiliser comme filtre « album_artist ».
    public var mainArtist: String { [albumArtist, displayArtist, artist].compactMap { $0 }.first { !$0.isEmpty } ?? "" }
}

public struct SongTag: Codable, Hashable, Sendable {
    public var album: String?
    public var albumArtist: String?
    public var artist: String?
    public var genre: String?
    public var track: Int?
    public var disc: Int?
    public var year: Int?
}

public struct SongAudio: Codable, Hashable, Sendable {
    public var duration: Int?
    public var bitrate: Int?
    public var codec: String?
    public var container: String?
    public var filesize: Int?
}

public struct SongRating: Codable, Hashable, Sendable {
    public var rating: Int?
}

public struct SongAdditional: Codable, Hashable, Sendable {
    public var songTag: SongTag?
    public var songAudio: SongAudio?
    public var songRating: SongRating?
}

public struct Song: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var path: String?
    public var additional: SongAdditional?
    /// Pochette directe (si l'API la fournit) ; Audio Station : nil, voir songCoverURL.
    public var coverURL: URL?

    public init(id: String, title: String, path: String? = nil, additional: SongAdditional? = nil) {
        self.id = id; self.title = title; self.path = path; self.additional = additional
    }

    public var isDeezer: Bool { id.hasPrefix("dz:") }
    public var deezerID: String? { isDeezer ? String(id.dropFirst(3)) : nil }

    public var displayTitle: String {
        if !title.isEmpty { return title }
        if let path, let file = path.split(separator: "/").last { return String(file) }
        return tr("Sans titre")
    }
    public var artist: String { additional?.songTag?.artist ?? additional?.songTag?.albumArtist ?? "" }
    public var album: String { additional?.songTag?.album ?? "" }
    public var albumArtist: String { additional?.songTag?.albumArtist ?? "" }
    public var track: Int { additional?.songTag?.track ?? 0 }
    public var disc: Int { additional?.songTag?.disc ?? 0 }
    public var duration: Int { additional?.songAudio?.duration ?? 0 }
    public var rating: Int { additional?.songRating?.rating ?? 0 }
}

public struct Playlist: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// "personal" ou "shared".
    public var library: String?
    /// "normal" ou "smart" (intelligente : non modifiable).
    public var type: String?
    public var additional: PlaylistAdditional?

    public var isShared: Bool { library == "shared" }
    public var isSmart: Bool { type == "smart" }
    /// Liste prédéfinie d'Audio Station (« Morceaux partagés ») : lisible, mais ni renommée, ni modifiée, ni supprimée.
    public var isPredefined: Bool { id == Playlist.sharedSongsID }
    public static let sharedSongsID = "playlist_personal_normal/__SYNO_AUDIO_SHARED_SONGS__"
    public var songs: [Song] { additional?.songs ?? [] }
}

public struct PlaylistAdditional: Codable, Hashable, Sendable {
    public var songs: [Song]?
    public var songsTotal: Int?
}

/// Résultat paginé d'une liste.
public struct Page<T: Sendable>: Sendable {
    public var items: [T]
    public var offset: Int
    public var total: Int
    public var hasMore: Bool { offset + items.count < total }
}

/// Résultat de recherche (SYNO.AudioStation.Search).
public struct SearchResult: Sendable {
    public var artists: [Artist] = []
    public var albums: [Album] = []
    public var songs: [Song] = []
}

/// Formatage « m:ss ».
public func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds.rounded(.down))
    return "\(s / 60):" + String(format: "%02d", s % 60)
}
