#if os(iOS)
import ClassicPodCore
import SwiftUI

// Guide de première utilisation (5 pages) et aide (Réglages → Aide) : des fiches de quelques pages, parcourues à la
// molette (tourner : page suivante ou précédente), au doigt (glisser, toucher) ; bouton central : continuer ; MENU :
// quitter.

struct GuidePage {
    /// Symbole de la page (SF Symbols).
    var symbol: String
    var title: String
    /// Lignes du texte (une idée par ligne).
    var lines: [String]
}

extension AppModel {

    /// Écran de fiche : une ligne (invisible) par page, pour la molette et le bouton central.
    func guideScreen(_ title: String, _ pages: [GuidePage], finishLabel: String = "Terminer",
                     onFinish: @escaping @MainActor () -> Void) -> Screen {
        let s = Screen(title, kind: .guide)
        s.guide = pages
        s.items = pages.indices.map { i in
            MenuItem(title: i == pages.count - 1 ? finishLabel : "Suivant", action: { [unowned s] in
                if i < pages.count - 1 { s.selection = i + 1; Haptics.tick() } else { onFinish() }
            })
        }
        return s
    }

    // MARK: - Première utilisation

    /// Affiché au premier lancement (et depuis Réglages → Aide).
    func onboardingScreen() -> Screen {
        let s = guideScreen("Première utilisation", onboardingPages, finishLabel: connections.isEmpty ? "Ajouter une connexion" : "C'est parti") { [unowned self] in
            settings.guideSeen = true
            pop()
            if connections.isEmpty { sheet = .addConnection }
        }
        s.onCancel = { [unowned self] in settings.guideSeen = true }
        return s
    }

    var onboardingPages: [GuidePage] {
        var services = "Synology Audio Station, Subsonic / Navidrome, Jellyfin / Emby et Spotify"
        return [
            GuidePage(symbol: "hifispeaker.fill", title: "Bienvenue dans ClassicPod", lines: [
                "Votre musique, à la molette, dans une seule interface.",
                services + ".",
                "Tournez la molette ou glissez au doigt pour continuer.",
            ]),
            GuidePage(symbol: "circle.circle", title: "La molette", lines: [
                "Tourner : se déplacer dans les listes.",
                "Bouton central : choisir · maintenu : actions.",
                "MENU : revenir · maintenu : menu principal.",
                "◀◀ ▶▶ : titre précédent, suivant · ▶❚❚ : lecture, pause.",
                "Au doigt aussi : glisser une liste, toucher une ligne.",
            ]),
            GuidePage(symbol: "plus.circle", title: "Ajoutez vos sources", lines: [
                "Réglages → Connexions → + Ajouter une connexion.",
                "Choisissez le service, puis l'adresse et le compte.",
                "Plusieurs connexions possibles, même du même type.",
                "Chacune apparaît dans le menu principal.",
            ]),
            GuidePage(symbol: "music.note.list", title: "Écoutez", lines: [
                "Artistes, Albums (carrousel), Morceaux, Playlists, Rechercher.",
                "Bouton central maintenu : favoris, garder sur l'iPhone…",
                "« En cours » : le centre choisit ce que règle la molette",
                "(position, volume, aléatoire, répétition).",
            ]),
            GuidePage(symbol: "checkmark.circle", title: "C'est prêt", lines: [
                "Favoris et « Sur l'iPhone » (hors ligne) dans le menu principal.",
                "Toute l'aide : Réglages → Aide.",
                connections.isEmpty ? "Bouton central : ajouter votre première connexion." : "Bouton central : c'est parti.",
            ]),
        ]
    }

    // MARK: - Aide (Réglages → Aide)

    func helpScreen() -> Screen {
        Screen("Aide") { [unowned self] in
            helpTopics.map { topic in
                MenuItem(title: topic.title, subtitle: topic.subtitle, chevron: true, action: { [unowned self] in
                    push(guideScreen(topic.title, topic.pages, finishLabel: "Retour") { [unowned self] in pop() })
                })
            } + [MenuItem(title: "Revoir la première utilisation", chevron: true,
                          action: { [unowned self] in push(onboardingScreen()) })]
              + supportItems()
        }
    }

    var helpTopics: [(title: String, subtitle: String, pages: [GuidePage])] {
        var sources: [GuidePage] = [
            GuidePage(symbol: "plus.circle", title: "Ajouter une connexion", lines: [
                "Réglages → Connexions → + Ajouter une connexion.",
                "Choisissez le service, donnez un nom, l'adresse et le compte.",
                "La connexion est vérifiée avant d'être enregistrée.",
                "Les mots de passe et jetons restent dans le trousseau de l'iPhone.",
            ]),
            GuidePage(symbol: "server.rack", title: "Serveurs", lines: [
                "Synology Audio Station : adresse du NAS, compte DSM ;",
                "double authentification : code demandé une fois, iPhone reconnu.",
                "Subsonic / OpenSubsonic (Navidrome…) et Jellyfin / Emby :",
                "adresse du serveur, identifiant et mot de passe.",
                "http:// seulement sur le réseau local.",
            ]),
        ]
        sources.append(GuidePage(symbol: "slider.horizontal.3", title: "Gérer les connexions", lines: [
            "Réglages → Connexions → une connexion : nom, adresse, compte,",
            "diagnostic, déconnexion, suppression.",
            "Ordre de l'accueil : appui central puis molette, ou glisser au doigt.",
        ]))
        return [
            ("La molette", "tourner, boutons, appuis maintenus", [
                GuidePage(symbol: "circle.circle", title: "Tourner", lines: [
                    "Tourner le doigt sur l'anneau : un cran = une ligne.",
                    "Sens horaire : vers le bas · inverse : vers le haut.",
                    "Sensibilité : Réglages → Apparence.",
                ]),
                GuidePage(symbol: "button.programmable", title: "Les boutons", lines: [
                    "Centre : choisir · maintenu : actions de la ligne.",
                    "MENU : écran précédent · maintenu : menu principal.",
                    "◀◀ ▶▶ : titre précédent, suivant.",
                    "▶❚❚ : lecture, pause · maintenu : ouvre « En cours ».",
                ]),
                GuidePage(symbol: "hand.point.up.left", title: "Au doigt", lines: [
                    "Glisser une liste pour la faire défiler, toucher une ligne.",
                    "Longues listes : index des lettres à droite.",
                    "Barre du haut : ▶ ouvre « En cours ».",
                ]),
            ]),
            ("Menus et navigation", "menu principal, listes, carrousel", [
                GuidePage(symbol: "list.bullet", title: "Le menu principal", lines: [
                    "Favoris, Sur l'iPhone, vos connexions, En cours,",
                    "Lecture aléatoire, Réglages.",
                    "« En cours » maintenu : vide la liste de lecture.",
                ]),
                GuidePage(symbol: "square.stack", title: "Dans une connexion", lines: [
                    "Artistes, Albums, Morceaux, Genres, Playlists, Rechercher.",
                    "Albums et artistes en carrousel : la molette fait défiler les pochettes.",
                    "Playlist : « ⇅ Ordre » change l'ordre (gardé pour cette playlist).",
                ]),
            ]),
            ("Connexions", "ajouter, serveurs, Spotify, ordre", sources),
            ("Spotify", "compte Premium, app Spotify", [
                GuidePage(symbol: "dot.radiowaves.left.and.right", title: "Spotify", lines: [
                    "La musique est jouée par l'app Spotify, pilotée par ClassicPod.",
                    "Compte Premium et app Spotify installée.",
                    "Si Spotify est fermée, elle s'ouvre, joue et vous ramène ici.",
                ]),
                GuidePage(symbol: "exclamationmark.circle", title: "Bon à savoir", lines: [
                    "Playlists créées par Spotify (ÉDITO) : non lisibles par les autres apps ;",
                    "maintenir le centre → « Ouvrir dans l'app Spotify ».",
                    "Spotify ne peut pas être gardé sur l'iPhone (contenu protégé).",
                ]),
            ]),
            ("En cours", "molette, gestes, aléatoire, répétition", [
                GuidePage(symbol: "play.circle", title: "L'écran « En cours »", lines: [
                    "Bouton central : choisit ce que règle la molette :",
                    "position dans le titre, volume, aléatoire, répétition.",
                    "Toucher la pochette : lecture, pause.",
                    "Glisser la pochette : titre suivant ou précédent.",
                ]),
                GuidePage(symbol: "ellipsis.circle", title: "Actions", lines: [
                    "Centre maintenu : actions du titre en cours (note, garder sur l'iPhone…).",
                    "◀◀ après 3 s : retour au début du titre.",
                    "Répétition : non, tout, titre.",
                ]),
            ]),
            ("Favoris et actions", "centre maintenu sur une ligne", [
                GuidePage(symbol: "star", title: "Centre maintenu", lines: [
                    "Sur un album ou une playlist : lire, ★ favoris, garder sur l'iPhone.",
                    "Sur un titre : lire maintenant, note, garder sur l'iPhone.",
                    "Les favoris apparaissent en tête du menu principal.",
                ]),
            ]),
            ("Sur l'iPhone", "écoute hors ligne", [
                GuidePage(symbol: "arrow.down.circle", title: "Garder sur l'iPhone", lines: [
                    "Centre maintenu sur un titre, un album ou une playlist →",
                    "« Garder sur l'iPhone » : lecture sans réseau.",
                    "Pastille IPHONE : titre gardé · ↓ : en attente.",
                ]),
                GuidePage(symbol: "internaldrive", title: "Téléchargements", lines: [
                    "Menu principal → Sur l'iPhone : albums, playlists, morceaux, espace.",
                    "Qualité et 4G / 5G : Réglages → Qualité.",
                    "Sans Wi-Fi, les téléchargements attendent (sauf 4G / 5G autorisée).",
                ]),
            ]),
            ("Réglages", "qualité, apparence, vibrations", [
                GuidePage(symbol: "gearshape", title: "Réglages", lines: [
                    "Qualité : lecture en Wi-Fi, en 4G / 5G, titres gardés.",
                    "Apparence : style, couleurs, taille du texte, carrousel,",
                    "mode immersif, sensibilité de la molette, vibrations.",
                    "Les choix de couleur se prévisualisent en tournant la molette.",
                ]),
            ]),
            ("En cas de problème", "connexion, réseau, lecture", [
                GuidePage(symbol: "stethoscope", title: "Diagnostic", lines: [
                    "⚠ dans le menu principal : service injoignable ou connexion requise.",
                    "Réglages → Connexions → une connexion → Diagnostic.",
                    "Sans réseau : les listes déjà vues et « Sur l'iPhone » restent disponibles.",
                    "Titre indisponible : appui central pour réessayer.",
                ]),
            ]),
        ]
    }
}

/// Page de fiche : symbole, titre, texte, points de progression.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    let screen: Screen
    let theme: Theme

    var body: some View {
        let i = min(screen.selection, max(screen.guide.count - 1, 0))
        let page = screen.guide[safe: i]
        VStack(spacing: 10 * theme.scale) {
            Spacer(minLength: 4)
            if let page {
                Image(systemName: page.symbol)
                    .font(.system(size: 34 * theme.scale, weight: .regular))
                    .foregroundStyle(theme.accent)
                    .frame(width: 64 * theme.scale, height: 64 * theme.scale)
                    .background(theme.accent.opacity(0.14), in: Circle())
                Text(page.title).font(.system(size: 19 * theme.scale, weight: .bold)).foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 5 * theme.scale) {
                    ForEach(Array(page.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 14 * theme.scale)).foregroundStyle(theme.ink.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                ForEach(0..<screen.guide.count, id: \.self) { k in
                    Circle().fill(k == i ? theme.accent : theme.muted.opacity(0.35)).frame(width: 7, height: 7)
                }
            }
            Text(i == screen.guide.count - 1 ? "centre : " + (screen.items.last?.title.lowercased() ?? "terminer")
                                             : "molette ou glisser : page suivante · centre : continuer")
                .font(.system(size: 11 * theme.scale)).foregroundStyle(theme.muted)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.2), value: i)
        .onTapGesture { model.select() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height), abs(v.translation.width) > 40 else { return }
            let n = max(0, min(screen.guide.count - 1, i + (v.translation.width < 0 ? 1 : -1)))
            if n != i { screen.selection = n; Haptics.tick() }
        })
    }
}
#endif
