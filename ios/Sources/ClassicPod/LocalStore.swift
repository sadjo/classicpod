#if os(iOS)
import AVFoundation
import ClassicPodCore
import Foundation
import Observation
import os
import UIKit

/// « Mes fichiers » : musique de l'utilisateur dans le dossier Documents de l'app (visible dans Fichiers, « Sur mon
/// iPhone › ClassicPod », et dans le partage de fichiers du Finder / d'iTunes). Index, pochettes et photos dans
/// Application Support/MesFichiers (hors sauvegarde). Après chaque changement, les albums sont reconnus en ligne
/// (MusicBrainz) un par un, si le réglage le permet.
@MainActor @Observable
final class LocalStore {
    /// Connexion unique « Mes fichiers » (lue par Connection.makeSource).
    nonisolated static let sourceID = "mes-fichiers"
    nonisolated static let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    nonisolated static let dataDir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MesFichiers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        var u = d; try? u.setResourceValues(v)
        return d
    }()
    nonisolated static let coversDir = dataDir.appendingPathComponent("pochettes", isDirectory: true)
    nonisolated static let source = LocalSource(id: sourceID, root: root, coversDir: coversDir, index: loadIndex())

    private(set) var index: LocalIndex
    /// Parcours en cours (fichiers lus / à lire).
    private(set) var scanning: (done: Int, total: Int)?
    /// Import en cours (fichiers copiés / à copier).
    private(set) var importing: (done: Int, total: Int)?
    /// Mise à jour en ligne : album en cours, albums faits / à faire, raison d'attendre.
    private(set) var enriching: String?
    private(set) var enrichDone = 0
    private(set) var enrichTotal = 0
    private(set) var enrichPaused: String?

    /// Prévenu après chaque changement de la bibliothèque (listes et écrans rafraîchis).
    @ObservationIgnored var onChange: () -> Void = {}
    /// Mise à jour en ligne autorisée maintenant (réglage, réseau, 4G / 5G) : nil = oui, sinon la raison d'attendre.
    @ObservationIgnored var enrichBlocker: () -> String? = { nil }
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var rescanAgain = false
    @ObservationIgnored private var enrichTask: Task<Void, Never>?
    @ObservationIgnored private let enricher = MetadataEnricher()
    @ObservationIgnored private let log = Logger(subsystem: "me.sadjo.classicpod", category: "mes-fichiers")

    init() {
        index = Self.source.library.index
        try? FileManager.default.createDirectory(at: Self.coversDir, withIntermediateDirectories: true)
    }

    var library: LocalLibrary { Self.source.library }
    var isEmpty: Bool { index.isEmpty }
    var reviewCount: Int { index.decisions.values.filter { $0.state == .review }.count }

    nonisolated static func loadIndex() -> LocalIndex {
        guard let d = try? Data(contentsOf: dataDir.appendingPathComponent("index.json")),
              let i = try? JSONDecoder().decode(LocalIndex.self, from: d) else { return LocalIndex() }
        return i
    }

    private func save() {
        Self.source.update(index)
        let i = index
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(i) { try? d.write(to: Self.dataDir.appendingPathComponent("index.json"), options: .atomic) }
        }
        onChange()
    }

    // MARK: - Parcours

    /// Relit le dossier (lancement, retour au premier plan, import, transfert) ; un seul parcours à la fois.
    func rescan() {
        guard scanTask == nil else { rescanAgain = true; return }
        scanTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                rescanAgain = false
                adoptInbox()
                var idx = index
                let n = await LocalScanner.scan(root: Self.root, coversDir: Self.coversDir, index: &idx, reader: Self.readTags) { [weak self] done, total in
                    Task { @MainActor in self?.scanning = total > 0 && done < total ? (done, total) : nil }
                }
                // Corrections et décisions faites pendant le parcours (mise à jour en ligne) : gardées.
                idx.corrections.merge(index.corrections.filter { idx.files[$0.key] != nil }) { _, new in new }
                idx.decisions.merge(index.decisions) { _, new in new }
                idx.artistPhotos.merge(index.artistPhotos) { _, new in new }
                let changed = n > 0 || idx.files.count != index.files.count || idx.folderImages != index.folderImages
                index = idx
                scanning = nil
                if changed {
                    save()
                    LocalScanner.cleanCovers(Self.coversDir, index: index)
                    log.notice("parcours : \(n) fichier(s) lu(s), \(self.index.files.count) au total")
                }
            } while rescanAgain
            scanTask = nil
            resumeEnrichment()
        }
    }

    /// Parcours un peu plus tard (fichiers reçus en rafale par le transfert Wi-Fi).
    func rescanSoon() {
        soonTask?.cancel()
        soonTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.rescan() }
        }
    }
    @ObservationIgnored private var soonTask: Task<Void, Never>?

    /// Fichiers reçus par « Ouvrir avec » / « Partager » (Documents/Inbox) : rangés à la racine.
    private func adoptInbox() {
        let inbox = Self.root.appendingPathComponent("Inbox")
        guard let list = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return }
        for u in list where LocalFormats.isAudio(u.path) {
            try? FileManager.default.moveItem(at: u, to: uniqueTarget(Self.root.appendingPathComponent(u.lastPathComponent)))
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: inbox.path))?.isEmpty ?? false { try? FileManager.default.removeItem(at: inbox) }
    }

    /// Tags et pochette intégrée (AVFoundation : MP3, AAC / ALAC, WAV, AIFF).
    nonisolated static let readTags: LocalScanner.Reader = { url in
        var t = LocalTags()
        var picture: Data?
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.isNumeric { t.duration = Int(d.seconds.rounded()) }
        var items = (try? await asset.load(.commonMetadata)) ?? []
        for f in (try? await asset.load(.availableMetadataFormats)) ?? [] { items += (try? await asset.loadMetadata(for: f)) ?? [] }
        for item in items {
            let key = item.commonKey?.rawValue ?? item.identifier?.rawValue ?? ""
            if key == AVMetadataKey.commonKeyArtwork.rawValue || key.hasSuffix("APIC") || key.hasSuffix("covr") {
                if picture == nil { picture = try? await item.load(.dataValue) }
                continue
            }
            let s = ((try? await item.load(.stringValue)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = item.identifier?.rawValue ?? ""
            switch key {
            case AVMetadataKey.commonKeyTitle.rawValue: if t.title.isEmpty { t.title = s }
            case AVMetadataKey.commonKeyArtist.rawValue: if t.artist.isEmpty { t.artist = s }
            case AVMetadataKey.commonKeyAlbumName.rawValue: if t.album.isEmpty { t.album = s }
            case AVMetadataKey.commonKeyType.rawValue: if t.genre.isEmpty { t.genre = s }
            case AVMetadataKey.commonKeyCreationDate.rawValue: if t.year == nil, let y = Int(s.prefix(4)), y > 1000 { t.year = y }
            default:
                // Champs propres à chaque format : artiste de l'album, piste, disque, année, genre.
                if id.hasSuffix("TPE2") || id.hasSuffix("aART") || id.hasSuffix("TP2") { if t.albumArtist.isEmpty { t.albumArtist = s } }
                else if id.hasSuffix("TRCK") || id.hasSuffix("TRK") { if t.track == 0 { t.track = Int(s.split(separator: "/").first ?? "") ?? 0 } }
                else if id.hasSuffix("TPOS") || id.hasSuffix("TPA") { if t.disc == 0 { t.disc = Int(s.split(separator: "/").first ?? "") ?? 0 } }
                else if id.hasSuffix("trkn") || id.hasSuffix("disk") {
                    // MP4 : numéro sur 8 octets (2 réservés, numéro, total).
                    if let d = try? await item.load(.dataValue), d.count >= 4 {
                        let n = Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3])
                        if id.hasSuffix("trkn") { if t.track == 0 { t.track = n } } else if t.disc == 0 { t.disc = n }
                    }
                }
                else if id.hasSuffix("TYER") || id.hasSuffix("TDRC") || id.hasSuffix("%A9day") || id.hasSuffix("©day") {
                    if t.year == nil, let y = Int(s.prefix(4)), y > 1000 { t.year = y }
                }
                else if id.hasSuffix("TCON") || id.hasSuffix("%A9gen") || id.hasSuffix("©gen") { if t.genre.isEmpty { t.genre = s } }
                else if id.hasSuffix("TIT2") { if t.title.isEmpty { t.title = s } }
                else if id.hasSuffix("TPE1") { if t.artist.isEmpty { t.artist = s } }
                else if id.hasSuffix("TALB") { if t.album.isEmpty { t.album = s } }
            }
        }
        // Genre ID3v1 « (17) » : numéro seul, sans nom ; ignoré.
        if t.genre.hasPrefix("("), t.genre.hasSuffix(")") { t.genre = "" }
        return (t, picture)
    }

    // MARK: - Import (Fichiers)

    /// Copie dans Documents les fichiers ou dossiers choisis dans Fichiers (dossier : son nom est gardé).
    func importItems(_ urls: [URL]) async -> Int {
        var files: [(URL, String)] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let base = u.deletingLastPathComponent().path
                let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                while let f = en?.nextObject() as? URL {
                    let ext = f.pathExtension.lowercased()
                    guard LocalFormats.isAudio(f.path) || LocalFormats.images.contains(ext) else { continue }
                    let rel = String(f.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if let r = safeRelativePath(rel) { files.append((f, r)) }
                }
                // Copie pendant que l'accès au dossier est ouvert.
                await copy(files)
                files = []
            } else if LocalFormats.isAudio(u.path) {
                await copy([(u, u.lastPathComponent)])
            }
        }
        let n = importing?.done ?? 0
        importing = nil
        rescan()
        return n
    }

    private func copy(_ list: [(URL, String)]) async {
        let fm = FileManager.default
        let total = (importing?.total ?? 0) + list.count
        var done = importing?.done ?? 0
        importing = (done, total)
        let needed = list.reduce(Int64(0)) { $0 + Int64((try? $1.0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        guard needed + TransferCore.margin <= Self.freeSpace() else {
            onError?(tr("Espace insuffisant sur l'iPhone"))
            return
        }
        for (src, rel) in list {
            let target = Self.root.appendingPathComponent(rel)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try? fm.removeItem(at: target) }
            do { try fm.copyItem(at: src, to: target); done += 1 } catch { log.error("copie \(rel, privacy: .public) : \(error.localizedDescription, privacy: .public)") }
            importing = (done, total)
            await Task.yield()
        }
    }

    @ObservationIgnored var onError: ((String) -> Void)?

    private func uniqueTarget(_ u: URL) -> URL {
        let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension, dir = u.deletingLastPathComponent()
        var t = u, n = 2
        while FileManager.default.fileExists(atPath: t.path) {
            t = dir.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return t
    }

    nonisolated static func freeSpace() -> Int64 {
        (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    // MARK: - Suppression

    /// Supprime des fichiers (titre, album, dossier) ; les dossiers vidés sont retirés.
    func delete(paths: [String]) {
        let fm = FileManager.default
        for p in paths {
            let u = Self.root.appendingPathComponent(p)
            try? fm.removeItem(at: u)
            var dir = u.deletingLastPathComponent()
            while dir.path.count > Self.root.path.count,
                  let rest = try? fm.contentsOfDirectory(atPath: dir.path), rest.allSatisfy({ $0.hasPrefix(".") || LocalFormats.images.contains(($0 as NSString).pathExtension.lowercased()) }) {
                try? fm.removeItem(at: dir)
                dir = dir.deletingLastPathComponent()
            }
        }
        rescan()
    }

    func deleteFolder(_ path: String) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(path))
        rescan()
    }

    func deleteAll() {
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: u)
        }
        index = LocalIndex()
        save()
        LocalScanner.cleanCovers(Self.coversDir, index: index)
    }

    // MARK: - Mise à jour en ligne

    /// Lance (ou relance) la file : albums nouveaux ou modifiés, un par un.
    func resumeEnrichment() {
        guard enrichTask == nil else { return }
        let todo = MetadataEnricher.pending(library)
        guard !todo.isEmpty else { enrichPaused = nil; return }
        if let why = enrichBlocker() { enrichPaused = why; onChange(); return }
        enrichPaused = nil
        enrichDone = 0
        enrichTotal = todo.count
        enrichTask = Task { [weak self] in
            await self?.runEnrichment()
            self?.enrichTask = nil
            self?.enriching = nil
            self?.onChange()
        }
    }

    private func runEnrichment() async {
        var failures = 0
        while !Task.isCancelled {
            guard let a = MetadataEnricher.pending(library).first else { return }
            if let why = enrichBlocker() { enrichPaused = why; return }
            enriching = a.title.isEmpty ? a.entries.first?.title : a.title
            enrichTotal = max(enrichTotal, enrichDone + MetadataEnricher.pending(library).count)
            onChange()
            do {
                let r = try await enricher.process(a, index: index)
                // Album modifié pendant la recherche (fichiers retirés) : résultat ignoré, l'album sera repris.
                guard library.rawAlbum(key: a.key).map(MetadataEnricher.signature) == r.decision.signature else { continue }
                index.store(r, album: a, coversDir: Self.coversDir)
                enrichDone += 1
                failures = 0
                log.notice("infos « \(a.title, privacy: .public) » : \(r.decision.state.rawValue, privacy: .public)")
                save()
            } catch {
                failures += 1
                log.error("infos « \(a.title, privacy: .public) » : \(error.localizedDescription, privacy: .public)")
                if failures >= 3 { enrichPaused = tr("services injoignables, nouvel essai plus tard"); return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stopEnrichment() { enrichTask?.cancel(); enrichTask = nil; enriching = nil }

    /// « Rechercher à nouveau » : la décision est oubliée, l'album repasse dans la file.
    func retry(album key: String) {
        index.decisions[key] = nil
        save()
        resumeEnrichment()
    }

    /// « Annuler les corrections » : retour aux tags des fichiers, plus de changement automatique.
    func revert(album key: String) {
        guard let a = library.rawAlbum(key: key) else { return }
        index.revert(album: key, paths: a.entries.map(\.file.path))
        save()
    }

    /// « Laisser tel quel » (À vérifier).
    func keepAsIs(album key: String) {
        index.decisions[key]?.state = .kept
        index.decisions[key]?.proposals = []
        save()
    }

    /// Proposition choisie dans « À vérifier ».
    func choose(_ p: ReleaseProposal, album key: String) async throws {
        guard let a = library.rawAlbum(key: key) else { return }
        let r = try await enricher.apply(p.releaseID, to: a, index: index)
        index.store(r, album: a, coversDir: Self.coversDir)
        save()
    }
}
#endif
