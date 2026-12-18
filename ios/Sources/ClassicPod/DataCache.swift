#if os(iOS)
import CryptoKit
import Foundation
import ClassicPodCore

/// Données des écrans gardées en mémoire et sur l'iPhone (Caches/ecrans) : un écran déjà vu s'affiche tout de suite
/// avec sa dernière version connue, puis se met à jour en arrière-plan.
@MainActor
final class DataCache {
    struct Entry { var data: Data; var date: Date }
    private var memory: [String: Entry] = [:]
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ecrans", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func file(_ key: String) -> URL {
        dir.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    func get(_ key: String) -> Entry? {
        if let e = memory[key] { return e }
        let f = file(key)
        guard let data = try? Data(contentsOf: f) else { return nil }
        let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let e = Entry(data: data, date: date)
        memory[key] = e
        return e
    }

    func set(_ key: String, _ data: Data) {
        memory[key] = Entry(data: data, date: Date())
        let f = file(key)
        Task.detached(priority: .utility) { try? data.write(to: f, options: .atomic) }
    }

    func clear() {
        memory = [:]
        let d = dir
        Task.detached(priority: .utility) {
            for f in (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }
}

/// Mode de chargement en cours (valeurs locales à la tâche) :
/// - cacheFirst : premier affichage d'un écran, la version en cache suffit (une mise à jour suivra) ;
/// - prefetch : chargement anticipé (ligne survolée), rien à faire si le cache a moins d'une minute.
enum LoadContext {
    @TaskLocal static var cacheFirst = false
    @TaskLocal static var prefetch = false
    @TaskLocal static var stale: StaleFlag?
}

final class StaleFlag: @unchecked Sendable { var value = false }

extension AppModel {
    /// Donnée d'écran avec cache (la clé commence par l'identifiant de la connexion).
    func cached<T: Codable>(_ key: String, _ fetch: () async throws -> T) async throws -> T {
        // Spotify : quota de requêtes par compte et par jour ; ses listes changent peu : gardées une heure.
        // Mes fichiers : listes recalculées sur place, jamais gardées (elles changent à chaque ajout).
        if key.hasPrefix(LocalStore.sourceID + "|") { return try await fetch() }
        let spotify = connections.contains { $0.kind == .spotify && key.hasPrefix($0.cacheKey + "|") }
        var kept: T?
        if let e = dataCache.get(key), let v = try? JSONDecoder().decode(T.self, from: e.data) {
            kept = v
            let age = Date().timeIntervalSince(e.date)
            if LoadContext.prefetch && age < 60 { return v }
            if spotify && age < 3600 { return v }
            if LoadContext.cacheFirst {
                if age > 15 { LoadContext.stale?.value = true }    // moins de 15 s (ex. chargé à l'avance) : à jour
                return v
            }
        }
        let v: T
        do { v = try await fetch() }
        catch let SourceError.message(m) where spotify && SpotifySource.isQuotaMessage(m) {
            // Quota de Spotify dépassé : dernière version gardée plutôt qu'une erreur.
            if let kept { return kept }
            throw SourceError.message(m)
        }
        if let d = try? JSONEncoder().encode(v) { dataCache.set(key, d) }
        return v
    }

    /// Charge à l'avance (en arrière-plan) la donnée d'un écran que l'on va peut-être ouvrir.
    func warm(_ op: @escaping @MainActor () async throws -> Void) {
        Task { await LoadContext.$prefetch.withValue(true) { try? await op() } }
    }

    /// Appel à une connexion ; session refusée → connexion à refaire.
    /// Erreur réseau : une seconde tentative 0,8 s plus tard (lectures seulement), puis erreur notée.
    func call<T>(_ c: Connection, _ op: (MusicSource) async throws -> T) async throws -> T {
        do { return try await op(c.source) }
        catch SourceError.needsLogin { sessionLost(c); throw SourceError.needsLogin }
        catch let e as SourceError where e.isNetwork && !LoadContext.prefetch {
            try? await Task.sleep(for: .milliseconds(800))
            do {
                let r = try await op(c.source)
                if c.health != .ok { c.health = .ok }
                return r
            } catch SourceError.needsLogin { sessionLost(c); throw SourceError.needsLogin }
        }
    }

    // MARK: - Données d'une connexion (mêmes fonctions pour tous les services)

    func dArtists(_ c: Connection) async throws -> [ArtistItem] {
        try await cached("\(c.cacheKey)|artists") { try await call(c) { try await $0.artists() } }
    }
    func dAlbums(_ c: Connection, artist: ArtistItem? = nil, genre: GenreItem? = nil) async throws -> [AlbumItem] {
        try await cached("\(c.cacheKey)|albums|\(artist?.id.raw ?? "")|\(genre?.id.raw ?? "")") {
            try await call(c) { try await $0.albums(artist: artist, genre: genre) }
        }
    }
    func dAlbumTracks(_ c: Connection, _ al: AlbumItem) async throws -> [Track] {
        try await cached("\(c.cacheKey)|album|\(al.id.raw)") { try await call(c) { try await $0.tracks(album: al) } }
    }
    func dTracks(_ c: Connection, artist: ArtistItem? = nil, genre: GenreItem? = nil) async throws -> [Track] {
        try await cached("\(c.cacheKey)|tracks|\(artist?.id.raw ?? "")|\(genre?.id.raw ?? "")") {
            try await call(c) { try await $0.tracks(artist: artist, genre: genre) }
        }
    }
    func dGenres(_ c: Connection) async throws -> [GenreItem] {
        try await cached("\(c.cacheKey)|genres") { try await call(c) { try await $0.genres() } }
    }
    func dPlaylists(_ c: Connection) async throws -> [PlaylistItem] {
        try await cached("\(c.cacheKey)|playlists") { try await call(c) { try await $0.playlists() } }
    }
    func dPlaylistTracks(_ c: Connection, _ p: PlaylistItem) async throws -> [Track] {
        try await cached("\(c.cacheKey)|playlist|\(p.id.raw)") { try await call(c) { try await $0.tracks(playlist: p) } }
    }

    /// Ouvre les connexions HTTPS (démarrage, retour au premier plan) : la première requête n'attend plus la poignée de main.
    func warmConnections() {
        checkAll()
        offline.resume()                       // titres « Sur l'iPhone » encore à télécharger
        local.rescan()                         // Mes fichiers : fichiers déposés par Fichiers ou le Finder
        checkFavorites()                       // favoris disparus ou renumérotés
        for c in connections where c.connected {
            if let src = c.source as? AudioStationSource { let cl = src.client; Task.detached(priority: .utility) { await cl.warmUp() } }
            warm { [unowned self] in _ = try await dPlaylists(c) }
        }
    }
}
#endif
