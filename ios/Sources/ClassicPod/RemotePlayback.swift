#if os(iOS)
import AVFoundation
import ClassicPodCore
import MediaPlayer
import UIKit

/// Lecture confiée à l'app Spotify : ClassicPod envoie par l'API web une fenêtre de la file (jusqu'à 100 titres
/// Spotify consécutifs) à cet iPhone, puis pilote l'app Spotify directement (kit iOS, état en temps réel) ou, à
/// défaut, par l'API web (état relu chaque seconde). L'app Spotify enchaîne seule les titres de la fenêtre, même
/// quand ClassicPod est en arrière-plan.
extension Player {
    /// Démarre (ou prépare, si start est faux) la lecture du titre courant dans l'app Spotify.
    func startRemote(_ r: SpotifySource, start: Bool, at position: Double) {
        guard let song = current else { return }
        SpotifyLog.write("lecture de \(song.id.raw) (départ=\(start), position=\(position))")
        // Le son vient de l'app Spotify : ClassicPod rend la main sur l'audio (sinon il couperait Spotify).
        stopLocal()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        remote = r
        SpotifyRemote.shared.clientID = r.clientID
        var window: [String] = []
        var i = index
        while i < queue.count, window.count < 100, queue[i].id.source == song.id.source {
            window.append("spotify:track:" + queue[i].id.raw); i += 1
        }
        remoteURIs = window; remoteBase = index; remoteLast = nil
        SpotifyRemote.shared.onState = { [weak self] st in self?.applyRemoteState(st) }
        time = position; duration = Double(song.duration); errorMessage = nil; notice = nil
        Task { [weak self] in
            guard let self else { return }
            self.coverURL = await self.coverFor(song)
            guard start else { self.isPlaying = false; return }
            do {
                try await self.remotePlay(r, window, positionMs: Int(position * 1000))
                self.isPlaying = true
                try await self.ensureRemoteStarted(r)
                self.connectDirect(r)
                // l'ordre (aléatoire compris) est celui de ClassicPod
                if !(await SpotifyRemote.shared.setShuffle(false)) { try? await r.setShuffle(false) }
                self.remoteRepeat()
                self.save()
            } catch is SpotifyWaking {
                // Pas une erreur : l'app Spotify s'ouvre pour lancer la lecture, puis rend la main à ClassicPod.
                self.notice = tr("Ouverture de Spotify… retour automatique")
                self.buffering = true
            } catch {
                self.failed(error.localizedDescription)
            }
        }
        startRemotePolling()
    }

    /// Lecture sur cet iPhone (pas sur un autre appareil Spotify actif : lecteur web, enceinte…). L'iPhone n'apparaît
    /// dans Spotify Connect que si l'app Spotify tourne : sinon on la réveille une fois par le kit officiel (elle joue
    /// le titre puis revient dans ClassicPod), et au retour on attend qu'elle s'annonce, sans la rouvrir.
    private func remotePlay(_ r: SpotifySource, _ uris: [String], positionMs: Int) async throws {
        var phone = try await smartphone(r)
        if phone == nil, spotifyWoken {
            for _ in 0..<6 where phone == nil {                      // retour de Spotify : elle s'annonce en quelques secondes
                try? await Task.sleep(for: .seconds(1))
                phone = try? await smartphone(r)
            }
        }
        guard let phone else {
            if !spotifyWoken { try wakeSpotify(uris) }
            throw SourceError.message(tr("Spotify ne répond pas sur cet iPhone : ouvrez l'app Spotify, puis appuyez au centre"))
        }
        try await r.play(uris: uris, offset: 0, positionMs: positionMs, device: phone.id)
    }

    private func smartphone(_ r: SpotifySource) async throws -> (id: String, name: String, type: String, active: Bool)? {
        let devices = try await r.devices()
        SpotifyLog.write("appareils : " + devices.map { "\($0.name) [\($0.type)] actif=\($0.active)" }.joined(separator: ", "))
        return devices.first { $0.type == "Smartphone" }
    }

    /// Réveil de l'app Spotify par le kit officiel (une fois par lecture demandée).
    private func wakeSpotify(_ uris: [String]) throws {
        spotifyWoken = true
        remoteRetryOnReturn = true
        guard let first = uris.first, SpotifyRemote.shared.wakeAndPlay(uri: first) else {
            remoteRetryOnReturn = false
            throw SourceError.message(tr("installez l'app Spotify sur l'iPhone : c'est elle qui joue la musique"))
        }
        throw SpotifyWaking()
    }

    /// L'app Spotify est en cours d'ouverture (réveil par le kit officiel) : étape normale, pas une erreur.
    struct SpotifyWaking: Error {}

    /// Spotify a accepté la commande mais ne joue pas (appareil en veille ou autre appareil) : bascule vers l'iPhone,
    /// puis, si rien ne démarre, ouverture de l'app Spotify (iOS ne réveille pas une app en arrière-plan).
    private func ensureRemoteStarted(_ r: SpotifySource) async throws {
        for i in 0..<3 {
            try? await Task.sleep(for: .milliseconds(1500))
            let st = try? await r.playbackState()
            SpotifyLog.write("vérification \(i): \(st.map { "joue=\($0.playing) pos=\($0.progress) titre=\($0.trackURI ?? "-") appareil=\($0.deviceName ?? "-")" } ?? "aucun état")")
            if let st, st.playing { remoteDevice = st.deviceName; spotifyWoken = false; return }
        }
        let devices = (try? await r.devices()) ?? []
        SpotifyLog.write("appareils : " + devices.map { "\($0.name) [\($0.type)] actif=\($0.active)" }.joined(separator: ", "))
        if let d = devices.first(where: { $0.type == "Smartphone" }) {
            try? await r.transfer(to: d.id)
            try? await Task.sleep(for: .seconds(2))
            if let st = try? await r.playbackState(), st.playing { remoteDevice = st.deviceName; spotifyWoken = false; return }
        }
        isPlaying = false
        if !spotifyWoken { try wakeSpotify(remoteURIs) }
        throw SourceError.message(tr("Spotify ne démarre pas sur cet iPhone : ouvrez l'app Spotify, puis appuyez au centre"))
    }

    /// Retour dans ClassicPod après l'ouverture de l'app Spotify. Si Spotify joue déjà le titre demandé (réveil par le
    /// kit), on le laisse continuer : ClassicPod se contente de le suivre, et la suite de la file sera envoyée à la fin
    /// du titre (fenêtre réduite à ce titre). Sinon, la lecture demandée est relancée.
    func resumeAfterSpotify() {
        if !remoteRetryOnReturn, let r = remote { connectDirect(r); return }   // la connexion directe tombe en arrière-plan
        guard remoteRetryOnReturn, current != nil else { return }
        remoteRetryOnReturn = false
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))      // laisse l'app Spotify s'annoncer à Spotify Connect
            guard let self else { return }
            if let r = self.remote, let first = self.remoteURIs.first {
                for _ in 0..<4 {
                    if let st = try? await r.playbackState(), st.playing, st.trackURI == first {
                        SpotifyLog.write("retour : Spotify joue déjà \(first), lecture continuée")
                        self.remoteURIs = [first]
                        self.remoteLast = nil
                        self.spotifyWoken = false
                        self.errorMessage = nil; self.notice = nil
                        self.remoteDevice = st.deviceName
                        self.time = st.progress; self.anchor(st.progress)
                        if st.duration > 0 { self.duration = st.duration }
                        self.isPlaying = true; self.audible = true
                        self.connectDirect(r)
                        self.remoteRepeat()
                        self.startRemotePolling()
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(700))
                }
            }
            self.load(start: true, at: self.time)
        }
    }

    /// Relit l'état de l'app Spotify chaque seconde (position, lecture, titre en cours).
    func startRemotePolling() {
        remotePoll?.cancel()
        remotePoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let r = self.remote, !Task.isCancelled else { return }
                guard UIApplication.shared.applicationState == .active else { continue }
                if SpotifyRemote.shared.connected {
                    // Pilotage direct : Spotify ne prévient qu'aux changements ; la position avance ici entre deux.
                    if self.isPlaying, self.scrubTarget == nil {
                        let t = self.displayTime(at: Date()); self.time = t; self.anchor(t)
                    }
                    continue
                }
                guard let st = try? await r.playbackState() else { continue }
                self.remoteDevice = st.deviceName
                self.applyRemoteState(.init(uri: st.trackURI ?? "", positionMs: Int(st.progress * 1000),
                                            durationMs: Int(st.duration * 1000), paused: !st.playing))
            }
        }
    }

    /// Arrête le pilotage (titre suivant d'une autre connexion, liste vidée).
    func stopRemote(pause: Bool) {
        remotePoll?.cancel(); remotePoll = nil
        remoteDevice = nil
        SpotifyRemote.shared.onState = nil
        if pause, let r = remote {
            Task {
                if !(await SpotifyRemote.shared.pause()) { try? await r.pause() }
                SpotifyRemote.shared.disconnect()
            }
        }
        remote = nil
    }

    // MARK: - Commandes en mode piloté

    func remoteToggle() {
        guard let r = remote else { return }
        let play = !isPlaying
        isPlaying = play
        Task { [weak self] in
            if await (play ? SpotifyRemote.shared.resume() : SpotifyRemote.shared.pause()) { return }
            do { if play { try await r.resume() } else { try await r.pause() } }
            catch SpotifyError.noActiveDevice { self?.load(start: true, at: self?.time ?? 0) }
            catch { self?.failed(error.localizedDescription) }
        }
    }

    /// true si le titre suivant est dans la fenêtre de Spotify (géré par Spotify).
    func remoteNext() -> Bool {
        guard let r = remote, index + 1 < remoteBase + remoteURIs.count else { return false }
        guard remoteAllowed.canSkipNext else { restricted(); return true }
        index += 1; time = 0
        Task { [weak self] in
            if !(await SpotifyRemote.shared.next()) { try? await r.next() }
            if let self, let t = self.current { self.coverURL = await self.coverFor(t) }
        }
        return true
    }

    func remotePrevious() -> Bool {
        guard let r = remote, index - 1 >= remoteBase else { return false }
        guard remoteAllowed.canSkipPrevious else { restricted(); return true }
        index -= 1; time = 0
        // Spotify revient au début du titre si plus de 3 s sont écoulées : on se place d'abord au début.
        Task { [weak self] in
            if await SpotifyRemote.shared.seek(0), await SpotifyRemote.shared.previous() {}
            else { try? await r.seek(0); try? await r.previous() }
            if let self, let t = self.current { self.coverURL = await self.coverFor(t) }
        }
        return true
    }

    func remoteSeek(_ s: Double) {
        guard let r = remote else { return }
        guard remoteAllowed.canSeek else { scrubTarget = nil; restricted(); return }
        Task { [weak self] in
            if !(await SpotifyRemote.shared.seek(s)) { try? await r.seek(s) }
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.scrubTarget == s else { return }
            // Repère de position recalé sur la position demandée (sinon l'affichage repart de l'ancien repère),
            // puis état exact redemandé à Spotify.
            let t = min(s + (self.isPlaying ? 0.8 : 0), self.duration)
            self.time = t; self.anchor(t)
            self.scrubTarget = nil
            SpotifyRemote.shared.refresh()
        }
    }

    /// Commande refusée par Spotify (compte gratuit, contenu restreint) : message de Spotify, rien n'est simulé.
    func restricted() {
        errorNote?(tr("Action non disponible. Spotify Premium permet de lire n'importe quel titre, sans publicité. Essai gratuit sur spotify.com/premium."))
    }

    func remoteRepeat() {
        guard let r = remote else { return }
        guard remoteAllowed.canRepeat else { restricted(); return }
        let m = repeatMode == .one ? "track" : repeatMode == .all ? "context" : "off"
        Task { if !(await SpotifyRemote.shared.setRepeat(m)) { try? await r.setRepeat(m) } }
    }

    // MARK: - Pilotage direct (kit iOS)

    /// Connexion directe à l'app Spotify avec le jeton de l'API web (repli sur celui du réveil s'il est refusé).
    func connectDirect(_ r: SpotifySource) {
        Task {
            let token = try? await r.accessToken()
            SpotifyRemote.shared.connect(webToken: token)
        }
    }

    /// État poussé par l'app Spotify : position, lecture, titre en cours, fin de la fenêtre.
    func applyRemoteState(_ st: SpotifyRemote.State) {
        guard remote != nil else { return }
        remoteAllowed = st
        let position = Double(st.positionMs) / 1000
        if scrubTarget == nil { time = position; anchor(position) }
        if st.durationMs > 0 { duration = Double(st.durationMs) / 1000 }
        isPlaying = !st.paused
        audible = !st.paused
        buffering = false
        errorMessage = nil; notice = nil
        let last = remoteLast
        remoteLast = (st.uri, !st.paused)
        let lastIndex = remoteBase + remoteURIs.count - 1
        let more = lastIndex + 1 < queue.count || repeatMode == .all
        // Fin du dernier titre de la fenêtre : Spotify s'arrête (au début d'un titre de la fenêtre) ou enchaîne sur
        // ses propres suggestions. ClassicPod reprend alors la suite de sa file, ou arrête la lecture.
        if let last, last.playing, last.uri == remoteURIs.last, st.uri != last.uri ||
            (st.paused && (st.positionMs < 1000 || st.durationMs > 0 && st.positionMs >= st.durationMs - 1500)) {
            let inWindow = remoteURIs.contains(st.uri)
            if more, !inWindow || st.paused {
                SpotifyLog.write("fin de la fenêtre (Spotify : \(st.uri)) : suite de la file de ClassicPod")
                index = lastIndex
                next(); return
            }
            if !more, !inWindow {
                Task { if !(await SpotifyRemote.shared.pause()) { try? await self.remote?.pause() } }
                isPlaying = false; return
            }
        }
        if let k = remoteURIs.firstIndex(of: st.uri) {
            if remoteBase + k != index {
                index = remoteBase + k
                if let t = current { Task { [weak self] in self?.coverURL = await self?.coverFor(t) } }
                save()
            }
        }
    }
}
#endif
