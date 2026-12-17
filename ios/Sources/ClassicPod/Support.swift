#if os(iOS)
import ClassicPodCore
import UIKit

// Assistance : e-mail préremplis (adresse d'assistance de l'Info.plist, clé ClassicPodSupportEmail) et tickets GitHub.
// Le diagnostic joint ne contient ni adresse de serveur, ni identifiant, ni mot de passe.

extension AppModel {
    static let issuesURL = "https://github.com/sadjo/classicpod/issues/new/choose"

    /// Adresse d'assistance (vide : seuls les tickets GitHub sont proposés).
    var supportEmail: String? {
        let v = (Bundle.main.object(forInfoDictionaryKey: "ClassicPodSupportEmail") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.contains("@") ? v : nil
    }

    /// Lignes « Assistance » de l'écran Aide.
    func supportItems() -> [MenuItem] {
        var items: [MenuItem] = []
        if supportEmail != nil {
            items.append(MenuItem(title: tr("Contacter l'assistance"), subtitle: tr("e-mail"), chevron: true,
                                  action: { [unowned self] in mail(subject: tr("Assistance"), intro: tr("Votre question :"), diagnostic: false) }))
            items.append(MenuItem(title: tr("Signaler un bug"), subtitle: tr("e-mail avec un diagnostic (sans identifiant)"), chevron: true,
                                  action: { [unowned self] in
                mail(subject: tr("Bug"), intro: tr("Ce qui s'est passé :\n\n\nCe que vous attendiez :\n\n\nÉtapes pour le reproduire :\n1. \n2. \n"), diagnostic: true)
            }))
            items.append(MenuItem(title: tr("Proposer une évolution"), subtitle: tr("e-mail"), chevron: true,
                                  action: { [unowned self] in mail(subject: tr("Évolution"), intro: tr("Votre idée :\n\n\nÀ quoi elle vous servirait :\n"), diagnostic: false) }))
        }
        items.append(MenuItem(title: supportEmail == nil ? tr("Signaler un bug ou une idée") : tr("Tickets GitHub"),
                              subtitle: tr("github.com · compte GitHub requis · public"), chevron: true,
                              action: { [unowned self] in
            UIPasteboard.general.string = diagnosticText()
            if let u = URL(string: Self.issuesURL) { UIApplication.shared.open(u) }
            show(tr("Diagnostic copié : collez-le dans le ticket"))
        }))
        return items
    }

    /// Ouvre l'app Mail avec un message prérempli ; sans compte Mail, l'adresse est copiée.
    func mail(subject: String, intro: String, diagnostic: Bool) {
        guard let to = supportEmail else { return }
        var body = intro + "\n\n"
        if diagnostic { body += tr("— Diagnostic (vous pouvez le relire et le modifier) —") + "\n" + diagnosticText() }
        var c = URLComponents(); c.scheme = "mailto"; c.path = to
        c.queryItems = [URLQueryItem(name: "subject", value: "ClassicPod v\(appVersion) — " + subject), URLQueryItem(name: "body", value: body)]
        if let u = c.url, UIApplication.shared.canOpenURL(u) {
            UIApplication.shared.open(u)
        } else {
            UIPasteboard.general.string = to
            show(tr("Pas de compte Mail : adresse {0} copiée", to))
        }
    }

    /// Diagnostic : versions, appareil, types de connexions et leur état, dernières erreurs (adresses masquées).
    func diagnosticText() -> String {
        var sys = utsname(); uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        var edition = "App Store"
        var lines = [
            tr("ClassicPod {0} ({1}), édition {2}", appVersion, build, edition),
            "iOS \(UIDevice.current.systemVersion), \(model)",
            tr("Réseau : {0}", network.online ? (player.onCellular ? "4G / 5G" : "Wi-Fi") : tr("aucun")),
            tr("Connexions : {0}", connections.isEmpty ? tr("aucune") : connections.map { c in
                let state: String
                switch c.health {
                case .ok: state = "ok"; case .slow: state = tr("lente"); case .unreachable: state = tr("injoignable")
                case .login: state = tr("connexion requise"); case .unknown: state = c.connected ? tr("non vérifiée") : tr("non connectée")
                }
                return "\(c.kind.label) (\(state))"
            }.joined(separator: ", ")),
            tr("Sur l'iPhone : {0} titre(s), {1} en attente", offline.index.keptTracks.count, offline.pendingCount),
        ]
        let errors = connections.flatMap { c in c.errors.map { (c.kind.label, $0) } }.sorted { $0.1.date > $1.1.date }.prefix(5)
        if !errors.isEmpty {
            let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm"
            lines.append(tr("Dernières erreurs :"))
            lines += errors.map { kind, e in "• \(f.string(from: e.date)) \(kind) — \(e.context) : \(Self.scrub(e.message))" }
        }
        return lines.joined(separator: "\n")
    }

    /// Masque les adresses (URL, IP, e-mails) d'un message d'erreur.
    static func scrub(_ s: String) -> String {
        var t = s
        for p in [#"[a-zA-Z][a-zA-Z0-9+.-]*://[^\s)»"]+"#, #"\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b"#, #"[^\s@]+@[^\s@]+\.[a-z]{2,}"#,
                  #"\b[a-z0-9-]+(\.[a-z0-9-]+)+\.(fr|com|net|org|me|io|de|eu|lan|local)\b"#] {
            t = t.replacingOccurrences(of: p, with: "[adresse]", options: [.regularExpression, .caseInsensitive])
        }
        return t
    }
}
#endif
