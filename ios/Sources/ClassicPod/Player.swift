#if os(iOS)
import AVFoundation
import MediaPlayer
import ClassicPodCore
import Network
import SwiftUI

/// Lecteur : file de morceaux, lecture en arrière-plan, écran verrouillé, volume système.
@MainActor @Observable
final class Player {
    /// Réglage piloté par la molette sur « En cours » (appui central : réglage suivant).
    enum WheelMode: CaseIterable { case position, volume, shuffle, repeatMode }
    enum RepeatMode: String, CaseIterable, Codable { case off, all, one
        var label: String { switch self { case .off: tr("Non"); case .all: tr("Tout"); case .one: tr("Titre") } }
    }

    private(set) var queue: [Track] = []
    internal(set) var index = 0
    internal(set) var isPlaying = false
    internal(set) var time: Double = 0
    /// Dernière position lue et son heure : la barre en déduit une position continue entre deux lectures.
    @ObservationIgnored private var timeAnchor: (time: Double, date: Date) = (0, .distantPast)

    /// Position à afficher à un instant donné (interpolée pendant la lecture, toutes les images).
    func displayTime(at date: Date) -> Double {
        guard isPlaying, scrubTarget == nil, duration > 0 else { return time }
        let t = timeAnchor.time + min(date.timeIntervalSince(timeAnchor.date), 1.5)
        return min(max(t, 0), duration)
    }
    internal(set) var duration: Double = 0
    internal(set) var coverURL: URL?
    var wheelMode: WheelMode = .position
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    /// File dans l'ordre d'origine (pour revenir de l'aléatoire).
    private var original: [Track] = []
    var errorMessage: String?
    /// Étape en cours, sans erreur (ex. « Ouverture de Spotify… ») : affichée sobrement, sans « réessayer ».
    var notice: String?
    /// Délai avant le passage automatique au titre suivant (affiché sous le message).
    var skipDelay = 3

    var current: Track? { queue[safe: index] }
    var volume: Float { systemVolume.value }

    /// Fournis par AppModel : flux du titre (selon la qualité et le réseau) et adresse de sa pochette.
    var streamURL: (Track) async throws -> StreamSource = { _ in throw SourceError.unsupported }
    var coverFor: (Track) async -> URL? = { _ in nil }

    /// Connexion Spotify d'un titre (lecture confiée à l'app Spotify), nil pour les autres.
    var remoteFor: (Track) -> SpotifySource? = { _ in nil }
    /// Pilotage en cours de l'app Spotify (voir RemotePlayback.swift).
    var remote: SpotifySource?
    var remoteURIs: [String] = []
    var remoteBase = 0
    var remotePoll: Task<Void, Never>?
    /// Lecture à relancer au retour dans ClassicPod (l'app Spotify vient d'être ouverte).
    var remoteRetryOnReturn = false
    /// L'app Spotify a déjà été réveillée pour cette lecture (pas de réouverture en boucle).
    var spotifyWoken = false
    /// Appareil sur lequel l'app Spotify joue (affiché sur « En cours »).
    var remoteDevice: String?
    /// Restrictions de Spotify (commandes interdites : ignorées et signalées, jamais simulées).
    var remoteAllowed = SpotifyRemote.State(uri: "", positionMs: 0, durationMs: 0, paused: true)
    /// Dernier état reçu de l'app Spotify (fin de la fenêtre : pause sur le dernier titre ou suggestions de Spotify).
    var remoteLast: (uri: String, playing: Bool)?

    /// Nom de la connexion d'un titre (messages d'erreur).
    var sourceName: (Track) -> String = { _ in "" }
    /// Message bref à l'écran (toast de l'app).
    var errorNote: ((String) -> Void)?

    /// Le flux démarre ou se remplit (son pas encore audible).
    internal(set) var buffering = false
    /// Le son sort vraiment (le vinyle ne tourne que dans ce cas).
    internal(set) var audible = false
    /// Titre indisponible : passage au suivant dans 3 s, sauf si on demande de réessayer (bouton central).
    private(set) var pendingSkip = false
    private var skipTask: Task<Void, Never>?
    private var startWatch: Task<Void, Never>?
    private var retriedInterruption = false
    private var statusObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var failObserver: NSObjectProtocol?

    private let player = AVPlayer()
    /// Chargeur du flux Deezer en cours (déchiffrement à la volée), gardé tant que le titre est lu.
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?
    let systemVolume = SystemVolume()
    private let pathMonitor = NWPathMonitor()
    private(set) var onCellular = false

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.remote == nil else { return }
                // Pendant une recherche (molette, barre), la position affichée est la cible, pas l'ancienne position
                // du lecteur : sinon le curseur reculerait avant d'arriver.
                if self.scrubTarget == nil {
                    self.time = t.seconds.isFinite ? t.seconds : 0
                    self.timeAnchor = (self.time, Date())
                }
                if abs(self.time - self.savedTime) >= 5 { self.save() }   // position gardée toutes les 5 s
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.isPlaying = self.player.timeControlStatus != .paused
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.next(auto: true) }
        }
        // Coupure en cours de lecture (réseau, serveur) : une reprise automatique à la même position, puis erreur.
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let msg = (n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated { self?.interrupted(msg) }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let st = p.timeControlStatus
            Task { @MainActor in
                guard let self, self.remote == nil else { return }
                self.buffering = st == .waitingToPlayAtSpecifiedRate
                self.audible = st == .playing
                if st == .playing { self.startWatch?.cancel(); self.retriedInterruption = false }
            }
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let cell = path.isExpensive
            Task { @MainActor in self?.onCellular = cell }
        }
        pathMonitor.start(queue: .global(qos: .utility))
        setupRemoteCommands()
    }

    // MARK: - Commandes

    func play(_ songs: [Track], at i: Int = 0) {
        guard !songs.isEmpty else { return }
        original = songs
        queue = songs
        index = max(0, min(i, songs.count - 1))
        if shuffle { applyShuffle() }
        load(start: true)
    }

    func togglePlayPause() {
        guard current != nil else { return }
        if remote != nil { remoteToggle(); return }
        // Reprise après relance de l'app sans flux chargé (ex. connexion rétablie depuis) : on le charge à la position gardée.
        if player.currentItem == nil || player.currentItem?.status == .failed { load(start: true, at: time); return }
        if player.timeControlStatus == .paused {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play(); isPlaying = true
        } else { player.pause(); isPlaying = false; save() }
        updateNowPlaying()
    }

    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        if auto && repeatMode == .one { seek(to: 0); player.play(); isPlaying = true; return }
        if !auto, remote != nil, remoteNext() { return }
        if index + 1 < queue.count { index += 1; load(start: true) }
        else if repeatMode == .off {
            // Dernier titre, sans répétition : on ne revient pas au début (fin de lecture si le titre est terminé).
            if auto { player.pause(); isPlaying = false; player.seek(to: .zero); updateNowPlaying() }
        }
        else { index = 0; load(start: true) }
    }

    /// Aléatoire : le morceau en cours reste en tête, la suite est mélangée ; désactivé, on reprend l'ordre d'origine.
    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        if on { applyShuffle() }
        else if let cur = current, let i = original.firstIndex(of: cur) { queue = original; index = i }
        updateNowPlaying()
        if remote != nil { load(start: isPlaying, at: time) }   // nouvel ordre envoyé à Spotify
    }

    private func applyShuffle() {
        guard let cur = current else { return }
        var rest = queue; rest.remove(at: index); rest.shuffle()
        queue = [cur] + rest; index = 0
    }

    func setRepeat(_ m: RepeatMode) { repeatMode = m; save(); remoteRepeat() }

    private func invalidateDeezer() {
    }

    /// Recale l'interpolation de la position (barre d'avancement continue).
    func anchor(_ t: Double) { timeAnchor = (t, Date()) }

    /// Arrête la lecture locale (AVPlayer) sans toucher à la file.
    func stopLocal() {
        loadTask?.cancel(); startWatch?.cancel()
        player.pause(); player.replaceCurrentItem(with: nil)
        invalidateDeezer()
        itemObservation = nil
    }

    /// Vide la liste de lecture (lecture arrêtée, dernière lecture oubliée).
    func clear() {
        loadTask?.cancel(); scrubTask?.cancel(); scrubTarget = nil
        stopRemote(pause: true)
        player.pause(); player.replaceCurrentItem(with: nil)
        invalidateDeezer()
        queue = []; original = []; index = 0
        isPlaying = false; time = 0; duration = 0; coverURL = nil; errorMessage = nil; notice = nil
        try? FileManager.default.removeItem(at: Self.file)
        updateNowPlaying()
    }

    // MARK: - Dernière lecture (reprise après fermeture de l'app)

    private struct Saved: Codable {
        var queue: [Track]; var original: [Track]; var index: Int; var time: Double
        var shuffle: Bool; var repeatMode: RepeatMode
    }
    private var savedTime = 0.0
    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("derniere-lecture.json")

    /// Enregistre la file, le morceau et la position (changement de morceau, pause, toutes les 5 s, passage en arrière-plan).
    func save() {
        savedTime = time
        guard !queue.isEmpty else { return }
        let st = Saved(queue: queue, original: original, index: index, time: time, shuffle: shuffle, repeatMode: repeatMode)
        let f = Self.file
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(st) { try? d.write(to: f, options: .atomic) }
        }
    }

    /// Au lancement : reprend la dernière file au même morceau et à la même position, en pause.
    func restore() {
        guard let d = try? Data(contentsOf: Self.file), let st = try? JSONDecoder().decode(Saved.self, from: d),
              !st.queue.isEmpty else { return }
        queue = st.queue; original = st.original.isEmpty ? st.queue : st.original
        index = max(0, min(st.index, st.queue.count - 1))
        shuffle = st.shuffle; repeatMode = st.repeatMode
        savedTime = st.time
        load(start: false, at: st.time)
    }

    /// Précédent ; après 3 s de lecture, le bouton ⏮ revient d'abord au début du morceau (pas le glissement).
    func previous(restartFirst: Bool = true) {
        guard !queue.isEmpty else { return }
        if restartFirst && time > 3 { seek(to: 0); return }
        // Premier titre, sans répétition : on reste dessus (retour au début du titre).
        if index == 0 && repeatMode == .off { seek(to: 0); return }
        if remote != nil, remotePrevious() { return }
        index = index > 0 ? index - 1 : queue.count - 1
        load(start: true)
    }

    /// Position visée par une recherche en cours (affichée à la place de celle du lecteur).
    internal(set) var scrubTarget: Double?
    private var scrubTask: Task<Void, Never>?

    func seek(to seconds: Double) {
        let s = max(0, min(seconds, max(duration - 1, 0)))
        scrubTask?.cancel()
        time = s
        scrubTarget = s
        if remote != nil { remoteSeek(s); return }
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in if self?.scrubTarget == s { self?.scrubTarget = nil } }
        }
        updateNowPlaying()
    }

    /// Molette sur l'avancement : la position affichée suit chaque cran tout de suite ; le lecteur ne cherche
    /// qu'une fois la molette arrêtée (0,25 s), une seule fois.
    private func scrub(by delta: Double) {
        let s = max(0, min((scrubTarget ?? time) + delta, max(duration - 1, 0)))
        scrubTarget = s
        time = s
        scrubTask?.cancel()
        scrubTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.seek(to: s)
        }
    }

    /// Un cran de molette sur « En cours » : volume (5 %) ou position (5 s).
    func wheel(_ delta: Int) {
        switch wheelMode {
        case .volume: systemVolume.set(systemVolume.value + Float(delta) * 0.05)
        case .position: scrub(by: Double(delta) * 5)
        case .shuffle: setShuffle(delta > 0)
        case .repeatMode:
            let all = RepeatMode.allCases
            let i = max(0, min(all.count - 1, (all.firstIndex(of: repeatMode) ?? 0) + (delta > 0 ? 1 : -1)))
            setRepeat(all[i])
        }
    }

    // MARK: - Chargement

    func load(start: Bool, at position: Double = 0) {
        guard let song = current else { return }
        // Titre Spotify : lecture confiée à l'app Spotify (pilotée) ; sinon fin du pilotage éventuel.
        if let r = remoteFor(song) {
            skipTask?.cancel(); pendingSkip = false
            startRemote(r, start: start, at: position)
            return
        }
        if remote != nil { stopRemote(pause: true) }
        loadTask?.cancel()
        skipTask?.cancel(); pendingSkip = false; startWatch?.cancel()
        time = position; duration = Double(song.duration); errorMessage = nil; notice = nil
        coverURL = nil
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let src = try await self.streamURL(song)
                if Task.isCancelled { return }
                let item: AVPlayerItem
                switch src {
                case .http(let url, let headers):
                    item = headers.isEmpty ? AVPlayerItem(url: url)
                        : AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
                case .file(let url):
                    item = AVPlayerItem(url: url)
                case .encrypted(let url, let keyID):
                    _ = (url, keyID)
                    throw SourceError.unsupported
                case .remote:
                    return                                     // pris en charge par startRemote (Spotify)
                }
                self.player.replaceCurrentItem(with: item)
                // Fichier illisible ou refusé par le serveur.
                self.itemObservation = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                    guard it.status == .failed else { return }
                    // AVFoundation enveloppe l'erreur du flux (ex. refus du CDN Deezer) : on montre celle d'origine.
                    let ns = it.error as NSError?
                    let under = ns?.userInfo[NSUnderlyingErrorKey] as? NSError
                    let msg = (under?.domain == "Deezer" ? under : ns)?.localizedDescription ?? tr("fichier illisible")
                    Task { @MainActor in self?.failed(msg) }
                }
                if position > 0 { await self.player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
                if start {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    self.player.play(); self.isPlaying = true
                    self.watchStart(index: self.index)
                }
                if start { self.save() }
                self.coverURL = await self.coverFor(song)
                self.updateNowPlaying()
                await self.loadArtwork()
            } catch SourceError.unavailable(let m) {
                if Task.isCancelled { return }
                self.coverURL = await self.coverFor(song)      // pochette affichée même si le titre est refusé
                self.failed(m, skipAfter: 1)                   // jamais lisible ici : on passe vite au suivant
            } catch {
                if Task.isCancelled { return }
                self.coverURL = await self.coverFor(song)
                self.failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Titres indisponibles

    /// Le titre doit être audible dans les 15 s, sinon il est déclaré indisponible.
    private func watchStart(index i: Int) {
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, self.index == i, !self.audible, self.isPlaying else { return }
            self.failed(tr("le titre ne démarre pas"))
        }
    }

    private func interrupted(_ msg: String?) {
        guard current != nil, !pendingSkip else { return }
        if !retriedInterruption {
            retriedInterruption = true
            load(start: true, at: time)                 // reprise à la même position
        } else {
            failed(msg ?? tr("lecture interrompue"))
        }
    }

    /// Titre indisponible : message, puis titre suivant dans 3 s (bouton central : réessayer).
    func failed(_ msg: String, skipAfter: Int = 3) {
        guard let t = current else { return }
        startWatch?.cancel()
        player.pause(); isPlaying = false; audible = false; buffering = false
        let name = sourceName(t)
        errorMessage = name.isEmpty ? tr("Titre indisponible : {0}", msg) : tr("Titre indisponible ({0}) : {1}", name, msg)
        // Spotify : pas de passage automatique au titre suivant (le problème vient de l'app Spotify, pas du titre).
        guard index + 1 < queue.count || repeatMode != .off, !remoteRetryOnReturn, remoteFor(t) == nil else { return }
        pendingSkip = true; skipDelay = skipAfter
        skipTask?.cancel()
        skipTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(skipAfter))
            guard let self, !Task.isCancelled, self.pendingSkip else { return }
            self.pendingSkip = false
            self.next()
        }
    }

    /// Réessayer le titre indisponible (annule le passage au suivant).
    func retry() {
        skipTask?.cancel(); pendingSkip = false; retriedInterruption = false
        load(start: true, at: time)
    }

    // MARK: - Écran verrouillé et Centre de contrôle

    private var artwork: MPMediaItemArtwork?

    private func updateNowPlaying() {
        if remote != nil { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }   // l'app Spotify s'en charge
        guard let song = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.displayTitle,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork() async {
        artwork = nil
        guard let coverURL, let (data, _) = try? await URLSession.shared.data(from: coverURL),
              let image = UIImage(data: data) else { updateNowPlaying(); return }
        artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        updateNowPlaying()
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { if self?.isPlaying == false { self?.togglePlayPause() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { if self?.isPlaying == true { self?.togglePlayPause() } }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.togglePlayPause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { MainActor.assumeIsolated { self?.seek(to: e.positionTime) } }
            return .success
        }
    }
}

/// Volume système de l'iPhone, réglé par un MPVolumeView invisible (seule méthode permise par iOS).
@MainActor @Observable
final class SystemVolume {
    private(set) var value: Float = AVAudioSession.sharedInstance().outputVolume
    let view: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 10, height: 10))
        v.alpha = 0.01
        return v
    }()
    private var observation: NSKeyValueObservation?

    init() {
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            let v = change.newValue ?? 0
            Task { @MainActor in self?.value = v }
        }
    }

    func set(_ v: Float) {
        let nv = max(0, min(1, v))
        value = nv
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
            slider.setValue(nv, animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }
}

/// Insère le MPVolumeView dans la hiérarchie (nécessaire pour qu'il agisse et masque la bulle de volume d'iOS).
struct VolumeHost: UIViewRepresentable {
    let view: MPVolumeView
    func makeUIView(context: Context) -> UIView { let c = UIView(); c.addSubview(view); return c }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
