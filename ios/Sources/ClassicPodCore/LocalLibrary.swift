import Foundation

// « Mes fichiers » : musique déposée par l'utilisateur dans l'app (Fichiers, partage de fichiers du Finder / iTunes,
// transfert Wi-Fi). Les fichiers ne sont jamais modifiés : tags lus à l'import, corrections trouvées en ligne gardées
// à côté (LocalIndex), bibliothèque recalculée à partir de l'index (LocalLibrary) et servie comme une connexion
// (LocalSource).

/// Formats lisibles par le lecteur de l'iPhone (AVPlayer) ; Android ajoute ogg et opus (ExoPlayer).
public enum LocalFormats {
    public static let apple: Set<String> = ["mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "caf"]
    public static let android: Set<String> = apple.union(["ogg", "oga", "opus"])
    public static let images: Set<String> = ["jpg", "jpeg", "png"]

    public static func isAudio(_ path: String, formats: Set<String> = apple) -> Bool {
        formats.contains((path as NSString).pathExtension.lowercased())
    }
}

/// Chemin relatif sûr (import, transfert Wi-Fi) : segments séparés par « / », sans « .. », « . », segment vide,
/// caractère de contrôle ni « \ ». Renvoie le chemin nettoyé, ou nil s'il est refusé.
public func safeRelativePath(_ raw: String) -> String? {
    let s = raw.precomposedStringWithCanonicalMapping
    guard !s.hasPrefix("/"), !s.contains("\\"), s.utf8.count <= 1024 else { return nil }
    var parts: [String] = []
    for p in s.split(separator: "/", omittingEmptySubsequences: false) {
        let seg = String(p).trimmingCharacters(in: .whitespaces)
        if seg.isEmpty || seg == "." || seg == ".." { return nil }
        if seg.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) { return nil }
        if seg.utf8.count > 255 { return nil }
        parts.append(seg)
    }
    return parts.isEmpty ? nil : parts.joined(separator: "/")
}

/// Tags lus dans un fichier (ou déduits de son chemin).
public struct LocalTags: Codable, Hashable, Sendable {
    public var title = ""
    public var artist = ""
    public var albumArtist = ""
    public var album = ""
    public var genre = ""
    public var track = 0
    public var disc = 0
    public var year: Int?
    public var duration = 0
    public init() {}
}

/// Corrections d'un fichier (trouvées en ligne, ou choisies par l'utilisateur dans « À vérifier ») : champs non nil
/// prioritaires sur les tags du fichier.
public struct LocalCorrection: Codable, Hashable, Sendable {
    public enum Origin: String, Codable, Sendable { case online, user }
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var genre: String?
    public var track: Int?
    public var disc: Int?
    public var year: Int?
    /// Sortie MusicBrainz (identifiant d'album) et artiste MusicBrainz de l'album.
    public var releaseID: String?
    public var artistID: String?
    /// Pochette trouvée en ligne (nom de fichier dans le dossier des pochettes).
    public var cover: String?
    public var origin: Origin = .online
    public var date = Date()
    public init() {}
}

/// Un fichier de la bibliothèque.
public struct LocalFile: Codable, Hashable, Sendable {
    /// Chemin relatif à la racine (« Artiste/Album/01 Titre.mp3 »).
    public var path: String
    public var size: Int64
    /// Date de modification (secondes depuis 1970) : fichier relu seulement si elle ou la taille change.
    public var modified: Double
    public var tags: LocalTags
    /// Champs déduits du chemin (tags absents) : « title », « artist », « album », « track ».
    public var inferred: Set<String> = []
    /// Pochette intégrée au fichier (nom dans le dossier des pochettes).
    public var embeddedCover: String?
    public init(path: String, size: Int64, modified: Double, tags: LocalTags, embeddedCover: String? = nil) {
        self.path = path; self.size = size; self.modified = modified; self.tags = tags; self.embeddedCover = embeddedCover
    }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public var fileName: String { (path as NSString).lastPathComponent }
}

/// Décision prise pour un album (clé : albumKey calculée sans les corrections).
public struct AlbumDecision: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Corrections appliquées (d'office ou choisies).
        case applied
        /// Correspondance douteuse : propositions à vérifier.
        case review
        /// Rien trouvé (nouvel essai plus tard, ou par « Rechercher à nouveau »).
        case notFound
        /// « Laisser tel quel » : plus jamais modifié automatiquement.
        case kept
    }
    public var state: State
    public var proposals: [ReleaseProposal] = []
    /// Signature des fichiers de l'album au moment de la décision (album retraité s'il change).
    public var signature: String
    public var date = Date()
    public init(state: State, proposals: [ReleaseProposal] = [], signature: String) {
        self.state = state; self.proposals = proposals; self.signature = signature
    }
}

/// Proposition d'album (MusicBrainz) gardée pour « À vérifier ».
public struct ReleaseProposal: Codable, Hashable, Sendable {
    public var releaseID: String
    public var releaseGroupID: String?
    public var title: String
    public var artist: String
    public var year: Int?
    public var trackCount: Int
    public var score: Double
    public init(releaseID: String, releaseGroupID: String? = nil, title: String, artist: String, year: Int? = nil, trackCount: Int, score: Double) {
        self.releaseID = releaseID; self.releaseGroupID = releaseGroupID; self.title = title; self.artist = artist
        self.year = year; self.trackCount = trackCount; self.score = score
    }
}

/// Index enregistré (JSON) : fichiers lus, corrections, décisions par album, photos d'artistes.
public struct LocalIndex: Codable, Sendable {
    public var files: [String: LocalFile] = [:]
    public var corrections: [String: LocalCorrection] = [:]
    public var decisions: [String: AlbumDecision] = [:]
    /// Photo d'artiste (clé : nom normalisé) : nom du fichier, ou "" si aucune trouvée.
    public var artistPhotos: [String: String] = [:]
    /// Images de dossier (cover.jpg…) : chemin du dossier → chemin relatif de l'image.
    public var folderImages: [String: String] = [:]
    public init() {}

    public var isEmpty: Bool { files.isEmpty }
    public var totalSize: Int64 { files.values.reduce(0) { $0 + $1.size } }

    /// Le fichier doit-il être (re)lu ?
    public func needsRead(_ path: String, size: Int64, modified: Double) -> Bool {
        guard let f = files[path] else { return true }
        return f.size != size || abs(f.modified - modified) > 0.5
    }

    /// Retire les fichiers disparus.
    public mutating func prune(keeping paths: Set<String>) {
        for p in files.keys where !paths.contains(p) { files[p] = nil; corrections[p] = nil }
        let folders = Set(files.values.map(\.folder))
        folderImages = folderImages.filter { folders.contains($0.key) }
    }

    /// Pochettes encore référencées.
    public var usedCovers: Set<String> {
        var s = Set(files.values.compactMap(\.embeddedCover))
        s.formUnion(corrections.values.compactMap(\.cover))
        s.formUnion(artistPhotos.values.filter { !$0.isEmpty })
        return s
    }

    /// Retire les corrections d'un album (« Annuler les corrections ») ; l'album n'est plus modifié automatiquement.
    public mutating func revert(album key: String, paths: [String]) {
        for p in paths { corrections[p] = nil }
        decisions[key] = AlbumDecision(state: .kept, signature: decisions[key]?.signature ?? "")
    }
}

// MARK: - Bibliothèque

/// Valeurs effectives d'un fichier : correction, sinon tag, sinon déduction du chemin.
public struct LocalEntry: Hashable, Sendable {
    public var file: LocalFile
    public var title: String
    public var artist: String
    public var albumArtist: String
    public var album: String
    public var genre: String
    public var track: Int
    public var disc: Int
    public var year: Int?
    public var cover: String?
    public var corrected: Bool
}

/// Album regroupé (clé stable calculée sur les tags, sans les corrections : décisions et « À vérifier »).
public struct LocalAlbum: Hashable, Sendable {
    public var key: String
    public var title: String
    public var artist: String
    public var year: Int?
    public var cover: String?
    public var entries: [LocalEntry]
}

public struct LocalLibrary: Sendable {
    public let sourceID: String
    public private(set) var entries: [LocalEntry] = []
    public private(set) var albums: [LocalAlbum] = []
    /// Albums calculés sur les seuls tags (file de mise à jour en ligne, décisions).
    public private(set) var rawAlbums: [LocalAlbum] = []
    public let index: LocalIndex

    /// Nom affiché des compilations.
    public static var variousArtists: String { tr("Artistes divers") }

    public init(sourceID: String, index: LocalIndex) {
        self.sourceID = sourceID
        self.index = index
        let files = index.files.values.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        entries = files.map { Self.entry($0, index.corrections[$0.path]) }
        let raw = files.map { Self.entry($0, nil) }
        rawAlbums = Self.group(raw, folderImages: index.folderImages)
        // Les albums affichés reprennent la clé de l'album brut de chaque fichier (décisions, couverture).
        let rawKey = Dictionary(uniqueKeysWithValues: rawAlbums.flatMap { a in a.entries.map { ($0.file.path, a.key) } })
        albums = Self.group(entries, folderImages: index.folderImages, keyOf: { rawKey[$0] })
    }

    static func entry(_ f: LocalFile, _ c: LocalCorrection?) -> LocalEntry {
        let t = f.tags
        return LocalEntry(file: f, title: c?.title ?? t.title, artist: c?.artist ?? t.artist, albumArtist: c?.albumArtist ?? t.albumArtist,
                          album: c?.album ?? t.album, genre: c?.genre ?? t.genre, track: c?.track ?? t.track, disc: c?.disc ?? t.disc,
                          year: c?.year ?? t.year, cover: c?.cover ?? f.embeddedCover, corrected: c != nil)
    }

    /// Regroupement en albums : même dossier + même nom d'album, puis fusion des dossiers d'un même album (CD1, CD2)
    /// par nom d'album + artiste de l'album. Artiste de l'album : tag, sinon artiste principal commun (« feat. » ôté),
    /// sinon « Artistes divers ».
    static func group(_ entries: [LocalEntry], folderImages: [String: String], keyOf: ((String) -> String?)? = nil) -> [LocalAlbum] {
        var byFolder: [String: [LocalEntry]] = [:]
        var order: [String] = []
        for e in entries {
            let k = e.file.folder + "\u{1}" + normalizeName(e.album)
            if byFolder[k] == nil { order.append(k) }
            byFolder[k, default: []].append(e)
        }
        var merged: [String: LocalAlbum] = [:]
        var mergedOrder: [String] = []
        for k in order {
            let list = byFolder[k]!
            let albumArtist = albumArtistOf(list)
            let title = mostCommon(list.map(\.album))
            let key = normalizeName(title).isEmpty
                ? "dossier:" + list[0].file.folder
                : normalizeName(albumArtist) + "|" + normalizeName(title)
            if merged[key] == nil {
                mergedOrder.append(key)
                merged[key] = LocalAlbum(key: key, title: title, artist: albumArtist, year: nil, cover: nil, entries: [])
            }
            merged[key]!.entries += list
        }
        return mergedOrder.map { k in
            var a = merged[k]!
            a.entries.sort { ($0.disc, $0.track, $0.file.path) < ($1.disc, $1.track, $1.file.path) }
            a.year = a.entries.compactMap(\.year).min()
            // Pochette : « c:<nom> » (dossier des pochettes) ou « f:<chemin> » (image posée dans le dossier de l'album).
            a.cover = a.entries.lazy.compactMap(\.cover).first.map { "c:" + $0 }
                ?? a.entries.lazy.compactMap { folderImages[$0.file.folder] }.first.map { "f:" + $0 }
            if let keyOf, let raw = a.entries.lazy.compactMap({ keyOf($0.file.path) }).first { a.key = raw }
            return a
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func albumArtistOf(_ list: [LocalEntry]) -> String {
        let tagged = list.map(\.albumArtist).filter { !$0.isEmpty }
        if !tagged.isEmpty { return displayArtist(mostCommon(tagged)) }
        let mains = list.map { primaryArtist($0.artist) }.filter { !$0.isEmpty }
        guard !mains.isEmpty else { return "" }
        let distinct = Set(mains.map(normalizeName))
        if distinct.count == 1 || list.count == 1 { return mostCommon(mains) }
        // Artiste majoritaire (au moins la moitié des titres), sinon compilation.
        let best = mostCommon(mains)
        let n = mains.filter { normalizeName($0) == normalizeName(best) }.count
        return n * 2 >= mains.count ? best : variousArtists
    }

    /// Valeur la plus fréquente (orthographe majoritaire), premier rencontré à égalité.
    static func mostCommon(_ values: [String]) -> String {
        var count: [String: Int] = [:]
        var first: [String: String] = [:]
        var best: (String, Int) = ("", 0)
        for v in values where !v.isEmpty {
            let k = normalizeName(v)
            count[k, default: 0] += 1
            if first[k] == nil { first[k] = v }
            if count[k]! > best.1 { best = (first[k]!, count[k]!) }
        }
        return best.0
    }

    /// « Various Artists » de MusicBrainz → libellé de l'app.
    static func displayArtist(_ s: String) -> String {
        ["variousartists", "artistesdivers", "va", "various"].contains(normalizeName(s)) ? variousArtists : s
    }

    // MARK: Listes de l'app

    func trackID(_ path: String) -> ItemID { ItemID(source: sourceID, raw: path) }

    public func coverRef(_ album: LocalAlbum) -> CoverRef? {
        guard let c = album.cover else { return nil }
        return CoverRef(source: sourceID, kind: .album, id: album.key + Self.coverMark + c, label: album.title, url: nil)
    }

    public func track(_ e: LocalEntry, album: LocalAlbum?) -> Track {
        Track(id: trackID(e.file.path), title: e.title.isEmpty ? (e.file.fileName as NSString).deletingPathExtension : e.title,
              artist: e.artist, album: e.album, albumArtist: album?.artist ?? e.albumArtist, track: e.track, disc: e.disc,
              duration: e.file.tags.duration, cover: album.flatMap(coverRef))
    }

    public func albumItem(_ a: LocalAlbum) -> AlbumItem {
        AlbumItem(id: ItemID(source: sourceID, raw: a.key), title: a.title.isEmpty ? Self.folderName(a) : a.title,
                  artist: a.artist, year: a.year, cover: coverRef(a))
    }

    /// Séparateur entre la clé d'une image et son fichier (la clé du cache change avec le fichier).
    public static let coverMark = "#image="

    static func folderName(_ a: LocalAlbum) -> String {
        let f = a.entries.first?.file.folder ?? ""
        return f.isEmpty ? "" : (f as NSString).lastPathComponent
    }

    public func album(key: String) -> LocalAlbum? { albums.first { $0.key == key } }
    public func rawAlbum(key: String) -> LocalAlbum? { rawAlbums.first { $0.key == key } }
    public func albumOf(path: String) -> LocalAlbum? { albums.first { $0.entries.contains { $0.file.path == path } } }

    public func tracks(of a: LocalAlbum) -> [Track] { a.entries.map { track($0, album: a) } }

    public var allTracks: [Track] {
        albums.flatMap(tracks(of:)).sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
    }

    /// Artistes : artiste de l'album (les « feat. » ne créent pas de doublons), orthographe majoritaire.
    public var artists: [ArtistItem] {
        var names: [String: [String]] = [:]
        var covers: [String: CoverRef] = [:]
        for a in albums where !a.artist.isEmpty {
            let k = normalizeName(a.artist)
            names[k, default: []].append(a.artist)
            if covers[k] == nil, let c = coverRef(a) { covers[k] = c }
        }
        return names.map { k, v in
            let name = Self.mostCommon(v)
            let photo = index.artistPhotos[k].flatMap { $0.isEmpty ? nil : $0 }
            let cover = photo.map { CoverRef(source: sourceID, kind: .artist, id: "artist:" + k + Self.coverMark + "c:" + $0, label: name) }
                ?? covers[k].map { CoverRef(source: sourceID, kind: .artist, id: "artist:" + k + "|" + $0.id, label: name) }
            return ArtistItem(id: ItemID(source: sourceID, raw: k), name: name, cover: cover)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func albums(artist: String?, genre: String?) -> [AlbumItem] {
        albums.filter { a in
            (artist == nil || normalizeName(a.artist) == artist
                || a.entries.contains { normalizeName(primaryArtist($0.artist)) == artist })
            && (genre == nil || a.entries.contains { normalizeName($0.genre) == genre })
        }.map(albumItem)
    }

    public func tracks(artist: String?, genre: String?) -> [Track] {
        albums.flatMap { a in
            a.entries.filter { e in
                (artist == nil || normalizeName(a.artist) == artist || normalizeName(primaryArtist(e.artist)) == artist)
                && (genre == nil || normalizeName(e.genre) == genre)
            }.map { track($0, album: a) }
        }
    }

    public var genres: [GenreItem] {
        var names: [String: [String]] = [:]
        for e in entries where !e.genre.isEmpty { names[normalizeName(e.genre), default: []].append(e.genre) }
        return names.map { GenreItem(id: ItemID(source: sourceID, raw: $0.key), name: Self.mostCommon($0.value)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func search(_ q: String) -> SearchResults {
        let n = normalizeName(q)
        guard !n.isEmpty else { return SearchResults() }
        return SearchResults(artists: artists.filter { normalizeName($0.name).contains(n) },
                             albums: albums.filter { normalizeName($0.title).contains(n) }.map(albumItem),
                             tracks: albums.flatMap { a in a.entries.filter { normalizeName($0.title).contains(n) }.map { track($0, album: a) } })
    }

    // MARK: Dossiers

    /// Contenu d'un dossier (« » = racine) : sous-dossiers et titres, dans l'ordre des noms.
    public func folder(_ path: String) -> (folders: [String], tracks: [Track]) {
        let prefix = path.isEmpty ? "" : path + "/"
        var subs = Set<String>()
        var here: [LocalEntry] = []
        for e in entries where e.file.path.hasPrefix(prefix) {
            let rest = e.file.path.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") { subs.insert(prefix + rest[..<slash]) } else { here.append(e) }
        }
        let tracks = here.sorted { $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending }
            .map { e in track(e, album: albumOf(path: e.file.path)) }
        return (subs.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, tracks)
    }

    /// Fichiers d'un dossier (récursif).
    public func paths(inFolder path: String) -> [String] {
        let prefix = path.isEmpty ? "" : path + "/"
        return entries.map(\.file.path).filter { $0.hasPrefix(prefix) }
    }
}

// MARK: - Noms

/// Nom comparable : accents, casse, ponctuation et « The » ignorés (« the Beatles » = « Beatles, The » = « The Beatles »).
public func normalizeName(_ s: String) -> String {
    var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "fr_FR"))
        .lowercased().trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("the ") { t.removeFirst(4) }
    if t.hasSuffix(", the") { t.removeLast(5) }
    t = t.replacingOccurrences(of: "&", with: "and")
    return t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
}

/// Artiste principal : « A feat. B », « A ft. B », « A (featuring B) », « A with B » → « A ».
public func primaryArtist(_ s: String) -> String {
    let lower = s.lowercased()
    var cut = s.endIndex
    for sep in [" feat. ", " feat ", " ft. ", " ft ", " featuring ", " (feat", " [feat", " (ft", " with "] {
        if let r = lower.range(of: sep) {
            let i = s.index(s.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: r.lowerBound))
            if i < cut { cut = i }
        }
    }
    return String(s[..<cut]).trimmingCharacters(in: .whitespaces)
}

// MARK: - Déduction depuis le chemin

public enum PathTags {
    /// Complète les tags absents d'après le chemin : « Artiste/Album/01 - Titre.mp3 », « Artiste - Titre.mp3 ».
    /// Renvoie les champs déduits.
    @discardableResult
    public static func fill(_ tags: inout LocalTags, path: String) -> Set<String> {
        var inferred = Set<String>()
        let parts = path.split(separator: "/").map(String.init)
        var name = ((parts.last ?? path) as NSString).deletingPathExtension
        // Numéro en tête : « 01 », « 1-02 », « 01. », « 01 - ».
        var number = 0, disc = 0
        if let m = name.range(of: #"^\s*(\d{1,2}[-.])?\d{1,3}(\s*[-._)]\s*|\s+)"#, options: .regularExpression) {
            let digits = name[m].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if digits.count == 2 { disc = digits[0]; number = digits[1] } else { number = digits.first ?? 0 }
            let rest = String(name[m.upperBound...])
            if !rest.isEmpty { name = rest }
        }
        var artistFromName: String?
        if let r = name.range(of: " - ") {
            artistFromName = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            name = String(name[r.upperBound...])
        }
        let title = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        if tags.title.isEmpty, !title.isEmpty { tags.title = title; inferred.insert("title") }
        if tags.track == 0, number > 0 { tags.track = number; inferred.insert("track") }
        if tags.disc == 0, disc > 0 { tags.disc = disc }
        let folders = parts.dropLast()
        if tags.album.isEmpty, let album = folders.last, !isDiscFolder(album) || folders.count >= 2 {
            let a = isDiscFolder(album) ? folders[folders.count - 2] : album
            tags.album = a; inferred.insert("album")
        }
        if tags.artist.isEmpty {
            if let a = artistFromName, !a.isEmpty { tags.artist = a; inferred.insert("artist") }
            else {
                let rest = folders.filter { !isDiscFolder($0) }
                if rest.count >= 2 { tags.artist = rest[rest.count - 2]; inferred.insert("artist") }
            }
        }
        // Dossier « Artiste - Album ».
        if inferred.contains("album"), let r = tags.album.range(of: " - ") {
            let a = String(tags.album[..<r.lowerBound]), b = String(tags.album[r.upperBound...])
            if inferred.contains("artist") || tags.artist.isEmpty { tags.artist = a; inferred.insert("artist") }
            if normalizeName(a) == normalizeName(tags.artist) { tags.album = b }
        }
        return inferred
    }

    static func isDiscFolder(_ s: String) -> Bool {
        s.range(of: #"^(cd|disc|disque|disk)\s*\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// MARK: - Connexion « Mes fichiers »

/// Connexion « Mes fichiers » : bibliothèque recalculée à chaque rescan (update), fichiers lus sur place.
public final class LocalSource: MusicSource, @unchecked Sendable {
    public let id: String
    public var kind: SourceKind { .local }
    public var hasGenres: Bool { !library.genres.isEmpty }
    /// Dossier des fichiers et dossier des pochettes extraites ou trouvées en ligne.
    public let root: URL
    public let coversDir: URL
    private let lock = NSLock()
    private var _library: LocalLibrary

    public init(id: String, root: URL, coversDir: URL, index: LocalIndex = LocalIndex()) {
        self.id = id; self.root = root; self.coversDir = coversDir
        _library = LocalLibrary(sourceID: id, index: index)
    }

    public var library: LocalLibrary { lock.lock(); defer { lock.unlock() }; return _library }
    public func update(_ index: LocalIndex) {
        let l = LocalLibrary(sourceID: id, index: index)
        lock.lock(); _library = l; lock.unlock()
    }

    public func fileURL(_ path: String) -> URL { root.appendingPathComponent(path) }

    public func artists() async throws -> [ArtistItem] { library.artists }
    public func albums(artist: ArtistItem?, genre: GenreItem?) async throws -> [AlbumItem] {
        library.albums(artist: artist?.id.raw, genre: genre?.id.raw)
    }
    public func tracks(album: AlbumItem) async throws -> [Track] {
        let l = library
        return l.album(key: album.id.raw).map(l.tracks(of:)) ?? []
    }
    public func tracks(artist: ArtistItem?, genre: GenreItem?) async throws -> [Track] {
        artist == nil && genre == nil ? library.allTracks : library.tracks(artist: artist?.id.raw, genre: genre?.id.raw)
    }
    public func genres() async throws -> [GenreItem] { library.genres }
    public func playlists() async throws -> [PlaylistItem] { [] }
    public func tracks(playlist: PlaylistItem) async throws -> [Track] { [] }
    public func search(_ query: String) async throws -> SearchResults { library.search(query) }
    public func stream(_ track: Track, quality: StreamQuality) async throws -> StreamSource {
        let u = fileURL(track.id.raw)
        guard FileManager.default.fileExists(atPath: u.path) else { throw SourceError.unavailable(tr("Fichier introuvable")) }
        return .file(u)
    }
    /// Image d'un album ou d'un artiste : fichier noté après le dernier « #image= ».
    public func coverURLs(_ cover: CoverRef) async -> [URL] {
        guard let r = cover.id.range(of: LocalLibrary.coverMark, options: .backwards) else { return [] }
        let name = String(cover.id[r.upperBound...])
        if name.hasPrefix("f:") { return [root.appendingPathComponent(String(name.dropFirst(2)))] }
        if name.hasPrefix("c:") { return [coversDir.appendingPathComponent(String(name.dropFirst(2)))] }
        return []
    }
    public func check() async throws {}
}
