#if os(iOS)
import ClassicPodCore
import SwiftUI
import UIKit

/// Règles de Spotify pour les apps partenaires (Design & Branding Guidelines) : logo officiel à côté de tout contenu
/// Spotify, lien « Écouter sur Spotify » (ou « Obtenir Spotify gratuitement » sans l'app), pochettes intactes.
enum SpotifyBrand {
    /// Fiche de l'app Spotify sur l'App Store.
    static let appStore = URL(string: "https://apps.apple.com/app/id324684580")!
    static var installed: Bool { URL(string: "spotify:").map { UIApplication.shared.canOpenURL($0) } ?? false }
    static func url(_ type: String, _ id: String) -> URL? { URL(string: "https://open.spotify.com/\(type)/\(id)") }
    /// Coins des pochettes Spotify (4 pt sur iPhone).
    static let artworkCorner: CGFloat = 4
}

/// Logo officiel de Spotify (fichiers du kit de Spotify, non modifiés) : logo complet (icône + « Spotify ») au moins
/// 70 pt de large, ou icône seule (au moins 21 pt) quand la place manque. Blanc sur fond sombre, noir sur fond clair.
struct SpotifyLogo: View {
    var dark: Bool
    var height: CGFloat = 20
    var iconOnly = false

    var body: some View {
        let name = "spotify-\(iconOnly ? "icone" : "logo")-\(dark ? "white" : "black")"
        if let img = UIImage(named: name) {
            Image(uiImage: img).resizable().interpolation(.high).scaledToFit()
                .frame(height: iconOnly ? max(height, 21) : max(height, 20))
                .accessibilityLabel("Spotify")
        }
    }
}

extension Color {
    /// Couleur claire (pour choisir le logo blanc ou noir).
    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.55
    }
}

extension AppModel {
    /// Lien vers Spotify pour un contenu Spotify (titre, album, artiste, playlist).
    func spotifyLinkItem(_ type: String, _ raw: String) -> MenuItem? {
        if SpotifyBrand.installed, let u = SpotifyBrand.url(type, raw) {
            return MenuItem(title: tr("Écouter sur Spotify"), subtitle: tr("ouvre l'app Spotify"), icon: .source(.spotify),
                            action: { [unowned self] in pop(); UIApplication.shared.open(u) })
        }
        return MenuItem(title: tr("Obtenir Spotify gratuitement"), subtitle: "App Store", icon: .source(.spotify),
                        action: { [unowned self] in pop(); UIApplication.shared.open(SpotifyBrand.appStore) })
    }

    /// Connexion de la ligne ou de l'écran : Spotify ?
    func isSpotify(_ sourceID: String?) -> Bool { sourceID.flatMap { connection($0)?.kind } == .spotify }
}
#endif
