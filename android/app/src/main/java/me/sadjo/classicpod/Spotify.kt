package me.sadjo.classicpod

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.util.Base64
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.SourceConfig
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.SpotifyAPI
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.SpotifyLog
import me.sadjo.classicpod.core.SpotifyNoActiveDevice
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.str
import me.sadjo.classicpod.core.tr
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException

// Spotify : connexion (OAuth PKCE dans le navigateur), règles de la marque et lecture confiée à l'app Spotify, pilotée
// par l'API web (Spotify Connect). Port de SpotifyLogin.swift, SpotifyBrand.swift et RemotePlayback.swift ; sur Android,
// l'app Spotify est ouverte par un lien « spotify:track:… » quand elle doit se réveiller (pas de kit App Remote).

const val SPOTIFY_PACKAGE = "com.spotify.music"

/** Règles de Spotify pour les apps partenaires : logo officiel, lien « Écouter sur Spotify », pochettes intactes. */
object SpotifyBrand {
    const val PLAY_STORE = "https://play.google.com/store/apps/details?id=$SPOTIFY_PACKAGE"
    fun url(type: String, id: String) = "https://open.spotify.com/$type/$id"
    /** Coins des pochettes Spotify. */
    const val ARTWORK_CORNER = 4f
}

fun AppModel.spotifyInstalled(): Boolean =
    runCatching { context.packageManager.getPackageInfo(SPOTIFY_PACKAGE, 0); true }.getOrElse { it !is PackageManager.NameNotFoundException && false }

/** Lien vers Spotify pour un contenu Spotify (titre, album, artiste, playlist). */
fun AppModel.spotifyLinkItem(type: String, raw: String): MenuItem =
    if (spotifyInstalled()) MenuItem(tr("Écouter sur Spotify"), tr("ouvre l'app Spotify"), icon = MenuIcon.Source(SourceKind.spotify),
        action = { pop(); openURL(SpotifyBrand.url(type, raw)) })
    else MenuItem(tr("Obtenir Spotify gratuitement"), "Google Play", icon = MenuIcon.Source(SourceKind.spotify),
        action = { pop(); openURL(SpotifyBrand.PLAY_STORE) })

/** Connexion de la ligne ou de l'écran : Spotify ? */
fun AppModel.isSpotify(sourceID: String?): Boolean = connection(sourceID)?.kind == SourceKind.spotify

// MARK: - Connexion (OAuth avec PKCE : aucun secret dans l'app)

class PendingSpotify(val clientID: String, val verifier: String, val state: String, val connectionID: String?)

private fun base64URL(b: ByteArray) = Base64.encodeToString(b, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

/** Ouvre la page de connexion de Spotify ; la suite arrive par handleSpotifyCallback (classicpod://spotify?code=…). */
fun AppModel.startSpotifyLogin(clientID: String, connectionID: String?) {
    val verifier = base64URL(ByteArray(48).also { SecureRandom().nextBytes(it) })
    val challenge = base64URL(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
    val state = UUID.randomUUID().toString()
    pendingSpotify = PendingSpotify(clientID, verifier, state, connectionID)
    openURL(SpotifyAuth.authorizeURL(clientID, challenge, state))
}

/** Retour de la page de Spotify : code échangé contre les jetons, compte vérifié, connexion créée ou rouverte. */
suspend fun AppModel.handleSpotifyCallback(uri: Uri) {
    val p = pendingSpotify ?: return
    pendingSpotify = null
    uri.getQueryParameter("error")?.let { throw SourceError.Message(if (it == "access_denied") tr("Accès refusé sur Spotify.") else tr("Spotify : {0}", it)) }
    val code = uri.getQueryParameter("code")
    if (uri.getQueryParameter("state") != p.state || code == null) throw SourceError.Message(tr("Réponse de Spotify invalide."))
    val refresh = SpotifyAuth.exchange(code, p.verifier, p.clientID)
    // Nom du compte (vérifie aussi que l'API répond avec ce jeton).
    val me = SpotifyAPI(SpotifyAuth(p.clientID, refresh)).request("me")
    val name = me.str("display_name").ifEmpty { me.str("id") }.ifEmpty { "Spotify" }
    // Lecture pilotée : Spotify Premium exigé (sinon Spotify impose l'aléatoire et interdit la plupart des commandes).
    if (me.str("product").let { it.isNotEmpty() && it != "premium" }) {
        throw SourceError.Message(tr("ClassicPod demande un compte Spotify Premium. Spotify Premium permet de lire n'importe quel titre, sans publicité : essai gratuit sur spotify.com/premium."))
    }
    val c = connection(p.connectionID)
    if (c != null) {
        secrets[c.secretKey("token")] = refresh
        c.config = c.config.copy(clientID = p.clientID, account = name)
        c.rebuild()
        saveConnections()
        loginDone(c)
    } else {
        val cfg = SourceConfig(kind = SourceKind.spotify, name = "Spotify", account = name, clientID = p.clientID)
        secrets["${cfg.id}.token"] = refresh
        addConnection(Connection(cfg, this))
    }
}

// MARK: - Lecture confiée à l'app Spotify

/** L'app Spotify est en cours d'ouverture : étape normale, pas une erreur. */
private class SpotifyWaking : Exception()

/**
 * Démarre (ou prépare) la lecture du titre courant dans l'app Spotify : ClassicPod envoie par l'API web une fenêtre
 * de la file (jusqu'à 100 titres Spotify consécutifs) à ce téléphone ; l'app Spotify les enchaîne seule.
 */
internal fun Player.startRemote(r: SpotifySource, start: Boolean, position: Double) {
    val song = current ?: return
    SpotifyLog.write("lecture de ${song.id.raw} (départ=$start, position=$position)")
    stopLocal()                         // le son vient de l'app Spotify
    remote = r
    val window = mutableListOf<String>()
    var i = index
    while (i < queue.size && window.size < 100 && queue[i].id.source == song.id.source) { window += "spotify:track:" + queue[i].id.raw; i++ }
    remoteURIs = window; remoteBase = index; remoteLast = null
    time = position; duration = song.duration.toDouble(); errorMessage = null; notice = null
    scope.launch {
        coverURL = runCatching { coverFor(song) }.getOrNull()
        if (!start) { isPlaying = false; return@launch }
        try {
            remotePlay(r, window, (position * 1000).toInt())
            isPlaying = true
            ensureRemoteStarted(r)
            runCatching { r.setShuffle(false) }        // l'ordre (aléatoire compris) est celui de ClassicPod
            remoteRepeat()
            save()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SpotifyWaking) {
            notice = tr("Ouverture de Spotify… revenez ensuite dans ClassicPod")
            buffering = true
        } catch (e: Exception) {
            failed(e.message ?: e.toString())
        }
    }
    startRemotePolling()
}

/** Lecture sur ce téléphone : il n'apparaît dans Spotify Connect que si l'app Spotify tourne (sinon on la réveille une fois). */
private suspend fun Player.remotePlay(r: SpotifySource, uris: List<String>, positionMs: Int) {
    var phone = smartphone(r)
    if (phone == null && spotifyWoken) {
        repeat(6) { if (phone == null) { delay(1000); phone = runCatching { smartphone(r) }.getOrNull() } }
    }
    val p = phone ?: run {
        if (!spotifyWoken) wakeSpotify(uris)
        throw SourceError.Message(tr("Spotify ne répond pas sur ce téléphone : ouvrez l'app Spotify, puis appuyez au centre"))
    }
    r.play(uris, 0, positionMs, p.id)
}

private suspend fun smartphone(r: SpotifySource): SpotifySource.Device? {
    val devices = r.devices()
    SpotifyLog.write("appareils : " + devices.joinToString(", ") { "${it.name} [${it.type}] actif=${it.active}" })
    return devices.firstOrNull { it.type == "Smartphone" }
}

/** Réveil de l'app Spotify : elle s'ouvre sur le premier titre (une fois par lecture demandée). */
private fun Player.wakeSpotify(uris: List<String>) {
    spotifyWoken = true
    remoteRetryOnReturn = true
    val first = uris.firstOrNull()
    val i = Intent(Intent.ACTION_VIEW, Uri.parse(first ?: "spotify:")).setPackage(SPOTIFY_PACKAGE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    if (first == null || runCatching { context.startActivity(i) }.isFailure) {
        remoteRetryOnReturn = false
        throw SourceError.Message(tr("installez l'app Spotify sur le téléphone : c'est elle qui joue la musique"))
    }
    throw SpotifyWaking()
}

/** Spotify a accepté la commande mais ne joue pas : bascule vers le téléphone, puis réveil de l'app Spotify. */
private suspend fun Player.ensureRemoteStarted(r: SpotifySource) {
    repeat(3) {
        delay(1500)
        val st = runCatching { r.playbackState() }.getOrNull()
        if (st != null && st.playing) { remoteDevice = st.deviceName; spotifyWoken = false; return }
    }
    val d = runCatching { r.devices() }.getOrDefault(emptyList()).firstOrNull { it.type == "Smartphone" }
    if (d != null) {
        runCatching { r.transfer(d.id) }
        delay(2000)
        val st = runCatching { r.playbackState() }.getOrNull()
        if (st != null && st.playing) { remoteDevice = st.deviceName; spotifyWoken = false; return }
    }
    isPlaying = false
    if (!spotifyWoken) wakeSpotify(remoteURIs)
    throw SourceError.Message(tr("Spotify ne démarre pas sur ce téléphone : ouvrez l'app Spotify, puis appuyez au centre"))
}

/**
 * Retour dans ClassicPod après l'ouverture de l'app Spotify. Si Spotify joue déjà le titre demandé, on le laisse
 * continuer (ClassicPod le suit, la suite de la file sera envoyée à la fin du titre) ; sinon la lecture est relancée.
 */
fun Player.resumeAfterSpotify() {
    if (!remoteRetryOnReturn || current == null) return
    remoteRetryOnReturn = false
    scope.launch {
        delay(800)                         // laisse l'app Spotify s'annoncer à Spotify Connect
        val r = remote
        val first = remoteURIs.firstOrNull()
        if (r != null && first != null) {
            repeat(4) {
                val st = runCatching { r.playbackState() }.getOrNull()
                if (st != null && st.playing && st.trackURI == first) {
                    SpotifyLog.write("retour : Spotify joue déjà $first, lecture continuée")
                    remoteURIs = listOf(first); remoteLast = null; spotifyWoken = false
                    errorMessage = null; notice = null; remoteDevice = st.deviceName
                    time = st.progress; anchor(st.progress)
                    if (st.duration > 0) duration = st.duration
                    isPlaying = true; audible = true; buffering = false
                    remoteRepeat()
                    startRemotePolling()
                    return@launch
                }
                delay(700)
            }
        }
        load(start = true, at = time)
    }
}

/** Relit l'état de l'app Spotify chaque seconde (position, lecture, titre en cours), app au premier plan. */
internal fun Player.startRemotePolling() {
    remotePoll?.cancel()
    remotePoll = scope.launch {
        while (isActive) {
            delay(1000)
            val r = remote ?: return@launch
            if (!ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) continue
            val st = runCatching { r.playbackState() }.getOrNull() ?: continue
            remoteDevice = st.deviceName
            applyRemoteState(st.trackURI ?: "", (st.progress * 1000).toInt(), (st.duration * 1000).toInt(), !st.playing)
        }
    }
}

/** Arrête le pilotage (titre suivant d'une autre connexion, liste vidée). */
internal fun Player.stopRemote(pause: Boolean) {
    remotePoll?.cancel(); remotePoll = null
    remoteDevice = null
    val r = remote
    if (pause && r != null) scope.launch { runCatching { r.pause() } }
    remote = null
}

internal fun Player.remoteToggle() {
    val r = remote ?: return
    val play = !isPlaying
    isPlaying = play
    scope.launch {
        try { if (play) r.resume() else r.pause() }
        catch (e: CancellationException) { throw e }
        catch (e: SpotifyNoActiveDevice) { load(start = true, at = time) }
        catch (e: Exception) { failed(e.message ?: e.toString()) }
    }
}

/** true si le titre suivant est dans la fenêtre de Spotify (géré par Spotify). */
internal fun Player.remoteNext(): Boolean {
    val r = remote ?: return false
    if (index + 1 >= remoteBase + remoteURIs.size) return false
    index += 1; time = 0.0
    scope.launch { runCatching { r.next() }; current?.let { coverURL = runCatching { coverFor(it) }.getOrNull() } }
    return true
}

internal fun Player.remotePrevious(): Boolean {
    val r = remote ?: return false
    if (index - 1 < remoteBase) return false
    index -= 1; time = 0.0
    // Spotify revient au début du titre si plus de 3 s sont écoulées : on se place d'abord au début.
    scope.launch {
        runCatching { r.seek(0.0); r.previous() }
        current?.let { coverURL = runCatching { coverFor(it) }.getOrNull() }
    }
    return true
}

internal fun Player.remoteSeek(s: Double) {
    val r = remote ?: return
    scope.launch {
        runCatching { r.seek(s) }
        delay(800)
        if (scrubTarget != s) return@launch
        val t = minOf(s + if (isPlaying) 0.8 else 0.0, duration)
        time = t; anchor(t)
        scrubTarget = null
    }
}

internal fun Player.remoteRepeat() {
    val r = remote ?: return
    val m = when (repeatMode) { Player.RepeatMode.one -> "track"; Player.RepeatMode.all -> "context"; Player.RepeatMode.off -> "off" }
    scope.launch { runCatching { r.setRepeat(m) } }
}

/** État relu de l'app Spotify : position, lecture, titre en cours, fin de la fenêtre. */
private fun Player.applyRemoteState(uri: String, positionMs: Int, durationMs: Int, paused: Boolean) {
    if (remote == null) return
    val position = positionMs / 1000.0
    if (scrubTarget == null) { time = position; anchor(position) }
    if (durationMs > 0) duration = durationMs / 1000.0
    isPlaying = !paused; audible = !paused; buffering = false
    errorMessage = null; notice = null
    val last = remoteLast
    remoteLast = uri to !paused
    val lastIndex = remoteBase + remoteURIs.size - 1
    val more = lastIndex + 1 < queue.size || repeatMode == Player.RepeatMode.all
    // Fin du dernier titre de la fenêtre : Spotify s'arrête ou enchaîne sur ses suggestions ; ClassicPod reprend sa file.
    if (last != null && last.second && last.first == remoteURIs.lastOrNull() &&
        (uri != last.first || (paused && (positionMs < 1000 || (durationMs > 0 && positionMs >= durationMs - 1500))))) {
        val inWindow = uri in remoteURIs
        if (more && (!inWindow || paused)) {
            SpotifyLog.write("fin de la fenêtre (Spotify : $uri) : suite de la file de ClassicPod")
            index = lastIndex
            next(); return
        }
        if (!more && !inWindow) { scope.launch { runCatching { remote?.pause() } }; isPlaying = false; return }
    }
    val k = remoteURIs.indexOf(uri)
    if (k >= 0 && remoteBase + k != index) {
        index = remoteBase + k
        current?.let { t -> scope.launch { coverURL = runCatching { coverFor(t) }.getOrNull() } }
        save()
    }
}
