package me.sadjo.classicpod

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.StreamSource
import me.sadjo.classicpod.core.send
import me.sadjo.classicpod.core.tr
import okhttp3.Request
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.coroutines.cancellation.CancellationException

// État des connexions, vérifié au lancement, au retour dans l'app, au retour du réseau et après une erreur ;
// écran de diagnostic (port de ios/Sources/ClassicPod/Health.swift).

sealed class Health {
    data object Unknown : Health()
    data object Ok : Health()
    data object Slow : Health()
    data class Unreachable(val message: String) : Health()
    data object Login : Health()

    /** Indicateur affiché à droite du nom de la connexion. */
    val symbol: String?
        get() = when (this) { Unknown -> null; Ok -> "✓"; Slow -> "⏳"; is Unreachable -> "⚠"; Login -> "🔒" }
}

/** Erreur gardée pour le diagnostic (20 dernières par connexion). */
class LoggedError(val date: Long, val context: String, val message: String)

private fun errorText(e: Throwable) = e.message ?: e.toString()

/** Opération limitée dans le temps (SourceError.Timeout au-delà). */
suspend fun <T> withLimit(ms: Long, op: suspend () -> T): T =
    try { withTimeout(ms) { op() } } catch (e: kotlinx.coroutines.TimeoutCancellationException) { throw SourceError.Timeout }

/** Vérification légère d'une connexion (8 s maximum) ; « lent » au-delà de 3 s. */
suspend fun AppModel.checkHealth(c: Connection) {
    if (c.kind == me.sadjo.classicpod.core.SourceKind.local) { c.health = Health.Ok; return }      // « Mes fichiers » : sur le téléphone
    if (!c.connected) { c.health = Health.Login; refreshAll(); return }
    if (!network.online) { c.health = Health.Unreachable(tr("pas de réseau")); refreshAll(); return }
    val start = System.currentTimeMillis()
    try {
        withLimit(8000) { withContext(Dispatchers.Default) { c.source.check() } }
        var ms = (System.currentTimeMillis() - start).toInt()
        if (ms > 3000) {
            // Première requête lente (démarrage de l'app, connexion à ouvrir) : mesure refaite une fois.
            val again = System.currentTimeMillis()
            withLimit(8000) { withContext(Dispatchers.Default) { c.source.check() } }
            ms = (System.currentTimeMillis() - again).toInt()
        }
        c.responseMs = ms
        c.health = if (ms > 3000) Health.Slow else Health.Ok
    } catch (e: CancellationException) {
        throw e
    } catch (e: SourceError.NeedsLogin) {
        sessionLost(c); c.health = Health.Login
    } catch (e: Exception) {
        c.responseMs = null
        c.health = Health.Unreachable(errorText(e))
        logError(c, tr("Vérification"), e)
    }
    c.lastCheck = System.currentTimeMillis()
    refreshAll()
}

fun AppModel.checkAll() { for (c in connections.toList()) scope.launch { checkHealth(c) } }
fun AppModel.refreshAll() { stack.forEach { it.refresh() } }

fun AppModel.logError(c: Connection, context: String, e: Throwable) {
    c.errors.add(0, LoggedError(System.currentTimeMillis(), context, errorText(e)))
    while (c.errors.size > 20) c.errors.removeAt(c.errors.size - 1)
}

/** Erreur dans un écran : journal + état de la connexion (réseau → injoignable). */
fun AppModel.noteFailure(c: Connection, context: String, e: Throwable) {
    logError(c, context, e)
    if (e is SourceError && e.isNetwork) c.health = Health.Unreachable(errorText(e))
}

/** Ligne d'avertissement en tête d'une liste gardée (service injoignable). */
fun AppModel.staleBanner(c: Connection, s: Screen) = MenuItem(
    tr("⚠ {0} injoignable", c.name), tr("dernière version connue · appui court : réessayer"), banner = true, action = { reload(s) })

/** Sous-titre d'une connexion en difficulté (accueil). */
fun AppModel.healthLine(c: Connection): String? = when (val h = c.health) {
    is Health.Unreachable -> tr("injoignable") + if (h.message.isEmpty()) "" else " · ${h.message}"
    Health.Slow -> tr("lent · {0}", c.responseMs?.let { "$it ms" } ?: "")
    else -> null
}

/** Choix sur une connexion en difficulté (accueil). */
fun AppModel.connectionProblemScreen(c: Connection) = Screen(c.name, build = {
    val items = mutableListOf<MenuItem>()
    when (val h = c.health) {
        is Health.Unreachable -> items += MenuItem(tr("⚠ Injoignable"), h.message)
        Health.Slow -> items += MenuItem(tr("⏳ Lent"), tr("réponse en {0}", c.responseMs?.let { "$it ms" } ?: "?"))
        else -> {}
    }
    items += MenuItem(tr("Ouvrir quand même"), tr("listes déjà vues si le service ne répond pas"), chevron = true,
        action = { popKeeping(); push(sourceScreen(c)) })
    items += MenuItem(tr("Réessayer"), action = {
        show(tr("Vérification de « {0} »…", c.name))
        scope.launch {
            checkHealth(c)
            if (c.health == Health.Ok || c.health == Health.Slow) { popKeeping(); push(sourceScreen(c)) }
            else show(tr("« {0} » ne répond toujours pas", c.name))
        }
    })
    items += MenuItem(tr("Diagnostic"), chevron = true, action = { push(diagnosticScreen(c)) })
    if (c.config.url.isNotEmpty()) {
        items += MenuItem(tr("Modifier l'adresse"), detail = shortURL(c.config.url), action = { sheet = SheetKind.Address(c.id) })
    }
    items
})

// MARK: - Diagnostic

/** Réponse, identifiants, essai de lecture d'un titre, dernières erreurs. */
fun AppModel.diagnosticScreen(c: Connection): Screen {
    val s = Screen(tr("Diagnostic"), loader = {
        val items = mutableListOf(MenuItem(tr("Réseau du téléphone"),
            detail = if (network.online) (if (network.onCellular) "4G / 5G" else "Wi-Fi") else tr("aucun")))
        // 1. Réponse et identifiants.
        val start = System.currentTimeMillis()
        var reachable = false
        try {
            withLimit(10_000) { withContext(Dispatchers.Default) { c.source.check() } }
            val ms = (System.currentTimeMillis() - start).toInt()
            c.responseMs = ms; c.health = if (ms > 3000) Health.Slow else Health.Ok; reachable = true
            items += MenuItem(tr("Réponse du service"), detail = "$ms ms" + if (ms > 3000) " ⏳" else " ✓")
            items += MenuItem(tr("Identifiants"), detail = tr("acceptés ✓"))
        } catch (e: CancellationException) {
            throw e
        } catch (e: SourceError.NeedsLogin) {
            items += MenuItem(tr("Réponse du service"), detail = "✓")
            items += MenuItem(tr("Identifiants"), tr("appui court : se reconnecter"), tr("refusés 🔒"), action = { sheet = SheetKind.Login(c.id) })
        } catch (e: Exception) {
            items += MenuItem(tr("Réponse du service"), errorText(e), "⚠")
            logError(c, tr("Diagnostic"), e)
        }
        c.lastCheck = System.currentTimeMillis()
        // 2. Essai de lecture : premier titre du premier album.
        if (reachable) items += streamTest(c)
        // 3. Dernières erreurs.
        val f = SimpleDateFormat("dd/MM HH:mm:ss", Locale.FRENCH)
        items += MenuItem(tr("Dernières erreurs"), detail = "${c.errors.size}")
        items += c.errors.map { MenuItem(it.message, f.format(Date(it.date)) + " · " + it.context) }
        items
    })
    s.sourceID = c.id
    return s
}

private suspend fun AppModel.streamTest(c: Connection): List<MenuItem> = try {
    withContext(Dispatchers.Default) {
        val album = c.source.albums(null, null).firstOrNull()
        val track = album?.let { c.source.tracks(it).firstOrNull() }
        if (track == null) return@withContext listOf(MenuItem(tr("Essai de lecture"), detail = tr("aucun titre")))
        val q = if (network.onCellular) settings.cellularQuality else settings.wifiQuality
        when (val src = c.source.stream(track, q)) {
            is StreamSource.Content -> listOf(MenuItem(tr("Essai de lecture"), track.displayTitle, tr("dossier lié ✓")))
            is StreamSource.File -> listOf(MenuItem(tr("Essai de lecture"), track.displayTitle,
                if (File(src.path).exists()) tr("fichier ✓") else tr("fichier absent ⚠")))
            is StreamSource.Remote -> {
                // Spotify : la lecture se fait dans l'app Spotify ; on liste les appareils qu'elle peut piloter.
                val sp = c.source as? SpotifySource ?: return@withContext emptyList()
                val devices = sp.devices()
                if (devices.isEmpty()) listOf(MenuItem(tr("Appareils Spotify"), tr("aucun : ouvrez l'app Spotify sur le téléphone"), "⚠"))
                else listOf(MenuItem(tr("Appareils Spotify"), detail = "${devices.size} ✓")) +
                    devices.map { MenuItem(it.name, it.type, if (it.active) tr("actif") else null) }
            }
            is StreamSource.Http -> {
                val b = Request.Builder().url(src.url).header("Range", "bytes=0-1")
                src.headers.forEach { (k, v) -> b.header(k, v) }
                val start = System.currentTimeMillis()
                val r = Http.client.send(b.build())
                val ms = System.currentTimeMillis() - start
                val type = r.header("Content-Type") ?: "?"
                val size = r.header("Content-Range")?.substringAfterLast('/')?.toDoubleOrNull()
                val ok = r.code in 200..299 && (type.startsWith("audio") || "octet" in type || "mpeg" in type)
                listOf(
                    MenuItem(tr("Essai de lecture"), track.displayTitle, "HTTP ${r.code} · $ms ms" + if (ok) " ✓" else " ⚠"),
                    MenuItem(tr("Fichier reçu"), type, size?.let { tr("{0} Mo", String.format(Locale.FRENCH, "%.1f", it / 1048576)) } ?: tr("taille inconnue")),
                )
            }
        }
    }
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    logError(c, tr("Essai de lecture"), e)
    listOf(MenuItem(tr("Essai de lecture"), errorText(e), "⚠"))
}
