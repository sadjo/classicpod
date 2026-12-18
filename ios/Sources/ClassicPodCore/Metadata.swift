import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Mise à jour des infos de « Mes fichiers » : album reconnu sur MusicBrainz (noms, durées, nombre de pistes), pochette
// de Cover Art Archive (sinon recherche iTunes), photo d'artiste de Wikidata / Wikimedia Commons. Les fichiers ne
// sont jamais modifiés : les corrections vont dans l'index. Seuls des noms d'artiste, d'album et de titre sont envoyés.

// MARK: - Ressemblance des noms

public enum Similarity {
    /// 0…1 : 1 = mêmes noms une fois normalisés (accents, casse, ponctuation, « The »).
    public static func ratio(_ a: String, _ b: String) -> Double {
        let x = Array(normalizeName(a)), y = Array(normalizeName(b))
        if x.isEmpty || y.isEmpty { return x.isEmpty && y.isEmpty ? 1 : 0 }
        if x == y { return 1 }
        // Un nom contenu dans l'autre (« Abbey Road » / « Abbey Road (Remastered) ») : très proche.
        let sx = String(x), sy = String(y)
        if min(x.count, y.count) >= 4, sx.contains(sy) || sy.contains(sx) { return 0.9 }
        var prev = Array(0...y.count), cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }
}

// MARK: - Modèle MusicBrainz

public struct MBTrack: Codable, Hashable, Sendable {
    public var title: String
    public var artist: String
    /// Durée en secondes (0 si inconnue).
    public var length: Int
    public var position: Int
    public var disc: Int
}

public struct MBRelease: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var artistID: String?
    public var year: Int?
    public var trackCount: Int
    public var releaseGroupID: String?
    public var primaryType: String?
    public var secondaryTypes: [String] = []
    public var status: String?
    public var discCount = 1
    public var genres: [String] = []
    /// Titres (lookup seulement ; vide dans les résultats de recherche).
    public var tracks: [MBTrack] = []
    public var searchScore = 0

    public var proposal: ReleaseProposal {
        ReleaseProposal(releaseID: id, releaseGroupID: releaseGroupID, title: title, artist: artist, year: year, trackCount: trackCount, score: 0)
    }
}

enum MBParse {
    static func credit(_ v: Any?) -> (String, String?) {
        guard let list = v as? [[String: Any]] else { return ("", nil) }
        let name = list.map { str($0["name"]) + str($0["joinphrase"]) }.joined()
        return (name, (list.first?["artist"] as? [String: Any]).map { str($0["id"]) })
    }
    static func year(_ v: Any?) -> Int? { Int(str(v).prefix(4)) }

    static func release(_ d: [String: Any]) -> MBRelease {
        let (artist, artistID) = credit(d["artist-credit"])
        let rg = d["release-group"] as? [String: Any]
        let media = d["media"] as? [[String: Any]] ?? []
        var tracks: [MBTrack] = []
        for (mi, m) in media.enumerated() {
            let disc = int(m["position"]) ?? mi + 1
            for t in m["tracks"] as? [[String: Any]] ?? [] {
                let rec = t["recording"] as? [String: Any]
                let (ta, _) = credit(t["artist-credit"] ?? rec?["artist-credit"])
                let ms = int(t["length"]) ?? int(rec?["length"]) ?? 0
                tracks.append(MBTrack(title: str(t["title"] ?? rec?["title"]), artist: ta.isEmpty ? artist : ta,
                                      length: (ms + 500) / 1000, position: int(t["position"]) ?? tracks.count + 1, disc: disc))
            }
        }
        let count = int(d["track-count"]) ?? max(tracks.count, media.reduce(0) { $0 + (int($1["track-count"]) ?? 0) })
        var genres = ((d["genres"] as? [[String: Any]]) ?? (rg?["genres"] as? [[String: Any]]) ?? [])
            .sorted { (int($0["count"]) ?? 0) > (int($1["count"]) ?? 0) }.map { str($0["name"]) }
        genres = genres.filter { !$0.isEmpty }
        return MBRelease(id: str(d["id"]), title: str(d["title"]), artist: artist, artistID: artistID, year: year(d["date"]),
                         trackCount: count, releaseGroupID: rg.map { str($0["id"]) }, primaryType: rg?["primary-type"] as? String,
                         secondaryTypes: rg?["secondary-types"] as? [String] ?? [], status: d["status"] as? String,
                         discCount: max(media.count, 1), genres: genres, tracks: tracks, searchScore: int(d["score"]) ?? 0)
    }
}

// MARK: - Correspondance (logique pure, testée)

/// Album à reconnaître : tel qu'il est dans les fichiers.
public struct AlbumQuery: Sendable {
    public struct Item: Sendable {
        public var path: String
        public var title: String
        public var artist: String
        public var duration: Int
        public var titleInferred: Bool
        public init(path: String, title: String, artist: String, duration: Int, titleInferred: Bool = false) {
            self.path = path; self.title = title; self.artist = artist; self.duration = duration; self.titleInferred = titleInferred
        }
    }
    public var artist: String
    public var album: String
    public var items: [Item]
    public init(artist: String, album: String, items: [Item]) { self.artist = artist; self.album = album; self.items = items }

    public init(_ a: LocalAlbum) {
        artist = a.artist == LocalLibrary.variousArtists ? "Various Artists" : a.artist
        album = a.title
        items = a.entries.map { Item(path: $0.file.path, title: $0.title, artist: $0.artist, duration: $0.file.tags.duration,
                                     titleInferred: $0.file.inferred.contains("title")) }
    }
}

public enum Matcher {
    /// Écart de durée toléré entre un fichier et la piste MusicBrainz (secondes).
    public static let durationTolerance = 3
    public static let sureScore = 0.85
    public static let reviewScore = 0.55

    /// Piste MusicBrainz associée à chaque fichier (nil si aucune).
    public static func assign(_ q: AlbumQuery, _ r: MBRelease) -> [Int?] {
        var used = Set<Int>()
        let sameCount = q.items.count == r.tracks.count
        return q.items.enumerated().map { i, item in
            var best: (Int, Double)?
            for (j, t) in r.tracks.enumerated() where !used.contains(j) {
                let dur = item.duration > 0 && t.length > 0 ? (abs(item.duration - t.length) <= durationTolerance ? 1.0 : 0) : 0.5
                let title = item.titleInferred && item.title.isEmpty ? 0.5 : Similarity.ratio(item.title, t.title)
                let pos = sameCount && i == j ? 0.25 : 0
                let s = title * 0.55 + dur * 0.45 + pos
                if s > (best?.1 ?? 0.55) { best = (j, s) }
            }
            if let b = best { used.insert(b.0) }
            return best?.0
        }
    }

    /// Note 0…1 d'une sortie pour un album, et part des fichiers dont la durée correspond.
    public static func score(_ q: AlbumQuery, _ r: MBRelease) -> (score: Double, durations: Double) {
        let n = max(q.items.count, 1)
        let albumSim = Similarity.ratio(q.album, r.title)
        let artistSim = q.artist.isEmpty ? 0.5 : max(Similarity.ratio(q.artist, r.artist), Similarity.ratio(primaryArtist(q.artist), primaryArtist(r.artist)))
        let countScore = max(0, 1 - Double(abs(r.trackCount - q.items.count)) / Double(n))
        var durations = 0.0
        if !r.tracks.isEmpty {
            let map = assign(q, r)
            let ok = zip(q.items, map).filter { item, j in
                guard let j else { return false }
                let t = r.tracks[j]
                return item.duration > 0 && t.length > 0 && abs(item.duration - t.length) <= durationTolerance
            }.count
            durations = Double(ok) / Double(n)
        }
        var s = albumSim * 0.3 + artistSim * 0.2 + countScore * 0.2 + durations * 0.3
        // Sortie officielle de type album : léger avantage à égalité.
        if r.status == "Official" { s += 0.01 }
        if r.primaryType == "Album" && r.secondaryTypes.isEmpty { s += 0.01 }
        return (min(s, 1), durations)
    }

    public enum Outcome: Sendable {
        case sure(MBRelease)
        case review([ReleaseProposal])
        case none
    }

    /// Décision pour un album à partir des sorties détaillées (titres connus).
    public static func decide(_ q: AlbumQuery, _ releases: [MBRelease]) -> Outcome {
        let scored = releases.map { ($0, score(q, $0)) }.sorted { $0.1.score > $1.1.score }
        guard let (best, s) = scored.first, s.score >= reviewScore else { return .none }
        if s.score >= sureScore, best.trackCount == q.items.count, s.durations >= 0.75 { return .sure(best) }
        return .review(scored.prefix(3).filter { $0.1.score >= reviewScore * 0.8 }.map { r, s in
            var p = r.proposal; p.score = (s.score * 100).rounded() / 100; return p
        })
    }

    /// Corrections d'un album reconnu : noms officiels (sauf titre ou artiste vraiment différents, gardés), numéros,
    /// année et genre s'ils manquent.
    public static func corrections(_ q: AlbumQuery, _ r: MBRelease, files: [String: LocalFile], origin: LocalCorrection.Origin = .online) -> [String: LocalCorrection] {
        let map = assign(q, r)
        var out: [String: LocalCorrection] = [:]
        for (item, j) in zip(q.items, map) {
            guard let f = files[item.path] else { continue }
            var c = LocalCorrection()
            c.origin = origin
            c.releaseID = r.id
            c.artistID = r.artistID
            c.album = r.title
            c.albumArtist = LocalLibrary.displayArtist(r.artist)
            if let j {
                let t = r.tracks[j]
                if f.tags.title.isEmpty || f.inferred.contains("title") || Similarity.ratio(f.tags.title, t.title) >= 0.6 { c.title = t.title }
                if f.tags.artist.isEmpty || f.inferred.contains("artist") || Similarity.ratio(f.tags.artist, t.artist) >= 0.6 { c.artist = t.artist }
                c.track = t.position
                if r.discCount > 1 { c.disc = t.disc }
            }
            if f.tags.year == nil { c.year = r.year }
            if f.tags.genre.isEmpty, let g = r.genres.first { c.genre = g.capitalized }
            out[item.path] = c
        }
        return out
    }

    /// Titre isolé : meilleur enregistrement (titre, artiste, durée) et sa sortie d'origine (album officiel le plus ancien).
    public static func pickRecording(_ item: AlbumQuery.Item, _ recordings: [[String: Any]]) -> (MBTrack, MBRelease)? {
        var best: (MBTrack, MBRelease, Double)?
        for rec in recordings {
            let title = str(rec["title"])
            let (artist, _) = MBParse.credit(rec["artist-credit"])
            let len = ((int(rec["length"]) ?? 0) + 500) / 1000
            let dur = item.duration > 0 && len > 0 ? (abs(item.duration - len) <= durationTolerance ? 1.0 : 0) : 0.4
            let s = Similarity.ratio(item.title, title) * 0.45 + (item.artist.isEmpty ? 0.5 : Similarity.ratio(item.artist, artist)) * 0.3 + dur * 0.25
            guard s >= sureScore, s > (best?.2 ?? 0) else { continue }
            let releases = (rec["releases"] as? [[String: Any]] ?? []).map { d -> (MBRelease, MBTrack?) in
                let r = MBParse.release(d)
                let media = (d["media"] as? [[String: Any]])?.first
                let t = (media?["track"] as? [[String: Any]])?.first ?? (media?["tracks"] as? [[String: Any]])?.first
                let pos = int(t?["number"]) ?? int(t?["position"]) ?? 0
                return (r, MBTrack(title: title, artist: artist, length: len, position: pos, disc: int(media?["position"]) ?? 1))
            }
            func rank(_ r: MBRelease) -> (Int, Int, Int) {
                ((r.status == "Official" ? 0 : 1) + (r.primaryType == "Album" ? 0 : 2) + (r.secondaryTypes.isEmpty ? 0 : 4), r.year ?? 9999, 0)
            }
            guard let (r, t) = releases.min(by: { rank($0.0) < rank($1.0) }) else { continue }
            best = (t ?? MBTrack(title: title, artist: artist, length: len, position: 0, disc: 1), r, s)
        }
        return best.map { ($0.0, $0.1) }
    }
}

// MARK: - Services en ligne

/// Requêtes vers MusicBrainz (1 par seconde au plus), Cover Art Archive, iTunes, Wikidata.
public final class MetadataClient: @unchecked Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)
    public static let userAgent = "ClassicPod/1.3 ( https://sadjo.github.io/classicpod/ )"
    let fetch: Fetch
    let limiter: RateLimiter

    public init(minInterval: Double = 1.1, fetch: Fetch? = nil) {
        self.fetch = fetch ?? { req in
            let (d, r) = try await URLSession.shared.data(for: req)
            return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
        }
        limiter = RateLimiter(interval: minInterval)
    }

    func get(_ url: URL, musicBrainz: Bool = false) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if musicBrainz { await limiter.wait() }
        do { return try await fetch(req) } catch { throw SourceError.network(error) }
    }

    func json(_ url: URL, musicBrainz: Bool = false) async throws -> [String: Any] {
        var (d, status) = try await get(url, musicBrainz: musicBrainz)
        if status == 503 && musicBrainz {                       // MusicBrainz ralentit : une nouvelle tentative
            try await Task.sleep(nanoseconds: 3_000_000_000)
            (d, status) = try await get(url, musicBrainz: true)
        }
        if let e = SourceError.http(status) { throw e }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    /// Valeur de requête Lucene échappée.
    static func lucene(_ s: String) -> String {
        var out = ""
        for ch in s {
            if "+-&|!(){}[]^\"~*?:\\/".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return "\"" + out + "\""
    }

    static func mbURL(_ path: String, _ query: [String: String]) -> URL {
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/" + path)!
        c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "fmt", value: "json")]
        // « + » non encodé par URLComponents : serait lu comme une espace.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    public func searchReleases(artist: String, album: String) async throws -> [MBRelease] {
        var q = "release:" + Self.lucene(album)
        if !artist.isEmpty { q += " AND artist:" + Self.lucene(artist) }
        let d = try await json(Self.mbURL("release", ["query": q, "limit": "10"]), musicBrainz: true)
        return (d["releases"] as? [[String: Any]] ?? []).map(MBParse.release)
    }

    public func release(_ id: String) async throws -> MBRelease {
        MBParse.release(try await json(Self.mbURL("release/" + id, ["inc": "recordings+artist-credits+genres+release-groups"]), musicBrainz: true))
    }

    public func searchRecordings(artist: String, title: String) async throws -> [[String: Any]] {
        var q = "recording:" + Self.lucene(title)
        if !artist.isEmpty { q += " AND artist:" + Self.lucene(artist) }
        let d = try await json(Self.mbURL("recording", ["query": q, "limit": "10"]), musicBrainz: true)
        return d["recordings"] as? [[String: Any]] ?? []
    }

    /// Image (octets) si l'adresse répond par une image.
    func image(_ url: URL) async -> Data? {
        guard let (d, status) = try? await get(url), status == 200, d.count > 1000 else { return nil }
        let head = [UInt8](d.prefix(4))
        let isImage = head.starts(with: [0xFF, 0xD8]) || head.starts(with: [0x89, 0x50, 0x4E, 0x47])
        return isImage ? d : nil
    }

    /// Pochette : Cover Art Archive (sortie, puis groupe de sorties), sinon recherche iTunes.
    public func cover(release: MBRelease?, artist: String, album: String) async -> Data? {
        if let r = release {
            for u in ["https://coverartarchive.org/release/\(r.id)/front-1200"]
                + (r.releaseGroupID.map { ["https://coverartarchive.org/release-group/\($0)/front-1200"] } ?? []) {
                if let d = await image(URL(string: u)!) { return d }
            }
        }
        return await itunesCover(artist: artist, album: album)
    }

    public func itunesCover(artist: String, album: String) async -> Data? {
        guard !album.isEmpty, var c = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        c.queryItems = [URLQueryItem(name: "term", value: artist + " " + album), URLQueryItem(name: "entity", value: "album"),
                        URLQueryItem(name: "limit", value: "10")]
        guard let u = c.url, let d = try? await json(u) else { return nil }
        let pick = (d["results"] as? [[String: Any]] ?? []).first {
            Similarity.ratio(str($0["collectionName"]), album) >= 0.8
                && (artist.isEmpty || Similarity.ratio(str($0["artistName"]), artist) >= 0.8)
        }
        guard let art = pick.map({ str($0["artworkUrl100"]) }), !art.isEmpty,
              let big = URL(string: art.replacingOccurrences(of: "100x100bb", with: "1200x1200bb")) else { return nil }
        return await image(big)
    }

    /// Photo d'artiste : fiche MusicBrainz → Wikidata (image P18) → Wikimedia Commons.
    public func artistPhoto(name: String, artistID: String?) async -> Data? {
        var id = artistID
        if id == nil {
            let q = "artist:" + Self.lucene(name)
            guard let d = try? await json(Self.mbURL("artist", ["query": q, "limit": "5"]), musicBrainz: true) else { return nil }
            id = (d["artists"] as? [[String: Any]] ?? []).first { normalizeName(str($0["name"])) == normalizeName(name) && (int($0["score"]) ?? 0) >= 90 }
                .map { str($0["id"]) }
        }
        guard let id, !id.isEmpty,
              let a = try? await json(Self.mbURL("artist/" + id, ["inc": "url-rels"]), musicBrainz: true) else { return nil }
        let wikidata = (a["relations"] as? [[String: Any]] ?? []).first { str($0["type"]) == "wikidata" }
            .flatMap { ($0["url"] as? [String: Any]).map { str($0["resource"]) } }
        guard let qid = wikidata?.split(separator: "/").last.map(String.init), qid.hasPrefix("Q"),
              let e = try? await json(URL(string: "https://www.wikidata.org/wiki/Special:EntityData/\(qid).json")!),
              let entity = (e["entities"] as? [String: Any])?[qid] as? [String: Any],
              let p18 = ((entity["claims"] as? [String: Any])?["P18"] as? [[String: Any]])?.first,
              let file = ((p18["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? String,
              let enc = file.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let u = URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(enc)?width=600") else { return nil }
        return await image(u)
    }
}

/// Espacement minimal entre deux requêtes (règle de MusicBrainz : une par seconde).
public actor RateLimiter {
    let interval: Double
    var next = Date.distantPast
    public init(interval: Double) { self.interval = interval }
    public func wait() async {
        let now = Date()
        let at = max(now, next)
        next = at.addingTimeInterval(interval)
        let delay = at.timeIntervalSince(now)
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
    }
}

// MARK: - Traitement d'un album

/// Résultat du traitement d'un album : décision, corrections et images à enregistrer.
public struct EnrichResult: Sendable {
    public var decision: AlbumDecision
    public var corrections: [String: LocalCorrection] = [:]
    /// Photo d'artiste trouvée (clé normalisée → octets, ou nil si aucune).
    public var artistPhoto: (key: String, data: Data?)?
    public var cover: Data?
}

public struct MetadataEnricher: Sendable {
    public let client: MetadataClient
    public init(client: MetadataClient = MetadataClient()) { self.client = client }

    /// Signature des fichiers d'un album (l'album est retraité si elle change).
    public static func signature(_ a: LocalAlbum) -> String {
        MD5.hex(a.entries.map { "\($0.file.path):\($0.file.size)" }.sorted().joined(separator: "\n"))
    }

    /// Albums à traiter : sans décision, ou dont les fichiers ont changé (sauf « Laisser tel quel ») ; « rien trouvé »
    /// retenté au bout de 30 jours.
    public static func pending(_ lib: LocalLibrary) -> [LocalAlbum] {
        lib.rawAlbums.filter { a in
            guard let d = lib.index.decisions[a.key] else { return true }
            if d.state == .kept { return false }
            if d.signature != signature(a) { return true }
            return d.state == .notFound && Date().timeIntervalSince(d.date) > 30 * 86400
        }
    }

    /// Reconnaît un album (ou un titre isolé) et prépare corrections, pochette et photo d'artiste.
    public func process(_ a: LocalAlbum, index: LocalIndex) async throws -> EnrichResult {
        let sig = Self.signature(a)
        let q = AlbumQuery(a)
        let lonely = a.entries.count == 1 && (a.title.isEmpty || a.entries[0].file.inferred.contains("album"))
        var release: MBRelease?
        var corrections: [String: LocalCorrection] = [:]
        var decision = AlbumDecision(state: .notFound, signature: sig)

        if lonely, let item = q.items.first, !item.title.isEmpty {
            let recs = try await client.searchRecordings(artist: primaryArtist(item.artist), title: item.title)
            if let (t, r) = Matcher.pickRecording(item, recs), let f = index.files[item.path] {
                var c = LocalCorrection()
                c.releaseID = r.id; c.artistID = r.artistID
                if Similarity.ratio(f.tags.title, t.title) >= 0.6 || f.inferred.contains("title") { c.title = t.title }
                if f.tags.artist.isEmpty || f.inferred.contains("artist") || Similarity.ratio(f.tags.artist, t.artist) >= 0.6 { c.artist = t.artist }
                if f.tags.album.isEmpty || f.inferred.contains("album") { c.album = r.title; c.albumArtist = LocalLibrary.displayArtist(r.artist) }
                if f.tags.year == nil { c.year = r.year }
                corrections[item.path] = c
                release = r
                decision = AlbumDecision(state: .applied, signature: sig)
            }
        } else if !a.title.isEmpty {
            let found = try await client.searchReleases(artist: q.artist, album: q.album)
            // Détail (titres et durées) des 3 sorties les plus prometteuses d'après le nom et le nombre de pistes.
            let short = found.map { ($0, Matcher.score(q, $0).score) }.sorted { $0.1 > $1.1 }.prefix(3).filter { $0.1 >= 0.35 }
            var detailed: [MBRelease] = []
            for (r, _) in short { if let d = try? await client.release(r.id) { detailed.append(d) } }
            switch Matcher.decide(q, detailed) {
            case .sure(let r):
                release = r
                corrections = Matcher.corrections(q, r, files: index.files)
                decision = AlbumDecision(state: .applied, signature: sig)
            case .review(let proposals):
                decision = AlbumDecision(state: .review, proposals: proposals, signature: sig)
            case .none:
                break
            }
        }

        var result = EnrichResult(decision: decision, corrections: corrections)
        // Pochette : seulement si l'album n'en a pas (ou si on a reconnu l'album : image officielle en grand).
        if release != nil || a.cover == nil {
            result.cover = await client.cover(release: release, artist: release?.artist ?? q.artist, album: release?.title ?? q.album)
        }
        // Photo d'artiste (une fois par artiste ; pas pour les compilations).
        let artistName = release.map { LocalLibrary.displayArtist($0.artist) } ?? a.artist
        let key = normalizeName(artistName)
        if !key.isEmpty, artistName != LocalLibrary.variousArtists, index.artistPhotos[key] == nil {
            result.artistPhoto = (key, await client.artistPhoto(name: artistName, artistID: release?.artistID))
        }
        return result
    }

    /// Choix de l'utilisateur dans « À vérifier » : corrections de la sortie choisie.
    public func apply(_ releaseID: String, to a: LocalAlbum, index: LocalIndex) async throws -> EnrichResult {
        let r = try await client.release(releaseID)
        var result = EnrichResult(decision: AlbumDecision(state: .applied, signature: Self.signature(a)),
                                  corrections: Matcher.corrections(AlbumQuery(a), r, files: index.files, origin: .user))
        result.cover = await client.cover(release: r, artist: r.artist, album: r.title)
        return result
    }
}

public extension LocalIndex {
    /// Enregistre le résultat d'un album ; les images sont écrites dans coversDir.
    mutating func store(_ r: EnrichResult, album: LocalAlbum, coversDir: URL) {
        decisions[album.key] = r.decision
        var coverName: String?
        if let d = r.cover {
            let name = MD5.hex(d.base64EncodedString()) + ".img"
            try? d.write(to: coversDir.appendingPathComponent(name), options: .atomic)
            coverName = name
        }
        if r.decision.state == .applied {
            for e in album.entries where r.corrections[e.file.path] == nil { corrections[e.file.path] = nil }
            for (p, var c) in r.corrections {
                c.cover = coverName
                corrections[p] = c
            }
        }
        if coverName != nil, r.decision.state != .applied {
            // Album non reconnu mais pochette trouvée (iTunes) : gardée seule.
            for e in album.entries {
                var c = corrections[e.file.path] ?? LocalCorrection()
                c.cover = coverName
                corrections[e.file.path] = c
            }
        }
        if let (k, data) = r.artistPhoto {
            if let data {
                let name = "artiste-" + MD5.hex(data.base64EncodedString()) + ".img"
                try? data.write(to: coversDir.appendingPathComponent(name), options: .atomic)
                artistPhotos[k] = name
            } else {
                artistPhotos[k] = ""
            }
        }
    }
}
