package me.sadjo.classicpod

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.tr
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// Guide de première utilisation (5 pages) et aide (Réglages → Aide) : des fiches de quelques pages, parcourues à la
// molette (tourner : page suivante ou précédente), au doigt (glisser, toucher) ; bouton central : continuer ; MENU :
// quitter. Assistance (e-mail, tickets GitHub). Port de Guide.swift et Support.swift.

/** Symbole d'une page de fiche (dessiné avec les icônes Material). */
enum class GuideSymbol { Speaker, Wheel, Add, Music, Check, Buttons, Hand, List, Stack, Server, Sliders, Radio, Warning, Play, More, Star, Download, Drive, Gear, Stethoscope }

class GuidePage(val symbol: GuideSymbol, val title: String, val lines: List<String>)

/** Écran de fiche : une ligne (invisible) par page, pour la molette et le bouton central. */
fun AppModel.guideScreen(title: String, pages: List<GuidePage>, finishLabel: String = tr("Terminer"), onFinish: () -> Unit): Screen {
    val s = Screen(title, Screen.Kind.guide)
    s.guide = pages
    s.items = pages.indices.map { i ->
        MenuItem(if (i == pages.size - 1) finishLabel else tr("Suivant"), action = {
            if (i < pages.size - 1) { s.selection = i + 1; haptics.tick() } else onFinish()
        })
    }
    return s
}

// MARK: - Première utilisation

/** Affiché au premier lancement (et depuis Réglages → Aide). */
fun AppModel.onboardingScreen(): Screen {
    val s = guideScreen(tr("Première utilisation"), onboardingPages(), if (connections.isEmpty()) tr("Ajouter une connexion") else tr("C'est parti")) {
        updateSettings { it.copy(guideSeen = true) }
        pop()
        if (connections.isEmpty()) sheet = SheetKind.AddConnection
    }
    s.onCancel = { updateSettings { it.copy(guideSeen = true) } }
    return s
}

private val services: String
    get() = if (SpotifyAuth.BUSINESS_ACCESS) tr("Synology Audio Station, Subsonic / Navidrome, Jellyfin / Emby et Spotify")
            else tr("Synology Audio Station, Subsonic / Navidrome et Jellyfin / Emby")

fun AppModel.onboardingPages() = listOf(
    GuidePage(GuideSymbol.Speaker, tr("Bienvenue dans ClassicPod"), listOf(
        tr("Votre musique, à la molette, dans une seule interface."),
        "$services.",
        tr("Tournez la molette ou glissez au doigt pour continuer."),
    )),
    GuidePage(GuideSymbol.Wheel, tr("La molette"), listOf(
        tr("Tourner : se déplacer dans les listes."),
        tr("Bouton central : choisir · maintenu : actions."),
        tr("MENU : revenir · maintenu : menu principal."),
        tr("◀◀ ▶▶ : titre précédent, suivant · ▶❚❚ : lecture, pause."),
        tr("Au doigt aussi : glisser une liste, toucher une ligne."),
    )),
    GuidePage(GuideSymbol.Add, tr("Ajoutez vos sources"), listOf(
        tr("Réglages → Connexions → + Ajouter une connexion."),
        tr("Choisissez le service, puis l'adresse et le compte."),
        tr("Plusieurs connexions possibles, même du même type."),
        tr("Chacune apparaît dans le menu principal."),
    )),
    GuidePage(GuideSymbol.Music, tr("Écoutez"), listOf(
        tr("Artistes, Albums (carrousel), Morceaux, Playlists, Rechercher."),
        tr("Bouton central maintenu : favoris, garder sur le téléphone…"),
        tr("« En cours » : le centre choisit ce que règle la molette"),
        tr("(position, volume, aléatoire, répétition)."),
    )),
    GuidePage(GuideSymbol.Check, tr("C'est prêt"), listOf(
        tr("Favoris et « Sur le téléphone » (hors ligne) dans le menu principal."),
        tr("Toute l'aide : Réglages → Aide."),
        if (connections.isEmpty()) tr("Bouton central : ajouter votre première connexion.") else tr("Bouton central : c'est parti."),
    )),
)

// MARK: - Aide (Réglages → Aide)

fun AppModel.helpScreen() = Screen(tr("Aide"), build = {
    helpTopics().map { (title, subtitle, pages) ->
        MenuItem(title, subtitle, chevron = true, action = { push(guideScreen(title, pages, tr("Retour")) { pop() }) })
    } + MenuItem(tr("Revoir la première utilisation"), chevron = true, action = { push(onboardingScreen()) }) + supportItems()
})

private fun spotifyHelp(): List<Triple<String, String, List<GuidePage>>> = if (!SpotifyAuth.BUSINESS_ACCESS) emptyList() else listOf(
    Triple("Spotify", tr("compte Premium, app Spotify"), listOf(
        GuidePage(GuideSymbol.Radio, "Spotify", listOf(
            tr("La musique est jouée par l'app Spotify, pilotée par ClassicPod."),
            tr("Compte Premium et app Spotify installée."),
            tr("Si Spotify est fermée, elle s'ouvre : revenez ensuite dans ClassicPod."),
        )),
        GuidePage(GuideSymbol.Warning, tr("Bon à savoir"), listOf(
            tr("Playlists créées par Spotify (ÉDITO) : non lisibles par les autres apps ;"),
            tr("maintenir le centre → « Écouter sur Spotify »."),
            tr("Spotify ne peut pas être gardé sur le téléphone (contenu protégé)."),
        )),
    )),
)

private fun helpTopics(): List<Triple<String, String, List<GuidePage>>> = listOf(
    Triple(tr("La molette"), tr("tourner, boutons, appuis maintenus"), listOf(
        GuidePage(GuideSymbol.Wheel, tr("Tourner"), listOf(
            tr("Tourner le doigt sur l'anneau : un cran = une ligne."),
            tr("Sens horaire : vers le bas · inverse : vers le haut."),
            tr("Sensibilité : Réglages → Apparence."),
        )),
        GuidePage(GuideSymbol.Buttons, tr("Les boutons"), listOf(
            tr("Centre : choisir · maintenu : actions de la ligne."),
            tr("MENU : écran précédent · maintenu : menu principal."),
            tr("◀◀ ▶▶ : titre précédent, suivant."),
            tr("▶❚❚ : lecture, pause · maintenu : ouvre « En cours »."),
            tr("Bouton Retour du téléphone : comme MENU."),
        )),
        GuidePage(GuideSymbol.Hand, tr("Au doigt"), listOf(
            tr("Glisser une liste pour la faire défiler, toucher une ligne."),
            tr("Longues listes : index des lettres à droite."),
            tr("Barre du haut : ▶ ouvre « En cours »."),
        )),
    )),
    Triple(tr("Menus et navigation"), tr("menu principal, listes, carrousel"), listOf(
        GuidePage(GuideSymbol.List, tr("Le menu principal"), listOf(
            tr("Favoris, Sur le téléphone, vos connexions, En cours,"),
            tr("Lecture aléatoire, Réglages."),
            tr("« En cours » maintenu : vide la liste de lecture."),
        )),
        GuidePage(GuideSymbol.Stack, tr("Dans une connexion"), listOf(
            tr("Artistes, Albums, Morceaux, Genres, Playlists, Rechercher."),
            tr("Albums et artistes en carrousel : la molette fait défiler les pochettes."),
            tr("Playlist : « ⇅ Ordre » change l'ordre (gardé pour cette playlist)."),
        )),
    )),
    Triple(tr("Connexions"), tr("ajouter, serveurs, ordre"), listOf(
        GuidePage(GuideSymbol.Add, tr("Ajouter une connexion"), listOf(
            tr("Réglages → Connexions → + Ajouter une connexion."),
            tr("Choisissez le service, donnez un nom, l'adresse et le compte."),
            tr("La connexion est vérifiée avant d'être enregistrée."),
            tr("Les mots de passe et jetons restent chiffrés sur le téléphone."),
        )),
        GuidePage(GuideSymbol.Server, tr("Serveurs"), listOf(
            tr("Synology Audio Station : adresse du NAS, compte DSM ;"),
            tr("double authentification : code demandé une fois, téléphone reconnu."),
            tr("Subsonic / OpenSubsonic (Navidrome…) et Jellyfin / Emby :"),
            tr("adresse du serveur, identifiant et mot de passe."),
            tr("http:// seulement sur le réseau local."),
        )),
        GuidePage(GuideSymbol.Sliders, tr("Gérer les connexions"), listOf(
            tr("Réglages → Connexions → une connexion : nom, adresse, compte,"),
            tr("diagnostic, déconnexion, suppression."),
            tr("Ordre de l'accueil : appui central puis molette, ou glisser au doigt."),
        )),
    )),
) + spotifyHelp() + listOf(
    Triple(tr("En cours"), tr("molette, gestes, aléatoire, répétition"), listOf(
        GuidePage(GuideSymbol.Play, tr("L'écran « En cours »"), listOf(
            tr("Bouton central : choisit ce que règle la molette :"),
            tr("position dans le titre, volume, aléatoire, répétition."),
            tr("Toucher la pochette : lecture, pause."),
            tr("Glisser la pochette : titre suivant ou précédent."),
        )),
        GuidePage(GuideSymbol.More, tr("Actions"), listOf(
            tr("Centre maintenu : actions du titre en cours (note, garder sur le téléphone…)."),
            tr("◀◀ après 3 s : retour au début du titre."),
            tr("Répétition : non, tout, titre."),
        )),
    )),
    Triple(tr("Favoris et actions"), tr("centre maintenu sur une ligne"), listOf(
        GuidePage(GuideSymbol.Star, tr("Centre maintenu"), listOf(
            tr("Sur un album ou une playlist : lire, ★ favoris, garder sur le téléphone."),
            tr("Sur un titre : lire maintenant, note, garder sur le téléphone."),
            tr("Les favoris apparaissent en tête du menu principal."),
        )),
    )),
    Triple(tr("Sur le téléphone"), tr("écoute hors ligne"), listOf(
        GuidePage(GuideSymbol.Download, tr("Garder sur le téléphone"), listOf(
            tr("Centre maintenu sur un titre, un album ou une playlist →"),
            tr("« Garder sur le téléphone » : lecture sans réseau."),
            tr("Icône téléphone : gardé · ★ : favori · ⬇︎ : en attente."),
        )),
        GuidePage(GuideSymbol.Drive, tr("Téléchargements"), listOf(
            tr("Menu principal → Sur le téléphone : albums, playlists, morceaux, espace."),
            tr("Qualité et 4G / 5G : Réglages → Qualité."),
            tr("Sans Wi-Fi, les téléchargements attendent (sauf 4G / 5G autorisée)."),
        )),
    )),
    Triple(tr("Réglages"), tr("qualité, apparence, vibrations"), listOf(
        GuidePage(GuideSymbol.Gear, tr("Réglages"), listOf(
            tr("Qualité : lecture en Wi-Fi, en 4G / 5G, titres gardés."),
            tr("Apparence : style, couleurs, taille du texte, carrousel,"),
            tr("mode immersif, sensibilité de la molette, vibrations."),
            tr("Les choix de couleur se prévisualisent en tournant la molette."),
        )),
    )),
    Triple(tr("En cas de problème"), tr("connexion, réseau, lecture"), listOf(
        GuidePage(GuideSymbol.Stethoscope, tr("Diagnostic"), listOf(
            tr("⚠ dans le menu principal : service injoignable ou connexion requise."),
            tr("Réglages → Connexions → une connexion → Diagnostic."),
            tr("Sans réseau : les listes déjà vues et « Sur le téléphone » restent disponibles."),
            tr("Titre indisponible : appui central pour réessayer."),
        )),
    )),
)

// MARK: - Assistance (le diagnostic joint ne contient ni adresse de serveur, ni identifiant, ni mot de passe)

const val ISSUES_URL = "https://github.com/sadjo/classicpod/issues/new/choose"

/** Adresse d'assistance (vide : seuls les tickets GitHub sont proposés). */
val supportEmail: String? get() = BuildConfig.SUPPORT_EMAIL.trim().takeIf { "@" in it }

fun AppModel.supportItems(): List<MenuItem> {
    val items = mutableListOf<MenuItem>()
    if (supportEmail != null) {
        items += MenuItem(tr("Contacter l'assistance"), tr("e-mail"), chevron = true, action = { mail(tr("Assistance"), tr("Votre question :"), false) })
        items += MenuItem(tr("Signaler un bug"), tr("e-mail avec un diagnostic (sans identifiant)"), chevron = true, action = {
            mail(tr("Bug"), tr("Ce qui s'est passé :\n\n\nCe que vous attendiez :\n\n\nÉtapes pour le reproduire :\n1. \n2. \n"), true)
        })
        items += MenuItem(tr("Proposer une évolution"), tr("e-mail"), chevron = true,
            action = { mail(tr("Évolution"), tr("Votre idée :\n\n\nÀ quoi elle vous servirait :\n"), false) })
    }
    items += MenuItem(if (supportEmail == null) tr("Signaler un bug ou une idée") else tr("Tickets GitHub"),
        tr("github.com · compte GitHub requis · public"), chevron = true, action = {
            copy(diagnosticText())
            openURL(ISSUES_URL)
            show(tr("Diagnostic copié : collez-le dans le ticket"))
        })
    return items
}

fun AppModel.copy(text: String) {
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("ClassicPod", text))
}

/** Ouvre l'app de messagerie avec un message prérempli ; sans app de messagerie, l'adresse est copiée. */
fun AppModel.mail(subject: String, intro: String, diagnostic: Boolean) {
    val to = supportEmail ?: return
    var body = intro + "\n\n"
    if (diagnostic) body += tr("— Diagnostic (vous pouvez le relire et le modifier) —") + "\n" + diagnosticText()
    val i = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")).apply {
        putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
        putExtra(Intent.EXTRA_SUBJECT, "ClassicPod v$appVersion — $subject")
        putExtra(Intent.EXTRA_TEXT, body)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    if (runCatching { context.startActivity(i) }.isFailure) { copy(to); show(tr("Pas d'app de messagerie : adresse {0} copiée", to)) }
}

/** Diagnostic : versions, appareil, types de connexions et leur état, dernières erreurs (adresses masquées). */
fun AppModel.diagnosticText(): String {
    val lines = mutableListOf(
        tr("ClassicPod {0} ({1}), édition Google Play", appVersion, BuildConfig.VERSION_CODE),
        "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}), ${Build.MANUFACTURER} ${Build.MODEL}",
        tr("Réseau : {0}", if (network.online) (if (network.onCellular) "4G / 5G" else "Wi-Fi") else tr("aucun")),
        tr("Connexions : {0}", if (connections.isEmpty()) tr("aucune") else connections.joinToString(", ") { c ->
            val state = when (c.health) {
                Health.Ok -> tr("ok"); Health.Slow -> tr("lente"); is Health.Unreachable -> tr("injoignable"); Health.Login -> tr("connexion requise")
                Health.Unknown -> if (c.connected) tr("non vérifiée") else tr("non connectée")
            }
            "${c.kind.label} ($state)"
        }),
        tr("Sur le téléphone : {0} titre(s), {1} en attente", offline.index.keptTracks.size, offline.pendingCount),
    )
    val errors = connections.flatMap { c -> c.errors.map { c.kind.label to it } }.sortedByDescending { it.second.date }.take(5)
    if (errors.isNotEmpty()) {
        val f = SimpleDateFormat("dd/MM HH:mm", Locale.FRENCH)
        lines += tr("Dernières erreurs :")
        lines += errors.map { (kind, e) -> "• ${f.format(Date(e.date))} $kind — ${e.context} : ${scrub(e.message)}" }
    }
    return lines.joinToString("\n")
}

/** Masque les adresses (URL, IP, e-mails) d'un message d'erreur. */
fun scrub(s: String): String {
    var t = s
    for (p in listOf("""[a-zA-Z][a-zA-Z0-9+.-]*://[^\s)»"]+""", """\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b""", """[^\s@]+@[^\s@]+\.[a-z]{2,}""",
                     """\b[a-z0-9-]+(\.[a-z0-9-]+)+\.(fr|com|net|org|me|io|de|eu|lan|local)\b""")) {
        t = Regex(p, RegexOption.IGNORE_CASE).replace(t, "[adresse]")
    }
    return t
}
