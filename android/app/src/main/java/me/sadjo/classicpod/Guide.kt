package me.sadjo.classicpod

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import me.sadjo.classicpod.core.SpotifyAuth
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
fun AppModel.guideScreen(title: String, pages: List<GuidePage>, finishLabel: String = "Terminer", onFinish: () -> Unit): Screen {
    val s = Screen(title, Screen.Kind.guide)
    s.guide = pages
    s.items = pages.indices.map { i ->
        MenuItem(if (i == pages.size - 1) finishLabel else "Suivant", action = {
            if (i < pages.size - 1) { s.selection = i + 1; haptics.tick() } else onFinish()
        })
    }
    return s
}

// MARK: - Première utilisation

/** Affiché au premier lancement (et depuis Réglages → Aide). */
fun AppModel.onboardingScreen(): Screen {
    val s = guideScreen("Première utilisation", onboardingPages(), if (connections.isEmpty()) "Ajouter une connexion" else "C'est parti") {
        updateSettings { it.copy(guideSeen = true) }
        pop()
        if (connections.isEmpty()) sheet = SheetKind.AddConnection
    }
    s.onCancel = { updateSettings { it.copy(guideSeen = true) } }
    return s
}

private val services: String
    get() = "Synology Audio Station, Subsonic / Navidrome" + (if (SpotifyAuth.BUSINESS_ACCESS) ", Jellyfin / Emby et Spotify" else " et Jellyfin / Emby")

fun AppModel.onboardingPages() = listOf(
    GuidePage(GuideSymbol.Speaker, "Bienvenue dans ClassicPod", listOf(
        "Votre musique, à la molette, dans une seule interface.",
        "$services.",
        "Tournez la molette ou glissez au doigt pour continuer.",
    )),
    GuidePage(GuideSymbol.Wheel, "La molette", listOf(
        "Tourner : se déplacer dans les listes.",
        "Bouton central : choisir · maintenu : actions.",
        "MENU : revenir · maintenu : menu principal.",
        "◀◀ ▶▶ : titre précédent, suivant · ▶❚❚ : lecture, pause.",
        "Au doigt aussi : glisser une liste, toucher une ligne.",
    )),
    GuidePage(GuideSymbol.Add, "Ajoutez vos sources", listOf(
        "Réglages → Connexions → + Ajouter une connexion.",
        "Choisissez le service, puis l'adresse et le compte.",
        "Plusieurs connexions possibles, même du même type.",
        "Chacune apparaît dans le menu principal.",
    )),
    GuidePage(GuideSymbol.Music, "Écoutez", listOf(
        "Artistes, Albums (carrousel), Morceaux, Playlists, Rechercher.",
        "Bouton central maintenu : favoris, garder sur le téléphone…",
        "« En cours » : le centre choisit ce que règle la molette",
        "(position, volume, aléatoire, répétition).",
    )),
    GuidePage(GuideSymbol.Check, "C'est prêt", listOf(
        "Favoris et « Sur le téléphone » (hors ligne) dans le menu principal.",
        "Toute l'aide : Réglages → Aide.",
        if (connections.isEmpty()) "Bouton central : ajouter votre première connexion." else "Bouton central : c'est parti.",
    )),
)

// MARK: - Aide (Réglages → Aide)

fun AppModel.helpScreen() = Screen("Aide", build = {
    helpTopics().map { (title, subtitle, pages) ->
        MenuItem(title, subtitle, chevron = true, action = { push(guideScreen(title, pages, "Retour") { pop() }) })
    } + MenuItem("Revoir la première utilisation", chevron = true, action = { push(onboardingScreen()) }) + supportItems()
})

private fun spotifyHelp(): List<Triple<String, String, List<GuidePage>>> = if (!SpotifyAuth.BUSINESS_ACCESS) emptyList() else listOf(
    Triple("Spotify", "compte Premium, app Spotify", listOf(
        GuidePage(GuideSymbol.Radio, "Spotify", listOf(
            "La musique est jouée par l'app Spotify, pilotée par ClassicPod.",
            "Compte Premium et app Spotify installée.",
            "Si Spotify est fermée, elle s'ouvre : revenez ensuite dans ClassicPod.",
        )),
        GuidePage(GuideSymbol.Warning, "Bon à savoir", listOf(
            "Playlists créées par Spotify (ÉDITO) : non lisibles par les autres apps ;",
            "maintenir le centre → « Écouter sur Spotify ».",
            "Spotify ne peut pas être gardé sur le téléphone (contenu protégé).",
        )),
    )),
)

private fun helpTopics(): List<Triple<String, String, List<GuidePage>>> = listOf(
    Triple("La molette", "tourner, boutons, appuis maintenus", listOf(
        GuidePage(GuideSymbol.Wheel, "Tourner", listOf(
            "Tourner le doigt sur l'anneau : un cran = une ligne.",
            "Sens horaire : vers le bas · inverse : vers le haut.",
            "Sensibilité : Réglages → Apparence.",
        )),
        GuidePage(GuideSymbol.Buttons, "Les boutons", listOf(
            "Centre : choisir · maintenu : actions de la ligne.",
            "MENU : écran précédent · maintenu : menu principal.",
            "◀◀ ▶▶ : titre précédent, suivant.",
            "▶❚❚ : lecture, pause · maintenu : ouvre « En cours ».",
            "Bouton Retour du téléphone : comme MENU.",
        )),
        GuidePage(GuideSymbol.Hand, "Au doigt", listOf(
            "Glisser une liste pour la faire défiler, toucher une ligne.",
            "Longues listes : index des lettres à droite.",
            "Barre du haut : ▶ ouvre « En cours ».",
        )),
    )),
    Triple("Menus et navigation", "menu principal, listes, carrousel", listOf(
        GuidePage(GuideSymbol.List, "Le menu principal", listOf(
            "Favoris, Sur le téléphone, vos connexions, En cours,",
            "Lecture aléatoire, Réglages.",
            "« En cours » maintenu : vide la liste de lecture.",
        )),
        GuidePage(GuideSymbol.Stack, "Dans une connexion", listOf(
            "Artistes, Albums, Morceaux, Genres, Playlists, Rechercher.",
            "Albums et artistes en carrousel : la molette fait défiler les pochettes.",
            "Playlist : « ⇅ Ordre » change l'ordre (gardé pour cette playlist).",
        )),
    )),
    Triple("Connexions", "ajouter, serveurs, ordre", listOf(
        GuidePage(GuideSymbol.Add, "Ajouter une connexion", listOf(
            "Réglages → Connexions → + Ajouter une connexion.",
            "Choisissez le service, donnez un nom, l'adresse et le compte.",
            "La connexion est vérifiée avant d'être enregistrée.",
            "Les mots de passe et jetons restent chiffrés sur le téléphone.",
        )),
        GuidePage(GuideSymbol.Server, "Serveurs", listOf(
            "Synology Audio Station : adresse du NAS, compte DSM ;",
            "double authentification : code demandé une fois, téléphone reconnu.",
            "Subsonic / OpenSubsonic (Navidrome…) et Jellyfin / Emby :",
            "adresse du serveur, identifiant et mot de passe.",
            "http:// seulement sur le réseau local.",
        )),
        GuidePage(GuideSymbol.Sliders, "Gérer les connexions", listOf(
            "Réglages → Connexions → une connexion : nom, adresse, compte,",
            "diagnostic, déconnexion, suppression.",
            "Ordre de l'accueil : appui central puis molette, ou glisser au doigt.",
        )),
    )),
) + spotifyHelp() + listOf(
    Triple("En cours", "molette, gestes, aléatoire, répétition", listOf(
        GuidePage(GuideSymbol.Play, "L'écran « En cours »", listOf(
            "Bouton central : choisit ce que règle la molette :",
            "position dans le titre, volume, aléatoire, répétition.",
            "Toucher la pochette : lecture, pause.",
            "Glisser la pochette : titre suivant ou précédent.",
        )),
        GuidePage(GuideSymbol.More, "Actions", listOf(
            "Centre maintenu : actions du titre en cours (note, garder sur le téléphone…).",
            "◀◀ après 3 s : retour au début du titre.",
            "Répétition : non, tout, titre.",
        )),
    )),
    Triple("Favoris et actions", "centre maintenu sur une ligne", listOf(
        GuidePage(GuideSymbol.Star, "Centre maintenu", listOf(
            "Sur un album ou une playlist : lire, ★ favoris, garder sur le téléphone.",
            "Sur un titre : lire maintenant, note, garder sur le téléphone.",
            "Les favoris apparaissent en tête du menu principal.",
        )),
    )),
    Triple("Sur le téléphone", "écoute hors ligne", listOf(
        GuidePage(GuideSymbol.Download, "Garder sur le téléphone", listOf(
            "Centre maintenu sur un titre, un album ou une playlist →",
            "« Garder sur le téléphone » : lecture sans réseau.",
            "Icône téléphone : gardé · ★ : favori · ⬇︎ : en attente.",
        )),
        GuidePage(GuideSymbol.Drive, "Téléchargements", listOf(
            "Menu principal → Sur le téléphone : albums, playlists, morceaux, espace.",
            "Qualité et 4G / 5G : Réglages → Qualité.",
            "Sans Wi-Fi, les téléchargements attendent (sauf 4G / 5G autorisée).",
        )),
    )),
    Triple("Réglages", "qualité, apparence, vibrations", listOf(
        GuidePage(GuideSymbol.Gear, "Réglages", listOf(
            "Qualité : lecture en Wi-Fi, en 4G / 5G, titres gardés.",
            "Apparence : style, couleurs, taille du texte, carrousel,",
            "mode immersif, sensibilité de la molette, vibrations.",
            "Les choix de couleur se prévisualisent en tournant la molette.",
        )),
    )),
    Triple("En cas de problème", "connexion, réseau, lecture", listOf(
        GuidePage(GuideSymbol.Stethoscope, "Diagnostic", listOf(
            "⚠ dans le menu principal : service injoignable ou connexion requise.",
            "Réglages → Connexions → une connexion → Diagnostic.",
            "Sans réseau : les listes déjà vues et « Sur le téléphone » restent disponibles.",
            "Titre indisponible : appui central pour réessayer.",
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
        items += MenuItem("Contacter l'assistance", "e-mail", chevron = true, action = { mail("Assistance", "Votre question :", false) })
        items += MenuItem("Signaler un bug", "e-mail avec un diagnostic (sans identifiant)", chevron = true, action = {
            mail("Bug", "Ce qui s'est passé :\n\n\nCe que vous attendiez :\n\n\nÉtapes pour le reproduire :\n1. \n2. \n", true)
        })
        items += MenuItem("Proposer une évolution", "e-mail", chevron = true,
            action = { mail("Évolution", "Votre idée :\n\n\nÀ quoi elle vous servirait :\n", false) })
    }
    items += MenuItem(if (supportEmail == null) "Signaler un bug ou une idée" else "Tickets GitHub",
        "github.com · compte GitHub requis · public", chevron = true, action = {
            copy(diagnosticText())
            openURL(ISSUES_URL)
            show("Diagnostic copié : collez-le dans le ticket")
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
    if (diagnostic) body += "— Diagnostic (vous pouvez le relire et le modifier) —\n" + diagnosticText()
    val i = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")).apply {
        putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
        putExtra(Intent.EXTRA_SUBJECT, "ClassicPod v$appVersion — $subject")
        putExtra(Intent.EXTRA_TEXT, body)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    if (runCatching { context.startActivity(i) }.isFailure) { copy(to); show("Pas d'app de messagerie : adresse $to copiée") }
}

/** Diagnostic : versions, appareil, types de connexions et leur état, dernières erreurs (adresses masquées). */
fun AppModel.diagnosticText(): String {
    val lines = mutableListOf(
        "ClassicPod $appVersion (${BuildConfig.VERSION_CODE}), édition Google Play",
        "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}), ${Build.MANUFACTURER} ${Build.MODEL}",
        "Réseau : " + if (network.online) (if (network.onCellular) "4G / 5G" else "Wi-Fi") else "aucun",
        "Connexions : " + if (connections.isEmpty()) "aucune" else connections.joinToString(", ") { c ->
            val state = when (c.health) {
                Health.Ok -> "ok"; Health.Slow -> "lente"; is Health.Unreachable -> "injoignable"; Health.Login -> "connexion requise"
                Health.Unknown -> if (c.connected) "non vérifiée" else "non connectée"
            }
            "${c.kind.label} ($state)"
        },
        "Sur le téléphone : ${offline.index.keptTracks.size} titre(s), ${offline.pendingCount} en attente",
    )
    val errors = connections.flatMap { c -> c.errors.map { c.kind.label to it } }.sortedByDescending { it.second.date }.take(5)
    if (errors.isNotEmpty()) {
        val f = SimpleDateFormat("dd/MM HH:mm", Locale.FRENCH)
        lines += "Dernières erreurs :"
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
