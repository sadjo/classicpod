#if os(iOS)
import Foundation
import ClassicPodCore
import Network
import SwiftUI

/// État d'une connexion, vérifié au lancement, au retour dans l'app, au retour du réseau et après une erreur.
enum Health: Equatable {
    case unknown, ok, slow, unreachable(String), login

    /// Indicateur affiché à droite du nom de la connexion.
    var symbol: String? {
        switch self { case .unknown: nil; case .ok: "✓"; case .slow: "⏳"; case .unreachable: "⚠"; case .login: "🔒" }
    }
}

/// Erreur gardée pour le diagnostic (20 dernières par connexion).
struct LoggedError: Identifiable {
    let id = UUID()
    let date: Date
    let context: String
    let message: String
}

/// Réseau de l'iPhone (Wi-Fi, données mobiles, rien).
@MainActor @Observable
final class NetworkWatch {
    private(set) var online = true
    var onReconnect: (@MainActor () -> Void)?
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let was = self.online
                self.online = up
                if up && !was { self.onReconnect?() }
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }
}

extension AppModel {
    // MARK: - Santé des connexions

    /// Vérification légère d'une connexion (8 s maximum) ; « lent » au-delà de 3 s.
    func checkHealth(_ c: Connection) async {
        guard c.connected else { c.health = .login; refreshAll(); return }
        guard network.online else { c.health = .unreachable(tr("pas de réseau")); refreshAll(); return }
        let start = Date()
        do {
            try await withTimeout(8) { try await c.source.check() }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            c.responseMs = ms
            c.health = ms > 3000 ? .slow : .ok
        } catch SourceError.needsLogin {
            sessionLost(c); c.health = .login
        } catch {
            c.responseMs = nil
            c.health = .unreachable((error as? SourceError).map { $0.errorDescription ?? "" } ?? error.localizedDescription)
            logError(c, tr("Vérification"), error)
        }
        c.lastCheck = Date()
        refreshAll()
    }

    func checkAll() { for c in connections { Task { await checkHealth(c) } } }

    func refreshAll() { stack.forEach { $0.refresh() } }

    func logError(_ c: Connection, _ context: String, _ error: Error) {
        c.errors.insert(LoggedError(date: Date(), context: context, message: error.localizedDescription), at: 0)
        if c.errors.count > 20 { c.errors.removeLast(c.errors.count - 20) }
    }

    /// Erreur dans un écran : journal + état de la connexion (réseau → injoignable).
    func noteFailure(_ c: Connection, _ context: String, _ error: Error) {
        logError(c, context, error)
        if let e = error as? SourceError, e.isNetwork { c.health = .unreachable(e.errorDescription ?? "") }
    }

    /// Ligne d'avertissement en tête d'une liste gardée (service injoignable).
    func staleBanner(_ c: Connection, _ s: Screen) -> MenuItem {
        MenuItem(title: tr("⚠ {0} injoignable", c.name), subtitle: tr("dernière version connue · appui court : réessayer"), banner: true,
                 action: { [unowned self] in reload(s) })
    }

    /// Choix sur une connexion en difficulté (accueil).
    func connectionProblemScreen(_ c: Connection) -> Screen {
        Screen(c.name) { [unowned self] in
            var items: [MenuItem] = []
            if case .unreachable(let m) = c.health {
                items.append(MenuItem(title: tr("⚠ Injoignable"), subtitle: m))
            } else if c.health == .slow {
                items.append(MenuItem(title: tr("⏳ Lent"), subtitle: tr("réponse en {0}", c.responseMs.map { "\($0) ms" } ?? "?")))
            }
            items += [
                MenuItem(title: tr("Ouvrir quand même"), subtitle: tr("listes déjà vues si le service ne répond pas"), chevron: true,
                         action: { [unowned self] in popKeeping(); push(sourceScreen(c)) }),
                MenuItem(title: tr("Réessayer"), action: { [unowned self] in
                    show(tr("Vérification de « {0} »…", c.name))
                    Task {
                        await checkHealth(c)
                        if c.health == .ok || c.health == .slow { popKeeping(); push(sourceScreen(c)) }
                        else { show(tr("« {0} » ne répond toujours pas", c.name)) }
                    }
                }),
                MenuItem(title: tr("Diagnostic"), chevron: true, action: { [unowned self] in push(diagnosticScreen(c)) }),
            ]
            if !c.config.url.isEmpty {
                items.append(MenuItem(title: tr("Modifier l'adresse"), detail: shortURL(c.config.url), action: { [unowned self] in sheet = .address(c.id) }))
            }
            return items
        }
    }

    // MARK: - Diagnostic

    /// Réponse, identifiants, essai de lecture d'un titre, dernières erreurs.
    func diagnosticScreen(_ c: Connection) -> Screen {
        let s = Screen(tr("Diagnostic"), loader: { [unowned self] in
            var items: [MenuItem] = [MenuItem(title: tr("Réseau de l'iPhone"), detail: network.online ? (player.onCellular ? "4G / 5G" : "Wi-Fi") : tr("aucun"))]
            // 1. Réponse et identifiants.
            let start = Date()
            var reachable = false
            do {
                try await withTimeout(10) { try await c.source.check() }
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                c.responseMs = ms; c.health = ms > 3000 ? .slow : .ok; reachable = true
                items.append(MenuItem(title: tr("Réponse du service"), detail: "\(ms) ms" + (ms > 3000 ? " ⏳" : " ✓")))
                items.append(MenuItem(title: tr("Identifiants"), detail: tr("acceptés ✓")))
            } catch SourceError.needsLogin {
                items.append(MenuItem(title: tr("Réponse du service"), detail: "✓"))
                items.append(MenuItem(title: tr("Identifiants"), subtitle: tr("appui court : se reconnecter"), detail: tr("refusés 🔒"),
                                      action: { [unowned self] in sheet = .login(c.id) }))
            } catch {
                items.append(MenuItem(title: tr("Réponse du service"), subtitle: error.localizedDescription, detail: "⚠"))
                logError(c, tr("Diagnostic"), error)
            }
            c.lastCheck = Date()
            // 2. Essai de lecture : premier titre du premier album.
            if reachable {
                items += await streamTest(c)
            }
            // 3. Dernières erreurs.
            let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "dd/MM HH:mm:ss"
            items.append(MenuItem(title: tr("Dernières erreurs"), detail: "\(c.errors.count)"))
            items += c.errors.map { MenuItem(title: $0.message, subtitle: f.string(from: $0.date) + " · " + $0.context) }
            return items
        })
        s.sourceID = c.id
        return s
    }

    private func streamTest(_ c: Connection) async -> [MenuItem] {
        do {
            guard let album = try await c.source.albums(artist: nil, genre: nil).first,
                  let track = try await c.source.tracks(album: album).first else {
                return [MenuItem(title: tr("Essai de lecture"), detail: tr("aucun titre"))]
            }
            let q = player.onCellular ? settings.cellularQuality : settings.wifiQuality
            let src = try await c.source.stream(track, quality: q)
            var url: URL, headers: [String: String] = [:]
            switch src {
            case .http(let u, let h): url = u; headers = h
            case .encrypted(let u, _): url = u
            case .file(let u): return [MenuItem(title: tr("Essai de lecture"), subtitle: track.displayTitle, detail: FileManager.default.fileExists(atPath: u.path) ? tr("fichier ✓") : tr("fichier absent ⚠"))]
            case .remote:
                // Spotify : la lecture se fait dans l'app Spotify ; on liste les appareils qu'elle peut piloter.
                guard let sp = c.source as? SpotifySource else { return [] }
                let devices = try await sp.devices()
                if devices.isEmpty {
                    return [MenuItem(title: tr("Appareils Spotify"), subtitle: tr("aucun : ouvrez l'app Spotify sur l'iPhone"), detail: "⚠")]
                }
                return [MenuItem(title: tr("Appareils Spotify"), detail: "\(devices.count) ✓")]
                    + devices.map { MenuItem(title: $0.name, subtitle: $0.type, detail: $0.active ? tr("actif") : nil) }
            }
            var req = URLRequest(url: url); req.timeoutInterval = 12
            req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
            let start = Date()
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            guard let h = resp as? HTTPURLResponse else { return [MenuItem(title: tr("Essai de lecture"), detail: tr("réponse invalide ⚠"))] }
            let type = h.value(forHTTPHeaderField: "Content-Type") ?? "?"
            let size = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Double($0) }
            let ok = (200..<300).contains(h.statusCode) && (type.hasPrefix("audio") || type.contains("octet") || type.contains("mpeg"))
            return [
                MenuItem(title: tr("Essai de lecture"), subtitle: track.displayTitle, detail: "HTTP \(h.statusCode) · \(ms) ms" + (ok ? " ✓" : " ⚠")),
                MenuItem(title: tr("Fichier reçu"), subtitle: type, detail: size.map { tr("{0} Mo", String(format: "%.1f", $0 / 1_048_576)) } ?? tr("taille inconnue")),
            ]
        } catch {
            logError(c, tr("Essai de lecture"), error)
            return [MenuItem(title: tr("Essai de lecture"), subtitle: error.localizedDescription, detail: "⚠")]
        }
    }
}

/// Exécute une opération avec une limite de temps (SourceError.timeout au-delà).
func withTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask { try await Task.sleep(for: .seconds(seconds)); throw SourceError.timeout }
        let r = try await g.next()!
        g.cancelAll()
        return r
    }
}
#endif
