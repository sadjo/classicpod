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
    func guideScreen(_ title: String, _ pages: [GuidePage], finishLabel: String = tr("Terminer"),
                     onFinish: @escaping @MainActor () -> Void) -> Screen {
        let s = Screen(title, kind: .guide)
        s.guide = pages
        s.items = pages.indices.map { i in
            MenuItem(title: i == pages.count - 1 ? finishLabel : tr("Suivant"), action: { [unowned s] in
                if i < pages.count - 1 { s.selection = i + 1; Haptics.tick() } else { onFinish() }
            })
        }
        return s
    }

    // MARK: - Première utilisation

    /// Affiché au premier lancement (et depuis Réglages → Aide).
    func onboardingScreen() -> Screen {
        let s = guideScreen(tr("Première utilisation"), onboardingPages, finishLabel: connections.isEmpty ? tr("Ajouter une connexion") : tr("C'est parti")) { [unowned self] in
            settings.guideSeen = true
            pop()
            if connections.isEmpty { sheet = .addConnection }
        }
        s.onCancel = { [unowned self] in settings.guideSeen = true }
        return s
    }

    var onboardingPages: [GuidePage] {
        var services = tr("Synology Audio Station, Subsonic / Navidrome et Jellyfin / Emby")
        return [
            GuidePage(symbol: "hifispeaker.fill", title: tr("Bienvenue dans ClassicPod"), lines: [
                tr("Votre musique, à la molette, dans une seule interface."),
                services + ".",
                tr("Tournez la molette ou glissez au doigt pour continuer."),
            ]),
            GuidePage(symbol: "circle.circle", title: tr("La molette"), lines: [
                tr("Tourner : se déplacer dans les listes."),
                tr("Bouton central : choisir · maintenu : actions."),
                tr("MENU : revenir · maintenu : menu principal."),
                tr("◀◀ ▶▶ : titre précédent, suivant · ▶❚❚ : lecture, pause."),
                tr("Au doigt aussi : glisser une liste, toucher une ligne."),
            ]),
            GuidePage(symbol: "plus.circle", title: tr("Ajoutez vos sources"), lines: [
                tr("Réglages → Connexions → + Ajouter une connexion."),
                tr("Choisissez le service, puis l'adresse et le compte."),
                tr("Plusieurs connexions possibles, même du même type."),
                tr("Chacune apparaît dans le menu principal."),
            ]),
            GuidePage(symbol: "music.note.list", title: tr("Écoutez"), lines: [
                tr("Artistes, Albums (carrousel), Morceaux, Playlists, Rechercher."),
                tr("Bouton central maintenu : favoris, garder sur l'iPhone…"),
                tr("« En cours » : le centre choisit ce que règle la molette"),
                tr("(position, volume, aléatoire, répétition)."),
            ]),
            GuidePage(symbol: "checkmark.circle", title: tr("C'est prêt"), lines: [
                tr("Favoris et « Sur l'iPhone » (hors ligne) dans le menu principal."),
                tr("Toute l'aide : Réglages → Aide."),
                connections.isEmpty ? tr("Bouton central : ajouter votre première connexion.") : tr("Bouton central : c'est parti."),
            ]),
        ]
    }

    // MARK: - Aide (Réglages → Aide)

    func helpScreen() -> Screen {
        Screen(tr("Aide")) { [unowned self] in
            helpTopics.map { topic in
                MenuItem(title: topic.title, subtitle: topic.subtitle, chevron: true, action: { [unowned self] in
                    push(guideScreen(topic.title, topic.pages, finishLabel: tr("Retour")) { [unowned self] in pop() })
                })
            } + [MenuItem(title: tr("Revoir la première utilisation"), chevron: true,
                          action: { [unowned self] in push(onboardingScreen()) })]
              + supportItems()
        }
    }

    /// Aide Spotify : édition perso seulement (masqué dans l'édition App Store en attendant l'accès étendu de Spotify).
    var spotifyHelp: [(title: String, subtitle: String, pages: [GuidePage])] {
        return []
    }

    var helpTopics: [(title: String, subtitle: String, pages: [GuidePage])] {
        var sources: [GuidePage] = [
            GuidePage(symbol: "plus.circle", title: tr("Ajouter une connexion"), lines: [
                tr("Réglages → Connexions → + Ajouter une connexion."),
                tr("Choisissez le service, donnez un nom, l'adresse et le compte."),
                tr("La connexion est vérifiée avant d'être enregistrée."),
                tr("Les mots de passe et jetons restent dans le trousseau de l'iPhone."),
            ]),
            GuidePage(symbol: "server.rack", title: tr("Serveurs"), lines: [
                tr("Synology Audio Station : adresse du NAS, compte DSM ;"),
                tr("double authentification : code demandé une fois, iPhone reconnu."),
                tr("Subsonic / OpenSubsonic (Navidrome…) et Jellyfin / Emby :"),
                tr("adresse du serveur, identifiant et mot de passe."),
                tr("http:// seulement sur le réseau local."),
            ]),
        ]
        sources.append(GuidePage(symbol: "slider.horizontal.3", title: tr("Gérer les connexions"), lines: [
            tr("Réglages → Connexions → une connexion : nom, adresse, compte,"),
            tr("diagnostic, déconnexion, suppression."),
            tr("Ordre de l'accueil : appui central puis molette, ou glisser au doigt."),
        ]))
        return [
            (tr("La molette"), tr("tourner, boutons, appuis maintenus"), [
                GuidePage(symbol: "circle.circle", title: tr("Tourner"), lines: [
                    tr("Tourner le doigt sur l'anneau : un cran = une ligne."),
                    tr("Sens horaire : vers le bas · inverse : vers le haut."),
                    tr("Sensibilité : Réglages → Apparence."),
                ]),
                GuidePage(symbol: "button.programmable", title: tr("Les boutons"), lines: [
                    tr("Centre : choisir · maintenu : actions de la ligne."),
                    tr("MENU : écran précédent · maintenu : menu principal."),
                    tr("◀◀ ▶▶ : titre précédent, suivant."),
                    tr("▶❚❚ : lecture, pause · maintenu : ouvre « En cours »."),
                ]),
                GuidePage(symbol: "hand.point.up.left", title: tr("Au doigt"), lines: [
                    tr("Glisser une liste pour la faire défiler, toucher une ligne."),
                    tr("Longues listes : index des lettres à droite."),
                    tr("Barre du haut : ▶ ouvre « En cours »."),
                ]),
            ]),
            (tr("Menus et navigation"), tr("menu principal, listes, carrousel"), [
                GuidePage(symbol: "list.bullet", title: tr("Le menu principal"), lines: [
                    tr("Favoris, Sur l'iPhone, vos connexions, En cours,"),
                    tr("Lecture aléatoire, Réglages."),
                    tr("« En cours » maintenu : vide la liste de lecture."),
                ]),
                GuidePage(symbol: "square.stack", title: tr("Dans une connexion"), lines: [
                    tr("Artistes, Albums, Morceaux, Genres, Playlists, Rechercher."),
                    tr("Albums et artistes en carrousel : la molette fait défiler les pochettes."),
                    tr("Playlist : « ⇅ Ordre » change l'ordre (gardé pour cette playlist)."),
                ]),
            ]),
            (tr("Connexions"), tr("ajouter, serveurs, ordre"), sources),
        ] + spotifyHelp + [
            (tr("En cours"), tr("molette, gestes, aléatoire, répétition"), [
                GuidePage(symbol: "play.circle", title: tr("L'écran « En cours »"), lines: [
                    tr("Bouton central : choisit ce que règle la molette :"),
                    tr("position dans le titre, volume, aléatoire, répétition."),
                    tr("Toucher la pochette : lecture, pause."),
                    tr("Glisser la pochette : titre suivant ou précédent."),
                ]),
                GuidePage(symbol: "ellipsis.circle", title: tr("Actions"), lines: [
                    tr("Centre maintenu : actions du titre en cours (note, garder sur l'iPhone…)."),
                    tr("◀◀ après 3 s : retour au début du titre."),
                    tr("Répétition : non, tout, titre."),
                ]),
            ]),
            (tr("Favoris et actions"), tr("centre maintenu sur une ligne"), [
                GuidePage(symbol: "star", title: tr("Centre maintenu"), lines: [
                    tr("Sur un album ou une playlist : lire, ★ favoris, garder sur l'iPhone."),
                    tr("Sur un titre : lire maintenant, note, garder sur l'iPhone."),
                    tr("Les favoris apparaissent en tête du menu principal."),
                ]),
            ]),
            (tr("Mes fichiers"), tr("votre musique copiée sur l'iPhone"), [
                GuidePage(symbol: "folder.badge.plus", title: tr("Ajouter de la musique"), lines: [
                    tr("Mes fichiers → Ajouter des fichiers… : depuis l'app Fichiers."),
                    tr("Ou déposez-les dans Fichiers → Sur mon iPhone → ClassicPod,"),
                    tr("ou par le Finder / iTunes, iPhone branché, onglet Fichiers."),
                    tr("MP3, AAC, ALAC, FLAC, WAV, AIFF."),
                ]),
                GuidePage(symbol: "wifi", title: tr("Transfert Wi-Fi"), lines: [
                    tr("Mes fichiers → Transfert Wi-Fi : adresse et code affichés."),
                    tr("Ouvrez l'adresse sur un ordinateur du même Wi-Fi, saisissez le code,"),
                    tr("puis glissez des fichiers ou des dossiers."),
                    tr("Le transfert s'arrête en quittant l'écran."),
                ]),
                GuidePage(symbol: "sparkles", title: tr("Infos et pochettes"), lines: [
                    tr("Chaque album est recherché sur MusicBrainz : noms, numéros, pochette."),
                    tr("En cas de doute : « À vérifier », à choisir ou laisser tel quel."),
                    tr("Vos fichiers ne sont jamais modifiés ; centre maintenu sur un album :"),
                    tr("« Annuler les corrections » ou « Rechercher à nouveau »."),
                ]),
            ]),
            (tr("Sur l'iPhone"), tr("écoute hors ligne"), [
                GuidePage(symbol: "arrow.down.circle", title: tr("Garder sur l'iPhone"), lines: [
                    tr("Centre maintenu sur un titre, un album ou une playlist →"),
                    tr("« Garder sur l'iPhone » : lecture sans réseau."),
                    tr("Icône téléphone : gardé · ★ : favori · ⬇︎ : en attente."),
                ]),
                GuidePage(symbol: "internaldrive", title: tr("Téléchargements"), lines: [
                    tr("Menu principal → Sur l'iPhone : albums, playlists, morceaux, espace."),
                    tr("Qualité et 4G / 5G : Réglages → Qualité."),
                    tr("Sans Wi-Fi, les téléchargements attendent (sauf 4G / 5G autorisée)."),
                ]),
            ]),
            (tr("Réglages"), tr("qualité, apparence, vibrations"), [
                GuidePage(symbol: "gearshape", title: tr("Réglages"), lines: [
                    tr("Qualité : lecture en Wi-Fi, en 4G / 5G, titres gardés."),
                    tr("Apparence : style, couleurs, taille du texte, carrousel,"),
                    tr("mode immersif, sensibilité de la molette, vibrations."),
                    tr("Les choix de couleur se prévisualisent en tournant la molette."),
                ]),
            ]),
            (tr("En cas de problème"), tr("connexion, réseau, lecture"), [
                GuidePage(symbol: "stethoscope", title: tr("Diagnostic"), lines: [
                    tr("⚠ dans le menu principal : service injoignable ou connexion requise."),
                    tr("Réglages → Connexions → une connexion → Diagnostic."),
                    tr("Sans réseau : les listes déjà vues et « Sur l'iPhone » restent disponibles."),
                    tr("Titre indisponible : appui central pour réessayer."),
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
            Text(i == screen.guide.count - 1 ? tr("centre : {0}", screen.items.last?.title.lowercased() ?? tr("terminer"))
                                             : tr("molette ou glisser : page suivante · centre : continuer"))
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
