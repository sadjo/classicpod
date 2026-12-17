#if os(iOS)
import AuthenticationServices
import ClassicPodCore
import CryptoKit
import SwiftUI

/// Connexion à Spotify : app créée par l'utilisateur sur developer.spotify.com (Client ID), page de connexion de
/// Spotify dans la feuille sécurisée d'iOS, code + PKCE, jeton de rafraîchissement rangé dans le trousseau.
struct SpotifyLoginSheet: View {
    @Environment(AppModel.self) private var model
    /// Connexion existante à reconnecter, ou nil pour en créer une.
    let connectionID: String?
    @State private var clientID = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                if SpotifyAuth.bundledClientID == nil {
                    Section {
                        TextField("Client ID", text: $clientID)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(.body, design: .monospaced))
                    } header: { Text("App Spotify") } footer: {
                        Text("""
                        Une fois : sur developer.spotify.com → Dashboard → Create app. Redirect URI : \(SpotifyAuth.redirectURI) \
                        (exactement), API : Web API et iOS, iOS app bundle : \(Bundle.main.bundleIdentifier ?? ""). \
                        Copiez ici le « Client ID » (pas de secret nécessaire).
                        """)
                    }
                }
                Section {
                    Text("La page de connexion de Spotify s'ouvre ; acceptez l'accès à votre bibliothèque et à la commande de la lecture.")
                } footer: {
                    Text("La lecture se fait dans l'app Spotify, pilotée par ClassicPod : compte Premium requis, app Spotify installée.")
                }
                if let message { Section { Text(message).foregroundStyle(.red) } }
                Section {
                    Button("Se connecter à Spotify") { start() }
                        .disabled(busy || (SpotifyAuth.bundledClientID == nil && clientID.trimmingCharacters(in: .whitespaces).count < 20))
                }
            }
            .navigationTitle("Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { model.afterLogin = nil; model.sheet = nil } } }
            .overlay { if busy { ProgressView() } }
        }
        .onAppear { if clientID.isEmpty { clientID = SpotifyAuth.bundledClientID ?? model.connection(connectionID)?.config.clientID ?? "" } }
    }

    private func start() {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        busy = true; message = nil
        Task {
            do { try await model.spotifyLogin(clientID: id, connectionID: connectionID) }
            catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin { message = "Connexion annulée" }
            catch { message = error.localizedDescription }
            busy = false
        }
    }
}

/// ASWebAuthenticationSession en async/await.
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var current: WebAuth?
    private var session: ASWebAuthenticationSession?

    static func start(url: URL, scheme: String) async throws -> URL {
        let w = WebAuth()
        current = w
        defer { current = nil }
        return try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, error in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? SourceError.message("Connexion interrompue")) }
            }
            s.presentationContextProvider = w
            s.prefersEphemeralWebBrowserSession = false
            w.session = s
            s.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
                ?? ASPresentationAnchor()
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension AppModel {
    /// Connexion OAuth (PKCE) ; crée la connexion ou la rouvre.
    func spotifyLogin(clientID: String, connectionID: String?) async throws {
        let verifier = Data((0..<48).map { _ in UInt8.random(in: 0...255) }).base64URL
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = UUID().uuidString
        let callback = try await WebAuth.start(url: SpotifyAuth.authorizeURL(clientID: clientID, challenge: challenge, state: state),
                                               scheme: SpotifyAuth.appScheme)
        let q = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = q.first(where: { $0.name == "error" })?.value {
            throw SourceError.message(err == "access_denied" ? "Accès refusé sur Spotify." : "Spotify : \(err)")
        }
        guard q.first(where: { $0.name == "state" })?.value == state, let code = q.first(where: { $0.name == "code" })?.value else {
            throw SourceError.message("Réponse de Spotify invalide.")
        }
        let refresh = try await SpotifyAuth.exchange(code: code, verifier: verifier, clientID: clientID)
        // Nom du compte (vérifie aussi que l'API répond avec ce jeton).
        let api = SpotifyAPI(auth: SpotifyAuth(clientID: clientID, refreshToken: refresh))
        let me = try await api.request("me").d
        let name = (me["display_name"] as? String) ?? (me["id"] as? String) ?? "Spotify"
        // Lecture pilotée (App Remote) : Spotify Premium exigé ; avec un compte gratuit, Spotify impose la lecture
        // aléatoire et interdit la plupart des commandes.
        if (me["product"] as? String).map({ $0 != "premium" }) ?? false {
            throw SourceError.message("ClassicPod demande un compte Spotify Premium. Spotify Premium permet de lire n'importe quel titre, sans publicité : essai gratuit sur spotify.com/premium.")
        }
        if let c = connection(connectionID) {
            Keychain.set(c.secretKey("token"), refresh)
            c.config.clientID = clientID
            c.config.account = name
            c.rebuild()
            saveConnections()
            loginDone(c)
        } else {
            var cfg = SourceConfig(kind: .spotify, name: "Spotify", account: name)
            cfg.clientID = clientID
            Keychain.set("\(cfg.id).token", refresh)
            addConnection(Connection(config: cfg))
        }
    }
}
#endif
