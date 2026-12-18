import Foundation

/// Parcours du dossier « Mes fichiers » : fichiers audio et images de dossier (cover.jpg…), relus seulement s'ils ont
/// changé. La lecture des tags est fournie par l'app (AVFoundation sur l'iPhone) ; les FLAC sont lus ici (FLACTags).
public enum LocalScanner {
    /// Tags et pochette intégrée d'un fichier.
    public typealias Reader = @Sendable (URL) async -> (LocalTags, Data?)

    /// Dossiers jamais parcourus (dépôt temporaire d'« Ouvrir avec », fichiers en cours de réception).
    public static let skipped: Set<String> = ["Inbox", ".Trash"]
    /// Noms d'image de dossier, par ordre de préférence.
    static let folderImageNames = ["cover", "folder", "front", "album", "albumart", "pochette"]

    /// Fichiers trouvés : chemin relatif → (taille, date).
    public static func list(root: URL, formats: Set<String> = LocalFormats.apple) -> (audio: [String: (Int64, Double)], images: [String: [String]]) {
        var audio: [String: (Int64, Double)] = [:]
        var images: [String: [String]] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return ([:], [:]) }
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let full = u.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(base) else { continue }
            let rel = String(full.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if v?.isDirectory == true {
                if skipped.contains(u.lastPathComponent) { en.skipDescendants() }
                continue
            }
            let ext = u.pathExtension.lowercased()
            if formats.contains(ext) {
                audio[rel] = (Int64(v?.fileSize ?? 0), v?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            } else if LocalFormats.images.contains(ext) {
                images[(rel as NSString).deletingLastPathComponent, default: []].append(rel)
            }
        }
        return (audio, images)
    }

    /// Meilleure image d'un dossier : nom connu (cover.jpg…), sinon la seule image du dossier.
    static func folderImage(_ candidates: [String]) -> String? {
        for n in folderImageNames {
            if let f = candidates.first(where: { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() == n }) { return f }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Met l'index à jour : nouveaux fichiers et fichiers modifiés lus, disparus retirés. Les pochettes intégrées sont
    /// écrites dans coversDir (nom = empreinte de l'image : une seule copie par album). Renvoie le nombre de fichiers lus.
    @discardableResult
    public static func scan(root: URL, coversDir: URL, index: inout LocalIndex, formats: Set<String> = LocalFormats.apple,
                            reader: Reader, progress: (@Sendable (Int, Int) -> Void)? = nil) async -> Int {
        let (audio, images) = list(root: root, formats: formats)
        index.prune(keeping: Set(audio.keys))
        index.folderImages = images.compactMapValues(folderImage)
        let todo = audio.filter { index.needsRead($0.key, size: $0.value.0, modified: $0.value.1) }.keys.sorted()
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        for (i, path) in todo.enumerated() {
            progress?(i, todo.count)
            let url = root.appendingPathComponent(path)
            var (tags, picture): (LocalTags, Data?)
            if url.pathExtension.lowercased() == "flac", let f = FLACTags.read(url) { (tags, picture) = f }
            else { (tags, picture) = await reader(url) }
            let inferred = PathTags.fill(&tags, path: path)
            var cover: String?
            if let picture, picture.count > 200 {
                let name = MD5.hex(picture.base64EncodedString()) + ".img"
                let target = coversDir.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: target.path) { try? picture.write(to: target, options: .atomic) }
                cover = name
            }
            let (size, modified) = audio[path]!
            var file = LocalFile(path: path, size: size, modified: modified, tags: tags, embeddedCover: cover)
            file.inferred = inferred
            index.files[path] = file
        }
        progress?(todo.count, todo.count)
        return todo.count
    }

    /// Images du dossier des pochettes qui ne servent plus.
    public static func cleanCovers(_ coversDir: URL, index: LocalIndex) {
        let used = index.usedCovers
        for u in (try? FileManager.default.contentsOfDirectory(at: coversDir, includingPropertiesForKeys: nil)) ?? []
        where !used.contains(u.lastPathComponent) {
            try? FileManager.default.removeItem(at: u)
        }
    }
}

/// Lecture des métadonnées d'un FLAC : STREAMINFO (durée), VORBIS_COMMENT (tags), PICTURE (pochette).
public enum FLACTags {
    public static func read(_ url: URL) -> (LocalTags, Data?)? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let magic = try? h.read(upToCount: 4), magic == Data("fLaC".utf8) else { return nil }
        var blocks: [(Int, Data)] = []
        while true {
            guard let head = try? h.read(upToCount: 4), head.count == 4 else { break }
            let last = head[0] & 0x80 != 0, type = Int(head[0] & 0x7f)
            let len = Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3])
            if [0, 4, 6].contains(type) {
                guard let d = try? h.read(upToCount: len), d.count == len else { break }
                blocks.append((type, d))
            } else if (try? h.seek(toOffset: h.offset() + UInt64(len))) == nil { break }
            if last { break }
        }
        return parse(blocks)
    }

    static func parse(_ blocks: [(Int, Data)]) -> (LocalTags, Data?) {
        var t = LocalTags()
        var picture: Data?
        for (type, raw) in blocks {
            let d = [UInt8](raw)
            switch type {
            case 0 where d.count >= 18:
                let rate = Int(d[10]) << 12 | Int(d[11]) << 4 | Int(d[12]) >> 4
                let samples = Int(d[13] & 0x0f) << 32 | Int(d[14]) << 24 | Int(d[15]) << 16 | Int(d[16]) << 8 | Int(d[17])
                if rate > 0 { t.duration = Int((Double(samples) / Double(rate)).rounded()) }
            case 4:
                for (k, v) in vorbisComments(d) { apply(&t, k, v) }
            case 6 where picture == nil:
                picture = pictureData(d)
            default: break
            }
        }
        return (t, picture)
    }

    static func vorbisComments(_ d: [UInt8]) -> [(String, String)] {
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= d.count else { return nil }
            defer { i += 4 }
            return Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24
        }
        guard let vendor = u32(), i + vendor <= d.count else { return [] }
        i += vendor
        guard let n = u32() else { return [] }
        var out: [(String, String)] = []
        for _ in 0..<min(n, 1000) {
            guard let len = u32(), i + len <= d.count else { break }
            let s = String(decoding: d[i..<i + len], as: UTF8.self)
            i += len
            if let eq = s.firstIndex(of: "=") { out.append((s[..<eq].uppercased(), String(s[s.index(after: eq)...]))) }
        }
        return out
    }

    /// Champs Vorbis (FLAC, Ogg) → tags.
    public static func apply(_ t: inout LocalTags, _ key: String, _ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        func number(_ s: String) -> Int { Int(s.split(separator: "/").first.map(String.init) ?? "") ?? 0 }
        switch key {
        case "TITLE": if t.title.isEmpty { t.title = v }
        case "ARTIST": t.artist = t.artist.isEmpty ? v : t.artist
        case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST": if t.albumArtist.isEmpty { t.albumArtist = v }
        case "ALBUM": if t.album.isEmpty { t.album = v }
        case "GENRE": if t.genre.isEmpty { t.genre = v }
        case "TRACKNUMBER": if t.track == 0 { t.track = number(v) }
        case "DISCNUMBER": if t.disc == 0 { t.disc = number(v) }
        case "DATE", "YEAR", "ORIGINALDATE": if t.year == nil, let y = Int(v.prefix(4)), y > 1000 { t.year = y }
        default: break
        }
    }

    static func pictureData(_ d: [UInt8]) -> Data? {
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= d.count else { return nil }
            defer { i += 4 }
            return Int(d[i]) << 24 | Int(d[i + 1]) << 16 | Int(d[i + 2]) << 8 | Int(d[i + 3])
        }
        guard let type = u32(), let mimeLen = u32(), i + mimeLen <= d.count else { return nil }
        _ = type
        i += mimeLen
        guard let descLen = u32(), i + descLen <= d.count else { return nil }
        i += descLen + 16
        guard let len = u32(), i + len <= d.count, len > 0 else { return nil }
        return Data(d[i..<i + len])
    }
}
