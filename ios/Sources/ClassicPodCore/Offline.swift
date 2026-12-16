import Foundation

/// Index des titres gardés sur l'iPhone (écoute hors ligne) : titres gardés seuls, albums et playlists gardés entiers.
/// Un fichier n'est effacé que lorsque plus rien ne le référence (titre seul, album ou playlist).
public struct OfflineIndex: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var track: Track
        /// Nom du fichier dans le dossier hors ligne ; nil tant que le téléchargement n'est pas fait.
        public var file: String?
        public var size: Int64
        public var added: Date
        public init(track: Track, file: String? = nil, size: Int64 = 0, added: Date = Date()) {
            self.track = track; self.file = file; self.size = size; self.added = added
        }
    }

    /// Album ou playlist gardé entier.
    public struct Group: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable { case album, playlist }
        public var id: ItemID
        public var kind: Kind
        public var title: String
        public var subtitle: String
        public var cover: CoverRef?
        public var trackKeys: [String]
        public var added: Date
        public init(id: ItemID, kind: Kind, title: String, subtitle: String = "", cover: CoverRef? = nil,
                    trackKeys: [String], added: Date = Date()) {
            self.id = id; self.kind = kind; self.title = title; self.subtitle = subtitle; self.cover = cover
            self.trackKeys = trackKeys; self.added = added
        }
    }

    public var entries: [String: Entry] = [:]
    public var singles: Set<String> = []
    public var groups: [Group] = []

    public init() {}

    // MARK: - Reconnaissance par le contenu
    // Certains serveurs (Audio Station) renumérotent les morceaux quand leurs fichiers changent d'emplacement : un titre
    // gardé est alors retrouvé par sa signature (connexion, artiste, album, disque, numéro, titre) et adopte le nouvel
    // identifiant, sans être retéléchargé.

    public static func signature(_ t: Track) -> String {
        let artiste = (t.albumArtist.isEmpty ? t.artist : t.albumArtist).lowercased()
        return [t.id.source, artiste, t.album.lowercased(), "\(t.disc)", "\(t.track)", t.title.lowercased()].joined(separator: "|")
    }

    /// Clé de l'entrée d'un titre : par identifiant, sinon par signature.
    public func entryKey(for t: Track) -> String? {
        if entries[t.id.key] != nil { return t.id.key }
        let sig = Self.signature(t)
        return entries.first { $0.value.track.id.source == t.id.source && Self.signature($0.value.track) == sig }?.key
    }

    /// Le titre reprend l'entrée de même signature sous son nouvel identifiant ; true si une entrée a été reprise.
    @discardableResult
    public mutating func adopt(_ t: Track) -> Bool {
        guard entries[t.id.key] == nil, let old = entryKey(for: t), old != t.id.key, var e = entries.removeValue(forKey: old) else { return false }
        e.track = t
        entries[t.id.key] = e
        if singles.remove(old) != nil { singles.insert(t.id.key) }
        for i in groups.indices { groups[i].trackKeys = groups[i].trackKeys.map { $0 == old ? t.id.key : $0 } }
        return true
    }

    /// Album ou playlist gardé : par identifiant, sinon par nom (même connexion, même type), qui adopte alors l'identifiant.
    public mutating func adoptGroup(id: ItemID, kind: Group.Kind, title: String) -> Group? {
        if let g = group(id) { return g }
        guard let i = groups.firstIndex(where: { $0.id.source == id.source && $0.kind == kind && $0.title.lowercased() == title.lowercased() }) else { return nil }
        groups[i].id = id
        return groups[i]
    }

    // MARK: - Lecture

    /// Titre disponible hors ligne (téléchargement terminé).
    public func isKept(_ id: ItemID) -> Bool { entries[id.key]?.file != nil }
    /// Titre demandé (téléchargé ou en attente).
    public func isWanted(_ id: ItemID) -> Bool { entries[id.key] != nil }
    public func group(_ id: ItemID) -> Group? { groups.first { $0.id == id } }

    /// Titres en attente de téléchargement, dans l'ordre de la demande.
    public var pending: [Track] {
        entries.values.filter { $0.file == nil }.sorted { $0.added < $1.added }.map(\.track)
    }
    /// Titres disponibles, triés par artiste, album, disque, numéro.
    public var keptTracks: [Track] {
        entries.values.filter { $0.file != nil }.map(\.track).sorted {
            ($0.artist.lowercased(), $0.album.lowercased(), $0.disc, $0.track, $0.title.lowercased())
                < ($1.artist.lowercased(), $1.album.lowercased(), $1.disc, $1.track, $1.title.lowercased())
        }
    }
    /// Titres d'un album ou d'une playlist gardés, dans l'ordre d'origine (ceux qui sont téléchargés).
    public func tracks(of g: Group) -> [Track] { g.trackKeys.compactMap { k in entries[k].flatMap { $0.file != nil ? $0.track : nil } } }
    public var totalSize: Int64 { entries.values.reduce(0) { $0 + $1.size } }
    public var isEmpty: Bool { entries.isEmpty }

    // MARK: - Modifications

    /// Garde des titres (seuls si group est nil) ; renvoie ceux qui sont à télécharger.
    @discardableResult
    public mutating func keep(_ tracks: [Track], group: Group? = nil, now: Date = Date()) -> [Track] {
        var todo: [Track] = []
        for t in tracks { adopt(t) }                      // déjà gardé sous un ancien identifiant : rien à retélécharger
        for (i, t) in tracks.enumerated() where entries[t.id.key] == nil {
            // Ordre de la demande conservé (même instant pour tout un album).
            entries[t.id.key] = Entry(track: t, added: now.addingTimeInterval(Double(i) / 1000))
            todo.append(t)
        }
        if var g = group {
            g.trackKeys = tracks.map(\.id.key)
            // Même album / playlist (identifiant, ou nom après renumérotation par le serveur) : remplacé, pas dupliqué.
            if let i = groups.firstIndex(where: { $0.id == g.id || ($0.id.source == g.id.source && $0.kind == g.kind && $0.title.lowercased() == g.title.lowercased()) }) {
                groups[i] = g
            } else { groups.append(g) }
        } else {
            tracks.forEach { singles.insert($0.id.key) }
        }
        return todo
    }

    /// Téléchargement terminé.
    public mutating func completed(_ id: ItemID, file: String, size: Int64) {
        guard entries[id.key] != nil else { return }
        entries[id.key]?.file = file
        entries[id.key]?.size = size
    }

    /// Retire un album ou une playlist ; renvoie les fichiers devenus inutiles.
    public mutating func removeGroup(_ id: ItemID) -> [String] {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return [] }
        let keys = groups.remove(at: i).trackKeys
        return purge(keys)
    }

    /// Retire un titre partout (seul, albums, playlists) ; renvoie son fichier s'il y en avait un.
    public mutating func removeTrack(_ id: ItemID) -> [String] {
        singles.remove(id.key)
        for i in groups.indices { groups[i].trackKeys.removeAll { $0 == id.key } }
        groups.removeAll { $0.trackKeys.isEmpty }
        return purge([id.key])
    }

    /// Titre abandonné (format non téléchargeable) : retiré sans fichier.
    public mutating func drop(_ id: ItemID) { _ = removeTrack(id) }

    /// Connexion supprimée : tout ce qui vient d'elle ; renvoie les fichiers à effacer.
    public mutating func removeSource(_ sourceID: String) -> [String] {
        let keys = entries.values.filter { $0.track.id.source == sourceID }.map { $0.track.id.key }
        singles.subtract(keys)
        groups.removeAll { $0.id.source == sourceID }
        for i in groups.indices { groups[i].trackKeys.removeAll { keys.contains($0) } }
        return purge(keys)
    }

    public mutating func removeAll() -> [String] {
        let files = entries.values.compactMap(\.file)
        self = OfflineIndex()
        return files
    }

    /// Efface les entrées qui ne sont plus référencées ; renvoie leurs fichiers.
    private mutating func purge(_ keys: [String]) -> [String] {
        let used = singles.union(groups.flatMap(\.trackKeys))
        var files: [String] = []
        for k in Set(keys) where !used.contains(k) {
            if let f = entries.removeValue(forKey: k)?.file { files.append(f) }
        }
        return files
    }

    /// Nom de fichier stable pour un titre (sans caractère spécial).
    public static func fileName(for id: ItemID, ext: String) -> String {
        let safe = id.key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return String(safe.prefix(120)) + "." + ext
    }

    /// Extension d'un fichier audio d'après son type MIME (repli : mp3).
    public static func ext(mime: String?, suggested: String?) -> String {
        if let s = suggested, let e = s.split(separator: ".").last.map(String.init)?.lowercased(),
           ["mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "aiff", "alac", "mp4"].contains(e) { return e }
        switch mime?.lowercased() ?? "" {
        case let m where m.contains("flac"): return "flac"
        case let m where m.contains("mp4") || m.contains("m4a") || m.contains("aac"): return "m4a"
        case let m where m.contains("ogg") || m.contains("opus"): return "ogg"
        case let m where m.contains("wav"): return "wav"
        default: return "mp3"
        }
    }
}
