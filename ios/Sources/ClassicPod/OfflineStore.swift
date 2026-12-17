#if os(iOS)
import ClassicPodCore
import Foundation
import Observation
import os
import UIKit

/// « Sur l'iPhone » : titres gardés pour l'écoute hors ligne (Application Support/HorsLigne, hors sauvegarde iCloud).
/// Les téléchargements se font un par un, à la qualité choisie (Réglages → Qualité) ; en 4G / 5G seulement si c'est
/// autorisé. Les titres Deezer sont déchiffrés au téléchargement. Spotify n'est pas concerné (contenu protégé : l'écoute
/// hors ligne se fait dans l'app Spotify).
@MainActor @Observable
final class OfflineStore {
    private(set) var index = OfflineIndex()
    /// Titre en cours de téléchargement.
    private(set) var downloading: Track?
    /// Progression du titre en cours (0…1) et nombre de titres terminés depuis le début de la série.
    private(set) var progress: Double = 0
    private(set) var doneInRun = 0
    /// Téléchargements en pause (réseau absent, 4G / 5G non autorisée) : raison affichée.
    private(set) var pausedReason: String?
    /// Titres en échec pendant cette session (réessayés au prochain lancement ou par « Reprendre »).
    private(set) var failed: [String: String] = [:]

    /// Adresse du flux à télécharger (fournie par l'app : connexion du titre, qualité hors ligne).
    @ObservationIgnored var fetch: (Track) async throws -> StreamSource = { _ in throw SourceError.unsupported }
    /// Nouvel identifiant d'un titre renuméroté par le serveur (déplacement de fichiers) : recherche par le contenu.
    @ObservationIgnored var resolve: (Track) async -> Track? = { _ in nil }
    @ObservationIgnored private var resolved = Set<String>()
    /// Titre d'un service qui n'aime pas les rafales (Deezer) : petite pause après son téléchargement.
    @ObservationIgnored var needsPause: (Track) -> Bool = { _ in false }
    /// Raison d'attendre (nil = on peut télécharger).
    @ObservationIgnored var blocker: () -> String? = { nil }
    /// Prévenu à chaque changement visible (rafraîchissement des menus).
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let dir: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("HorsLigne", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        var d = dir; try? d.setResourceValues(v)
        if let data = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
           let i = try? JSONDecoder().decode(OfflineIndex.self, from: data) {
            index = i
        }
        // Fichier disparu (effacé par iOS, restauration) : titre de nouveau à télécharger.
        for (k, e) in index.entries {
            if let f = e.file, !FileManager.default.fileExists(atPath: dir.appendingPathComponent(f).path) {
                index.entries[k]?.file = nil; index.entries[k]?.size = 0
            }
        }
    }

    // MARK: - Lecture

    /// Fichier local d'un titre gardé (retrouvé par son contenu s'il a été renuméroté : il adopte alors le nouvel identifiant).
    func file(for t: Track) -> URL? {
        guard let key = index.entryKey(for: t), let f = index.entries[key]?.file else { return nil }
        if key != t.id.key, index.adopt(t) { save() }
        return dir.appendingPathComponent(f)
    }
    func isKept(_ t: Track) -> Bool { index.entryKey(for: t).flatMap { index.entries[$0]?.file } != nil }
    func isWanted(_ t: Track) -> Bool { index.entryKey(for: t) != nil }

    /// Album ou playlist gardé, retrouvé par son nom s'il a été renuméroté (il adopte alors le nouvel identifiant).
    func group(_ id: ItemID, kind: OfflineIndex.Group.Kind, title: String) -> OfflineIndex.Group? {
        let had = index.group(id) != nil
        let g = index.adoptGroup(id: id, kind: kind, title: title)
        if g != nil, !had { save() }
        return g
    }
    /// Album ou playlist gardé (même retrouvé par son nom), sans rien modifier : utilisable pendant l'affichage.
    func hasGroup(_ id: ItemID, kind: OfflineIndex.Group.Kind, title: String) -> Bool {
        index.groups.contains { $0.id == id || ($0.id.source == id.source && $0.kind == kind && $0.title.lowercased() == title.lowercased()) }
    }
    var pendingCount: Int { index.pending.count }
    var isBusy: Bool { downloading != nil || !index.pending.isEmpty }

    // MARK: - Garder / retirer

    func keep(_ tracks: [Track], group: OfflineIndex.Group? = nil) {
        index.keep(tracks, group: group)
        save(); onChange()
        resume()
    }

    func remove(track id: ItemID) { delete(index.removeTrack(id)); save(); onChange() }
    func remove(track t: Track) { index.adopt(t); remove(track: t.id) }
    func remove(group id: ItemID) { delete(index.removeGroup(id)); save(); onChange() }
    func removeSource(_ sourceID: String) { delete(index.removeSource(sourceID)); save(); onChange() }
    func removeAll() {
        worker?.cancel(); worker = nil; downloading = nil
        delete(index.removeAll()); failed = [:]
        save(); onChange()
    }

    private func delete(_ files: [String]) {
        for f in files { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: dir.appendingPathComponent("index.json"), options: .atomic)
    }

    // MARK: - Téléchargements

    /// Lance (ou relance) la file : à l'ouverture, au retour du réseau, après « Garder ».
    func resume(retryFailed: Bool = false) {
        if retryFailed { failed = [:] }
        guard worker == nil else { return }
        doneInRun = 0
        worker = Task { [weak self] in
            await self?.run()
            self?.worker = nil
            self?.downloading = nil
            self?.onChange()
        }
    }

    private func run() async {
        var limited = 0                                    // « trop de demandes » de suite
        while !Task.isCancelled {
            guard let t = index.pending.first(where: { failed[$0.id.key] == nil }) else { pausedReason = nil; return }
            if let why = blocker() { pausedReason = why; onChange(); return }
            pausedReason = nil
            downloading = t; progress = 0; onChange()
            // Quelques minutes de plus si l'app passe en arrière-plan pendant le téléchargement.
            let bg = UIApplication.shared.beginBackgroundTask(withName: "classicpod-hors-ligne")
            var wait: Duration = needsPause(t) ? .seconds(1) : .zero   // pause entre deux titres Deezer seulement
            do {
                let (name, size) = try await download(t)
                if index.isWanted(t.id) {
                    index.completed(t.id, file: name, size: size)
                } else {
                    delete([name])                         // retiré pendant le téléchargement
                }
                doneInRun += 1; limited = 0
            } catch is CancellationError {
                UIApplication.shared.endBackgroundTask(bg); return
            } catch SourceError.unsupported {
                index.drop(t.id)                           // format non téléchargeable (Spotify)
            } catch SourceError.unavailable(let m) {
                index.drop(t.id)                           // jamais téléchargeable (MP3 importé dans Deezer)
                log.notice("\(t.displayTitle, privacy: .public) retiré : \(m, privacy: .public)")
                wait = .zero
            } catch SourceError.rateLimited where limited < 3 {
                // Le service ralentit : on attend (1, 2 puis 4 min) et on reprend le même titre.
                limited += 1
                let minutes = 1 << (limited - 1)
                log.notice("\(t.displayTitle, privacy: .public) : trop de demandes, pause \(minutes) min")
                pausedReason = tr("le service limite les téléchargements : reprise dans {0} min", minutes)
                wait = .seconds(60 * minutes)
            } catch where !resolved.contains(t.id.key) {
                // Peut-être renuméroté par le serveur (fichiers déplacés) : recherche par le contenu, puis nouvel essai.
                resolved.insert(t.id.key)
                if let r = await resolve(t), r.id != t.id, index.adopt(r) {
                    log.notice("\(t.displayTitle, privacy: .public) : nouvel identifiant \(r.id.key, privacy: .public), nouvel essai")
                    save()
                } else {
                    failed[t.id.key] = error.localizedDescription
                    log.error("\(t.displayTitle, privacy: .public) (\(t.id.key, privacy: .public)) : \(error.localizedDescription, privacy: .public)")
                }
            } catch {
                failed[t.id.key] = error.localizedDescription
                log.error("\(t.displayTitle, privacy: .public) (\(t.id.key, privacy: .public)) : \(error.localizedDescription, privacy: .public)")
            }
            UIApplication.shared.endBackgroundTask(bg)
            downloading = nil
            save(); onChange()
            do { try await Task.sleep(for: wait) } catch { return }
        }
    }

    /// Titres en échec (encore voulus) avec la raison.
    var failures: [(track: Track, reason: String)] {
        index.pending.compactMap { t in failed[t.id.key].map { (t, $0) } }
    }

    @ObservationIgnored private let log = Logger(subsystem: "me.sadjo.classicpod", category: "hors-ligne")

    /// Télécharge un titre ; renvoie le nom du fichier et sa taille.
    private func download(_ t: Track) async throws -> (String, Int64) {
        let src = try await fetch(t)
        let fm = FileManager.default
        switch src {
        case .http(let url, let headers):
            var req = URLRequest(url: url)
            req.timeoutInterval = 60
            headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            let (tmp, resp) = try await URLSession.shared.download(for: req, delegate: ProgressDelegate { [weak self] p in
                Task { @MainActor in self?.progress = p }
            })
            if let h = resp as? HTTPURLResponse, let e = SourceError.http(h.statusCode) { try? fm.removeItem(at: tmp); throw e }
            let name = OfflineIndex.fileName(for: t.id, ext: OfflineIndex.ext(mime: resp.mimeType, suggested: resp.suggestedFilename))
            let target = dir.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: tmp, to: target)
            return (name, size(target))
        case .file(let url):
            let name = OfflineIndex.fileName(for: t.id, ext: url.pathExtension.isEmpty ? "mp3" : url.pathExtension)
            let target = dir.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: url, to: target)
            return (name, size(target))
        case .encrypted(let url, let keyID):
            _ = (url, keyID)
            throw SourceError.unsupported
        case .remote:
            throw SourceError.unsupported
        }
    }

    private func size(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// Progression d'un téléchargement (URLSession).
private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: (Double) -> Void
    init(_ report: @escaping (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        report(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

/// Taille lisible (« 1,2 Go »).
func formatBytes(_ n: Int64) -> String {
    let f = ByteCountFormatter(); f.countStyle = .file
    return f.string(fromByteCount: n)
}
#endif
