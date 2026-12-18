package me.sadjo.classicpod

import android.content.Context
import android.database.ContentObserver
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player as M3Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.StreamSource
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.tr
import java.io.File
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.roundToInt

/**
 * Lecteur : file de morceaux, lecture en arrière-plan (service Media3), notification et écran verrouillé, volume.
 * Port de ios/Sources/ClassicPod/Player.swift ; le pilotage de l'app Spotify est dans SpotifyRemote.kt.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class Player(internal val context: Context, internal val scope: CoroutineScope) {
    /** Réglage piloté par la molette sur « En cours » (appui central : réglage suivant). */
    enum class WheelMode { position, volume, shuffle, repeatMode }

    @Serializable
    enum class RepeatMode { off, all, one;
        val label: String get() = when (this) { off -> tr("Non"); all -> tr("Tout"); one -> tr("Titre") }
    }

    var queue by mutableStateOf<List<Track>>(emptyList()); private set
    var index by mutableStateOf(0); internal set
    var isPlaying by mutableStateOf(false); internal set
    var time by mutableStateOf(0.0); internal set
    var duration by mutableStateOf(0.0); internal set
    var coverURL by mutableStateOf<String?>(null); internal set
    var wheelMode by mutableStateOf(WheelMode.position)
    var shuffle by mutableStateOf(false); private set
    var repeatMode by mutableStateOf(RepeatMode.off); private set
    var errorMessage by mutableStateOf<String?>(null); internal set
    /** Étape en cours, sans erreur (ex. « Ouverture de Spotify… ») : affichée sobrement, sans « réessayer ». */
    var notice by mutableStateOf<String?>(null); internal set
    /** Délai avant le passage automatique au titre suivant (affiché sous le message). */
    var skipDelay by mutableStateOf(3); private set
    /** Le flux démarre ou se remplit (son pas encore audible). */
    var buffering by mutableStateOf(false); internal set
    /** Le son sort vraiment (le vinyle ne tourne que dans ce cas). */
    var audible by mutableStateOf(false); internal set
    /** Titre indisponible : passage au suivant dans 3 s, sauf si on demande de réessayer (bouton central). */
    var pendingSkip by mutableStateOf(false); private set
    /** Position visée par une recherche en cours (affichée à la place de celle du lecteur). */
    var scrubTarget by mutableStateOf<Double?>(null); internal set
    /** Volume du téléphone (musique), 0…1. */
    var volume by mutableStateOf(0f); private set

    /** File dans l'ordre d'origine (pour revenir de l'aléatoire). */
    private var original: List<Track> = emptyList()
    /** Dernière position lue et son heure : la barre en déduit une position continue entre deux lectures. */
    private var anchorTime = 0.0
    private var anchorAt = 0L

    val current: Track? get() = queue.getOrNull(index)

    /** Fournis par AppModel : flux du titre (selon la qualité et le réseau) et adresse de sa pochette. */
    var streamURL: suspend (Track) -> StreamSource = { throw SourceError.Unsupported }
    var coverFor: suspend (Track) -> String? = { null }
    /** Connexion Spotify d'un titre (lecture confiée à l'app Spotify), null pour les autres. */
    var remoteFor: (Track) -> SpotifySource? = { null }
    /** Nom de la connexion d'un titre (messages d'erreur). */
    var sourceName: (Track) -> String = { "" }
    /** Message bref à l'écran (toast de l'app). */
    var errorNote: ((String) -> Unit)? = null
    /** Réseau facturé à l'usage (choix de la qualité). */
    var onCellular: () -> Boolean = { false }

    // Pilotage de l'app Spotify (voir SpotifyRemote.kt).
    var remote by mutableStateOf<SpotifySource?>(null); internal set
    internal var remoteURIs: List<String> = emptyList()
    internal var remoteBase = 0
    internal var remotePoll: Job? = null
    internal var remoteRetryOnReturn = false
    internal var spotifyWoken = false
    var remoteDevice by mutableStateOf<String?>(null); internal set
    internal var remoteLast: Pair<String, Boolean>? = null

    private var skipJob: Job? = null
    private var startWatch: Job? = null
    private var loadJob: Job? = null
    private var scrubJob: Job? = null
    private var retriedInterruption = false
    /** Le titre chargé a déjà été audible (erreur ensuite = coupure, sinon titre illisible). */
    private var heard = false
    private var loaded = false

    private val audio = context.getSystemService(AudioManager::class.java)

    val exo: ExoPlayer = ExoPlayer.Builder(context)
        .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(context,
            OkHttpDataSource.Factory(Http.client).setUserAgent("ClassicPod/$appVersion (Android)"))))
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setWakeMode(C.WAKE_MODE_NETWORK)
        .build()

    /** Lecteur présenté au système (notification, écran verrouillé, casque) : suivant / précédent passent par la file. */
    val sessionPlayer: M3Player = object : ForwardingPlayer(exo) {
        private val extra = M3Player.Commands.Builder()
            .addAll(M3Player.COMMAND_SEEK_TO_NEXT, M3Player.COMMAND_SEEK_TO_PREVIOUS,
                    M3Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, M3Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                    M3Player.COMMAND_PLAY_PAUSE).build()
        override fun getAvailableCommands(): M3Player.Commands =
            super.getAvailableCommands().buildUpon().addAll(extra).build()
        override fun isCommandAvailable(command: Int) = extra.contains(command) || super.isCommandAvailable(command)
        override fun seekToNext() = next()
        override fun seekToNextMediaItem() = next()
        override fun seekToPrevious() = previous()
        override fun seekToPreviousMediaItem() = previous()
        override fun play() { if (!isPlaying) togglePlayPause() }
        override fun pause() { if (isPlaying) togglePlayPause() }
        override fun seekTo(positionMs: Long) = seek(positionMs / 1000.0)
    }

    init {
        exo.addListener(object : M3Player.Listener {
            override fun onEvents(player: M3Player, events: M3Player.Events) {
                if (remote != null) return
                val st = exo.playbackState
                isPlaying = exo.playWhenReady && st != M3Player.STATE_ENDED && st != M3Player.STATE_IDLE
                buffering = exo.playWhenReady && st == M3Player.STATE_BUFFERING
                audible = exo.isPlaying
                if (exo.isPlaying) { heard = true; startWatch?.cancel(); retriedInterruption = false }
                val d = exo.duration
                if (d != C.TIME_UNSET && d > 0) duration = d / 1000.0
            }
            override fun onPlaybackStateChanged(state: Int) {
                if (remote == null && state == M3Player.STATE_ENDED) next(auto = true)
            }
            override fun onPlayerError(error: PlaybackException) {
                if (remote != null) return
                val msg = (error.cause?.message ?: error.message ?: tr("fichier illisible")).take(160)
                if (heard) interrupted(msg) else failed(msg)
            }
        })
        // Position lue deux fois par seconde (et gardée toutes les 5 s).
        scope.launch {
            while (isActive) {
                delay(500)
                if (remote != null || !loaded) continue
                if (scrubTarget == null) {
                    time = exo.currentPosition / 1000.0
                    anchor(time)
                }
                if (kotlin.math.abs(time - savedTime) >= 5) save()
            }
        }
        // Volume du téléphone (boutons physiques compris).
        readVolume()
        context.contentResolver.registerContentObserver(Settings.System.CONTENT_URI, true,
            object : ContentObserver(Handler(Looper.getMainLooper())) { override fun onChange(selfChange: Boolean) = readVolume() })
    }

    private fun readVolume() {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max
    }

    /** Volume du téléphone, sans la bulle du système (comme sur l'iPhone). */
    fun changeVolume(v: Float) {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val nv = v.coerceIn(0f, 1f)
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, (nv * max).roundToInt(), 0)
        volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max.coerceAtLeast(1)
    }

    /** Position à afficher à un instant donné (interpolée pendant la lecture, toutes les images). */
    fun displayTime(nowMs: Long = SystemClock.elapsedRealtime()): Double {
        if (!isPlaying || scrubTarget != null || duration <= 0) return time
        val t = anchorTime + minOf((nowMs - anchorAt) / 1000.0, 1.5)
        return t.coerceIn(0.0, duration)
    }

    /** Recale l'interpolation de la position (barre d'avancement continue). */
    fun anchor(t: Double) { anchorTime = t; anchorAt = SystemClock.elapsedRealtime() }

    // MARK: - Commandes

    fun play(songs: List<Track>, at: Int = 0) {
        if (songs.isEmpty()) return
        original = songs
        queue = songs
        index = at.coerceIn(0, songs.size - 1)
        if (shuffle) applyShuffle()
        load(start = true)
    }

    fun togglePlayPause() {
        if (current == null) return
        if (remote != null) { remoteToggle(); return }
        // Reprise sans flux chargé (ex. après relance de l'app) : chargé à la position gardée.
        if (!loaded || exo.playbackState == M3Player.STATE_IDLE) { load(start = true, at = time); return }
        if (!exo.playWhenReady) { exo.play(); isPlaying = true; watchStart(index) }
        else { exo.pause(); isPlaying = false; save() }
    }

    fun next(auto: Boolean = false) {
        if (queue.isEmpty()) return
        if (auto && repeatMode == RepeatMode.one) { seek(0.0); exo.play(); isPlaying = true; return }
        if (!auto && remote != null && remoteNext()) return
        when {
            index + 1 < queue.size -> { index += 1; load(start = true) }
            repeatMode == RepeatMode.off -> {
                // Dernier titre, sans répétition : on ne revient pas au début (fin de lecture si le titre est terminé).
                if (auto) { exo.pause(); exo.seekTo(0); isPlaying = false; time = 0.0 }
            }
            else -> { index = 0; load(start = true) }
        }
    }

    /** Aléatoire : le morceau en cours reste en tête, la suite est mélangée ; désactivé, on reprend l'ordre d'origine. */
    fun changeShuffle(on: Boolean) {
        if (on == shuffle) return
        shuffle = on
        if (on) applyShuffle()
        else current?.let { cur -> val i = original.indexOf(cur); if (i >= 0) { queue = original; index = i } }
        if (remote != null) load(start = isPlaying, at = time)   // nouvel ordre envoyé à Spotify
    }

    private fun applyShuffle() {
        val cur = current ?: return
        val rest = queue.toMutableList().also { it.removeAt(index) }.shuffled()
        queue = listOf(cur) + rest; index = 0
    }

    fun setRepeat(m: RepeatMode) { repeatMode = m; save(); remoteRepeat() }

    /** Arrête la lecture locale sans toucher à la file. */
    internal fun stopLocal() {
        loadJob?.cancel(); startWatch?.cancel()
        exo.stop(); exo.clearMediaItems()
        loaded = false
    }

    /** Vide la liste de lecture (lecture arrêtée, dernière lecture oubliée). */
    fun clear() {
        loadJob?.cancel(); scrubJob?.cancel(); scrubTarget = null
        stopRemote(pause = true)
        exo.stop(); exo.clearMediaItems(); loaded = false
        queue = emptyList(); original = emptyList(); index = 0
        isPlaying = false; time = 0.0; duration = 0.0; coverURL = null; errorMessage = null; notice = null
        savedFile.delete()
    }

    // MARK: - Dernière lecture (reprise après fermeture de l'app)

    @Serializable
    private data class Saved(val queue: List<Track>, val original: List<Track>, val index: Int, val time: Double,
                             val shuffle: Boolean, val repeatMode: RepeatMode)

    private var savedTime = 0.0
    private val savedFile = File(context.filesDir, "derniere-lecture.json")

    /** Enregistre la file, le morceau et la position (changement de morceau, pause, toutes les 5 s, arrière-plan). */
    fun save() {
        savedTime = time
        if (queue.isEmpty()) return
        val st = Saved(queue, original, index, time, shuffle, repeatMode)
        scope.launch(Dispatchers.IO) {
            runCatching {
                val tmp = File(savedFile.path + ".tmp")
                tmp.writeText(Http.json.encodeToString(Saved.serializer(), st))
                tmp.renameTo(savedFile)
            }
        }
    }

    /** Au lancement : reprend la dernière file au même morceau et à la même position, en pause. */
    fun restore() {
        val st = runCatching { Http.json.decodeFromString(Saved.serializer(), savedFile.readText()) }.getOrNull() ?: return
        if (st.queue.isEmpty()) return
        queue = st.queue; original = st.original.ifEmpty { st.queue }
        index = st.index.coerceIn(0, st.queue.size - 1)
        shuffle = st.shuffle; repeatMode = st.repeatMode
        savedTime = st.time
        load(start = false, at = st.time)
    }

    /** Précédent ; après 3 s de lecture, le bouton ⏮ revient d'abord au début du morceau (pas le glissement). */
    fun previous(restartFirst: Boolean = true) {
        if (queue.isEmpty()) return
        if (restartFirst && time > 3) { seek(0.0); return }
        // Premier titre, sans répétition : on reste dessus (retour au début du titre).
        if (index == 0 && repeatMode == RepeatMode.off) { seek(0.0); return }
        if (remote != null && remotePrevious()) return
        index = if (index > 0) index - 1 else queue.size - 1
        load(start = true)
    }

    fun seek(seconds: Double) {
        val s = seconds.coerceIn(0.0, maxOf(duration - 1, 0.0))
        scrubJob?.cancel()
        time = s
        scrubTarget = s
        if (remote != null) { remoteSeek(s); return }
        exo.seekTo((s * 1000).toLong())
        anchor(s)
        scrubTarget = null
    }

    /**
     * Molette sur l'avancement : la position affichée suit chaque cran tout de suite ; le lecteur ne cherche
     * qu'une fois la molette arrêtée (0,25 s), une seule fois.
     */
    private fun scrub(delta: Double) {
        val s = ((scrubTarget ?: time) + delta).coerceIn(0.0, maxOf(duration - 1, 0.0))
        scrubTarget = s
        time = s
        scrubJob?.cancel()
        scrubJob = scope.launch { delay(250); seek(s) }
    }

    /** Un cran de molette sur « En cours » : volume (5 %) ou position (5 s). */
    fun wheel(delta: Int) {
        when (wheelMode) {
            WheelMode.volume -> changeVolume(volume + delta * 0.05f)
            WheelMode.position -> scrub(delta * 5.0)
            WheelMode.shuffle -> changeShuffle(delta > 0)
            WheelMode.repeatMode -> {
                val all = RepeatMode.entries
                setRepeat(all[(repeatMode.ordinal + if (delta > 0) 1 else -1).coerceIn(0, all.size - 1)])
            }
        }
    }

    // MARK: - Chargement

    fun load(start: Boolean, at: Double = 0.0) {
        val song = current ?: return
        // Titre Spotify : lecture confiée à l'app Spotify (pilotée) ; sinon fin du pilotage éventuel.
        remoteFor(song)?.let { r ->
            skipJob?.cancel(); pendingSkip = false
            startRemote(r, start, at)
            return
        }
        if (remote != null) stopRemote(pause = true)
        loadJob?.cancel()
        skipJob?.cancel(); pendingSkip = false; startWatch?.cancel()
        time = at; duration = song.duration.toDouble(); errorMessage = null; notice = null
        coverURL = null
        heard = false
        loadJob = scope.launch {
            try {
                val src = streamURL(song)
                val uri = when (src) {
                    is StreamSource.Http -> src.url
                    is StreamSource.File -> Uri.fromFile(File(src.path)).toString()
                    is StreamSource.Content -> src.uri                 // « Mes fichiers » : dossier lié (accès SAF)
                    is StreamSource.Remote -> return@launch           // pris en charge par startRemote (Spotify)
                }
                val cover = runCatching { coverFor(song) }.getOrNull()
                coverURL = cover
                val meta = MediaMetadata.Builder().setTitle(song.displayTitle).setArtist(song.artist).setAlbumTitle(song.album)
                    .setAlbumArtist(song.albumArtist).setTrackNumber(song.track.takeIf { it > 0 })
                    .setArtworkUri(cover?.let(Uri::parse)).build()
                exo.setMediaItem(MediaItem.Builder().setUri(uri).setMediaId(song.id.key).setMediaMetadata(meta).build(), (at * 1000).toLong())
                exo.prepare()
                loaded = true
                anchor(at)
                if (start) {
                    exo.play(); isPlaying = true
                    watchStart(index)
                    save()
                } else exo.playWhenReady = false
            } catch (e: CancellationException) {
                throw e
            } catch (e: SourceError.Unavailable) {
                coverURL = runCatching { coverFor(song) }.getOrNull()
                failed(e.text, skipAfter = 1)                   // jamais lisible ici : on passe vite au suivant
            } catch (e: Exception) {
                coverURL = runCatching { coverFor(song) }.getOrNull()
                failed(e.message ?: e.toString())
            }
        }
    }

    // MARK: - Titres indisponibles

    /** Le titre doit être audible dans les 15 s, sinon il est déclaré indisponible. */
    private fun watchStart(i: Int) {
        startWatch?.cancel()
        startWatch = scope.launch {
            delay(15_000)
            if (index == i && !audible && isPlaying && remote == null) failed(tr("le titre ne démarre pas"))
        }
    }

    private fun interrupted(msg: String) {
        if (current == null || pendingSkip) return
        if (!retriedInterruption) {
            retriedInterruption = true
            load(start = true, at = time)                 // reprise à la même position
        } else failed(msg)
    }

    /** Titre indisponible : message, puis titre suivant dans 3 s (bouton central : réessayer). */
    fun failed(msg: String, skipAfter: Int = 3) {
        val t = current ?: return
        startWatch?.cancel()
        if (remote == null) exo.pause()
        isPlaying = false; audible = false; buffering = false
        val name = sourceName(t)
        errorMessage = if (name.isEmpty()) tr("Titre indisponible : {0}", msg) else tr("Titre indisponible ({0}) : {1}", name, msg)
        // Spotify : pas de passage automatique au titre suivant (le problème vient de l'app Spotify, pas du titre).
        if (!(index + 1 < queue.size || repeatMode != RepeatMode.off) || remoteRetryOnReturn || remoteFor(t) != null) return
        pendingSkip = true; skipDelay = skipAfter
        skipJob?.cancel()
        skipJob = scope.launch {
            delay(skipAfter * 1000L)
            if (pendingSkip) { pendingSkip = false; next() }
        }
    }

    /** Réessayer le titre indisponible (annule le passage au suivant). */
    fun retry() {
        skipJob?.cancel(); pendingSkip = false; retriedInterruption = false
        load(start = true, at = time)
    }
}

/** Télécharge une image (pochette d'« En cours ») ; null si la réponse n'est pas une image. */
suspend fun imageBytes(url: String): ByteArray? = withContext(Dispatchers.IO) {
    if (url.startsWith("file:")) return@withContext runCatching { File(Uri.parse(url).path!!).readBytes() }.getOrNull()
    if (url.startsWith("content:")) return@withContext runCatching { ContentAccess.read(url) }.getOrNull()
    runCatching {
        val r = Http.client.newCall(okhttp3.Request.Builder().url(url).build()).execute()
        r.use {
            val type = it.header("Content-Type") ?: ""
            val b = it.body?.bytes()
            if (it.code == 200 && type.startsWith("image") && b != null && b.size > 200) b else null
        }
    }.getOrNull()
}

/** Lecture d'une adresse content:// (images des dossiers liés de « Mes fichiers »). */
object ContentAccess {
    @Volatile var resolver: android.content.ContentResolver? = null
    fun read(url: String): ByteArray? = resolver?.openInputStream(Uri.parse(url))?.use { it.readBytes() }
}
