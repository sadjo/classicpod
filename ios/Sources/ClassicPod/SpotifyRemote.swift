#if os(iOS)
import ClassicPodCore
import SpotifyiOS
import UIKit

/// Kit officiel de Spotify (App Remote) :
/// - réveil : ouvre l'app Spotify, y lance un titre puis revient tout seul dans ClassicPod (classicpod://spotify) ;
/// - pilotage direct : une fois connecté à l'app Spotify, l'état de lecture arrive en temps réel (titre, position,
///   pause) et les commandes partent sans passer par Internet. Si la connexion n'est pas établie (app Spotify fermée,
///   ClassicPod en arrière-plan), le lecteur se rabat sur l'API web.
@MainActor
final class SpotifyRemote: NSObject, SPTAppRemoteDelegate, SPTAppRemotePlayerStateDelegate {
    static let shared = SpotifyRemote()

    struct State {
        let uri: String
        let positionMs: Int
        let durationMs: Int
        let paused: Bool
        /// Commandes autorisées par Spotify pour ce compte et ce contenu (PlaybackRestrictions).
        var canSkipNext = true, canSkipPrevious = true, canSeek = true, canShuffle = true, canRepeat = true
    }

    /// État de lecture reçu de l'app Spotify.
    var onState: ((State) -> Void)?
    private(set) var connected = false
    private var connecting = false
    /// Jeton reçu au retour du réveil (valable une heure) ; à défaut, jeton de l'API web (droit « app-remote-control »).
    private var wakeToken: String?
    private var webToken: String?
    private var webTokenRefused = false
    private var usingWebToken = false

    /// Client ID de la connexion Spotify en cours (intégré à l'app ou saisi par l'utilisateur).
    var clientID: String? {
        didSet {
            guard clientID != oldValue else { return }
            disconnect(); built = nil; connected = false; connecting = false
            wakeToken = nil; webToken = nil; webTokenRefused = false
        }
    }
    private var built: SPTAppRemote?
    private var remote: SPTAppRemote? {
        if let built { return built }
        guard let id = clientID ?? SpotifyAuth.bundledClientID, let redirect = URL(string: SpotifyAuth.redirectURI) else { return nil }
        let r = SPTAppRemote(configuration: SPTConfiguration(clientID: id, redirectURL: redirect), logLevel: .error)
        r.delegate = self
        built = r
        return r
    }

    /// App Spotify installée (schéma « spotify: » déclaré dans LSApplicationQueriesSchemes).
    var spotifyInstalled: Bool { UIApplication.shared.canOpenURL(URL(string: "spotify:")!) }

    /// Ouvre l'app Spotify sur ce titre ; elle le joue puis renvoie vers ClassicPod. false si l'app est absente.
    func wakeAndPlay(uri: String) -> Bool {
        guard let r = remote, spotifyInstalled else { return false }
        r.authorizeAndPlayURI(uri, asRadio: false, additionalScopes: nil) { _ in }
        return true
    }

    /// Retour de l'app Spotify (classicpod://spotify…) ; true si l'adresse lui était destinée.
    func handle(_ url: URL) -> Bool {
        guard url.scheme == SpotifyAuth.appScheme, url.host == "spotify" else { return false }
        if let token = remote?.authorizationParameters(from: url)?[SPTAppRemoteAccessTokenKey] {
            wakeToken = token
            SpotifyLog.write("pilotage direct : jeton reçu au retour de Spotify")
            connect()
        }
        return true
    }

    /// Connexion à l'app Spotify (elle doit tourner) ; sans effet si déjà connecté.
    func connect(webToken: String? = nil) {
        if let webToken { self.webToken = webToken }
        guard let r = remote, !connected, !connecting else { return }
        let useWeb = !webTokenRefused && self.webToken != nil
        guard let token = useWeb ? self.webToken : wakeToken else { return }
        usingWebToken = useWeb
        connecting = true
        r.connectionParameters.accessToken = token
        r.connect()
    }

    func disconnect() {
        guard let r = built, r.isConnected else { return }
        r.disconnect()
    }

    // MARK: - Commandes (false = pas de connexion directe ou refus : l'appelant passe par l'API web)

    private func run(_ body: (SPTAppRemotePlayerAPI, @escaping SPTAppRemoteCallback) -> Void) async -> Bool {
        guard connected, let api = remote?.playerAPI else { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            body(api) { _, error in
                if let error { SpotifyLog.write("pilotage direct : commande refusée (\(error.localizedDescription))") }
                c.resume(returning: error == nil)
            }
        }
    }

    func resume() async -> Bool { await run { $0.resume($1) } }
    func pause() async -> Bool { await run { $0.pause($1) } }
    func next() async -> Bool { await run { $0.skip(toNext: $1) } }
    func previous() async -> Bool { await run { $0.skip(toPrevious: $1) } }
    func seek(_ seconds: Double) async -> Bool { await run { $0.seek(toPosition: Int(seconds * 1000), callback: $1) } }
    func setShuffle(_ on: Bool) async -> Bool { await run { $0.setShuffle(on, callback: $1) } }
    /// mode : « off », « track » ou « context » (mêmes valeurs que l'API web).
    func setRepeat(_ mode: String) async -> Bool {
        let m: SPTAppRemotePlaybackOptionsRepeatMode = mode == "track" ? .track : mode == "context" ? .context : .off
        return await run { $0.setRepeatMode(m, callback: $1) }
    }

    /// Redemande l'état de lecture (après une avance : Spotify ne le renvoie pas toujours).
    func refresh() {
        guard connected, let api = remote?.playerAPI else { return }
        api.getPlayerState { [weak self] result, _ in
            guard let st = result as? SPTAppRemotePlayerState else { return }
            MainActor.assumeIsolated { self?.received(st) }
        }
    }

    // MARK: - Délégués (appelés sur le fil principal par le kit)

    private func established() {
        connecting = false
        connected = true
        SpotifyLog.write("pilotage direct : connecté à l'app Spotify")
        guard let api = remote?.playerAPI else { return }
        api.delegate = self
        api.subscribe(toPlayerState: { _, error in
            if let error { SpotifyLog.write("pilotage direct : abonnement refusé (\(error.localizedDescription))") }
        })
        api.getPlayerState { [weak self] result, _ in
            guard let st = result as? SPTAppRemotePlayerState else { return }
            MainActor.assumeIsolated { self?.received(st) }
        }
    }

    private func failed(_ error: Error?) {
        connecting = false
        connected = false
        SpotifyLog.write("pilotage direct : connexion impossible (\(error?.localizedDescription ?? "?"))")
        // Le jeton de l'API web n'a pas le droit « app-remote-control » (compte relié avant) : essai avec celui du réveil.
        if usingWebToken, wakeToken != nil {
            webTokenRefused = true
            connect()
        }
    }

    private func received(_ st: SPTAppRemotePlayerState) {
        let r = st.playbackRestrictions
        onState?(State(uri: st.track.uri, positionMs: st.playbackPosition, durationMs: Int(st.track.duration), paused: st.isPaused,
                       canSkipNext: r.canSkipNext, canSkipPrevious: r.canSkipPrevious, canSeek: r.canSeek,
                       canShuffle: r.canToggleShuffle, canRepeat: r.canRepeatTrack || r.canRepeatContext))
    }

    nonisolated func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        MainActor.assumeIsolated { established() }
    }
    nonisolated func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        MainActor.assumeIsolated { failed(error) }
    }
    nonisolated func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        MainActor.assumeIsolated {
            connected = false
            connecting = false
            SpotifyLog.write("pilotage direct : déconnecté (\(error?.localizedDescription ?? "fin normale"))")
        }
    }
    nonisolated func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
        MainActor.assumeIsolated { received(playerState) }
    }
}
#endif
