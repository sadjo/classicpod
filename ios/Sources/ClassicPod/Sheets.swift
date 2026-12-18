#if os(iOS)
import ClassicPodCore
import SwiftUI

/// Champs de connexion à Audio Station : identifiant + mot de passe, puis code à 6 chiffres si DSM le demande.
/// Le mot de passe n'est jamais conservé (seuls la session et le jeton d'appareil vont dans le trousseau).
private struct DSMFields: View {
    @Binding var account: String
    @Binding var password: String
    @Binding var otp: String
    @Binding var remember: Bool
    let needsOTP: Bool
    /// Type de serveur (libellés) ; le code à 6 chiffres n'existe que pour DSM.
    var kind: SourceKind = .audioStation

    var body: some View {
        Section {
            TextField(kind == .audioStation ? tr("Identifiant DSM") : tr("Identifiant"), text: $account)
                .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
            SecureField(tr("Mot de passe"), text: $password).textContentType(.password)
        } footer: {
            switch kind {
            case .audioStation: Text(tr("Compte DSM ayant accès à Audio Station."))
            case .subsonic: Text(tr("Compte du serveur (Navidrome, Airsonic, Gonic…). Le mot de passe, gardé dans le trousseau, ne circule jamais en clair : un jeton salé est envoyé."))
            case .jellyfin: Text(tr("Compte Jellyfin ou Emby. Le mot de passe n'est pas conservé : seul le jeton d'accès va dans le trousseau."))
            default: EmptyView()
            }
        }
        if needsOTP {
            Section {
                TextField(tr("Code à 6 chiffres"), text: $otp).keyboardType(.numberPad).textContentType(.oneTimeCode)
                Toggle(tr("Se souvenir de cet iPhone"), isOn: $remember)
            } header: { Text(tr("Code de vérification")) } footer: {
                Text(tr("« Se souvenir » : DSM délivre un jeton d'appareil, le code ne sera plus demandé sur cet iPhone."))
            }
        }
    }
}

/// Connexion (ou reconnexion) d'une connexion existante.
struct LoginSheet: View {
    @Environment(AppModel.self) private var model
    let connectionID: String
    @State private var account = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var needsOTP = false
    @State private var remember = true
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        let c = model.connection(connectionID)
        NavigationStack {
            Form {
                Section { LabeledContent(tr("Serveur"), value: model.shortURL(c?.config.url ?? "")) }
                DSMFields(account: $account, password: $password, otp: $otp, remember: $remember, needsOTP: needsOTP,
                          kind: c?.kind ?? .audioStation)
                if let message { Section { Text(message).foregroundStyle(.red) } }
                Section {
                    Button(needsOTP ? tr("Valider") : tr("Se connecter")) { submit() }
                        .disabled(busy || account.isEmpty || password.isEmpty || (needsOTP && otp.count < 6))
                }
            }
            .navigationTitle(c?.name ?? tr("Connexion"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Annuler")) { model.afterLogin = nil; model.sheet = nil } } }
            .overlay { if busy { ProgressView() } }
        }
        .onAppear { if account.isEmpty { account = c?.config.account ?? "" } }
    }

    private func submit() {
        guard let c = model.connection(connectionID) else { return }
        busy = true; message = nil
        Task {
            do {
                if c.kind == .audioStation {
                    try await model.loginAudioStation(c, account: account, password: password, otp: needsOTP ? otp : nil, remember: remember)
                } else {
                    try await model.loginServer(c, account: account, password: password)
                }
            } catch AudioStationError.otpRequired {
                needsOTP = true
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Ajout d'une connexion : choix du type, puis nom, adresse et identifiants, testés avant l'enregistrement.
struct AddConnectionSheet: View {
    @Environment(AppModel.self) private var model
    @State private var kind: SourceKind?
    @State private var name = ""
    @State private var address = ""
    @State private var account = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var needsOTP = false
    @State private var remember = true
    @State private var busy = false
    @State private var message: String?

    /// Types disponibles dans cette version.
    // Spotify : proposé dès que Spotify accorde l'accès Business (SpotifyAuth.businessAccess).
    private let available: [SourceKind] = [.audioStation, .subsonic, .jellyfin] + (SpotifyAuth.businessAccess ? [.spotify] : [])

    var body: some View {
        NavigationStack {
            Form {
                if let kind {
                    Section {
                        TextField(tr("Nom affiché"), text: $name)
                        TextField(kind == .audioStation ? "https://audio.exemple.fr" : kind == .jellyfin ? "https://jellyfin.exemple.fr" : "https://musique.exemple.fr",
                                  text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } header: { Text(kind.label) } footer: {
                        Text(tr("https:// est ajouté si besoin ; http:// seulement sur le réseau local (ex. http://192.168.0.10:5000)."))
                    }
                    DSMFields(account: $account, password: $password, otp: $otp, remember: $remember, needsOTP: needsOTP, kind: kind)
                    if let message { Section { Text(message).foregroundStyle(.red) } }
                    Section {
                        Button(needsOTP ? tr("Valider") : tr("Tester et enregistrer")) { submit() }
                            .disabled(busy || name.isEmpty || address.isEmpty || account.isEmpty || password.isEmpty || (needsOTP && otp.count < 6))
                    }
                } else {
                    if model.localConnection == nil {
                        Section {
                            Button {
                                let c = model.ensureLocalConnection()
                                model.sheet = nil
                                model.push(model.sourceScreen(c))
                            } label: {
                                HStack { Text(tr("Mes fichiers")); Spacer(); Text("›").foregroundStyle(.secondary) }
                            }
                        } footer: { Text(tr("Votre musique copiée sur l'iPhone : app Fichiers, Finder ou iTunes, transfert Wi-Fi.")) }
                    }
                    Section {
                        ForEach(available, id: \.self) { k in
                            Button {
                                // Deezer : connexion sur deezer.com (pas d'adresse ni de mot de passe à saisir ici).
                                if k == .deezer { model.sheet = .deezerLogin(nil); return }
                                // Spotify : Client ID de l'app créée sur developer.spotify.com, puis connexion chez Spotify.
                                if k == .spotify { model.sheet = .spotifyLogin(nil); return }
                                kind = k
                                name = ["audioStation": "Synology Audio", "subsonic": "Navidrome", "jellyfin": "Jellyfin"][k.rawValue] ?? k.label
                            } label: {
                                HStack {
                                    Text(k.label).foregroundStyle(available.contains(k) ? Color.primary : .secondary)
                                    Spacer()
                                    Text(available.contains(k) ? "›" : tr("bientôt")).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(!available.contains(k))
                        }
                    } header: { Text(tr("Type de connexion")) } footer: {
                        Text(tr("Plusieurs connexions du même type sont possibles (ex. deux NAS)."))
                    }
                }
            }
            .navigationTitle(tr("Ajouter une connexion"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(kind == nil ? tr("Annuler") : tr("Types")) { if kind == nil { model.sheet = nil } else { kind = nil; needsOTP = false; message = nil } }
                }
            }
            .overlay { if busy { ProgressView() } }
        }
    }

    private func submit() {
        guard let url = AudioStationClient.normalize(address) else {
            message = tr("Adresse invalide (http:// n'est accepté que pour une adresse locale).")
            return
        }
        busy = true; message = nil
        Task {
            do {
                if kind == .audioStation {
                    try await model.createAudioStation(name: name, url: url, account: account, password: password,
                                                       otp: needsOTP ? otp : nil, remember: remember)
                } else if let kind {
                    try await model.createServer(kind, name: name, url: url, account: account, password: password)
                }
            } catch AudioStationError.otpRequired {
                needsOTP = true
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Modification de l'adresse d'une connexion : normalisation, vérification, puis reconnexion si elle change.
struct AddressSheet: View {
    @Environment(AppModel.self) private var model
    let connectionID: String
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://audio.exemple.fr", text: $text)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: {
                    Text(tr("https:// est ajouté si besoin ; http:// seulement sur le réseau local. Si l'adresse change, reconnexion demandée."))
                }
                if let message { Section { Text(message).foregroundStyle(.red) } }
                Section { Button(tr("Enregistrer")) { save() }.disabled(busy) }
            }
            .navigationTitle(tr("Adresse"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Annuler")) { model.sheet = nil } } }
            .overlay { if busy { ProgressView() } }
        }
        .onAppear { text = model.connection(connectionID)?.config.url ?? "" }
    }

    private func save() {
        guard let c = model.connection(connectionID) else { return }
        guard let url = AudioStationClient.normalize(text) else {
            message = tr("Adresse invalide (http:// n'est accepté que pour une adresse locale).")
            return
        }
        busy = true; message = nil
        Task {
            do { try await model.setAddress(c, url) }
            catch { message = tr("Adresse injoignable : {0}", error.localizedDescription) }
            busy = false
        }
    }
}

/// Nom affiché d'une connexion.
struct RenameSheet: View {
    @Environment(AppModel.self) private var model
    let connectionID: String
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form { TextField(tr("Nom"), text: $text).onSubmit(save) }
                .navigationTitle(tr("Nom de la connexion"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Annuler")) { model.sheet = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button(tr("OK"), action: save).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
        }
        .presentationDetents([.medium])
        .onAppear { text = model.connection(connectionID)?.name ?? "" }
    }

    private func save() { if let c = model.connection(connectionID) { model.rename(c, text) } }
}

/// Recherche dans une connexion (clavier de l'iPhone).
struct SearchSheet: View {
    @Environment(AppModel.self) private var model
    let connectionID: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("Artiste, album, titre"), text: $text)
                    .focused($focused).submitLabel(.search).onSubmit(go)
                    .autocorrectionDisabled()
            }
            .navigationTitle(tr("Rechercher dans « {0} »", model.connection(connectionID)?.name ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Annuler")) { model.sheet = nil } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Chercher"), action: go).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }

    private func go() {
        let k = text.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty, let c = model.connection(connectionID) else { return }
        model.sheet = nil
        model.push(model.searchResultsScreen(c, k))
    }
}
#endif
