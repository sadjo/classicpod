package me.sadjo.classicpod

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.ListSerializer
import me.sadjo.classicpod.core.AlbumItem
import me.sadjo.classicpod.core.ArtistItem
import me.sadjo.classicpod.core.AudioStationClient
import me.sadjo.classicpod.core.AudioStationSource
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.GenreItem
import me.sadjo.classicpod.core.Http
import me.sadjo.classicpod.core.JellyfinSource
import me.sadjo.classicpod.core.MusicSource
import me.sadjo.classicpod.core.PlaylistItem
import me.sadjo.classicpod.core.SearchResults
import me.sadjo.classicpod.core.SourceConfig
import me.sadjo.classicpod.core.SourceError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.SpotifySource
import me.sadjo.classicpod.core.StreamQuality
import me.sadjo.classicpod.core.StreamSource
import me.sadjo.classicpod.core.SubsonicSource
import me.sadjo.classicpod.core.Track
import me.sadjo.classicpod.core.tr

// Connexions de l'app (port de ios/Sources/ClassicPod/Connections.swift).

/** Une connexion de l'app : réglages + adaptateur + état (connecté ou identifiants à saisir). */
class Connection(config: SourceConfig, private val model: AppModel) {
    var config by mutableStateOf(config)
    var source: MusicSource by mutableStateOf(UnavailableSource(config.id, config.kind)); private set
    var connected by mutableStateOf(false)
    /** État vérifié (accueil, diagnostic) et erreurs récentes. */
    var health by mutableStateOf<Health>(Health.Unknown)
    var lastCheck = 0L
    var responseMs by mutableStateOf<Int?>(null)
    val errors = mutableStateListOf<LoggedError>()

    val id: String get() = config.id
    val name: String get() = config.name
    val kind: SourceKind get() = config.kind

    init { rebuild() }

    /** Recrée l'adaptateur (adresse changée, nouvelle session). */
    fun rebuild() {
        val (s, ok) = makeSource(config)
        source = s; connected = ok
    }

    /**
     * Préfixe des listes en cache : inclut le filtre de bibliothèque (Synology « Espace perso »), pour que les listes
     * filtrées et complètes ne se mélangent jamais.
     */
    val cacheKey: String get() = config.library?.let { "$id~$it" } ?: id

    /** Clé du coffre propre à cette connexion. */
    fun secretKey(name: String) = "${config.id}.$name"

    private fun makeSource(c: SourceConfig): Pair<MusicSource, Boolean> {
        val s = model.secrets
        val none = UnavailableSource(c.id, c.kind) to false
        return when (c.kind) {
            SourceKind.audioStation -> {
                val sid = s["${c.id}.sid"]
                AudioStationSource(c.id, AudioStationClient(c.url.ifEmpty { "https://invalide.local" }, sid, c.library ?: "all")) to (sid != null)
            }
            SourceKind.subsonic -> {
                val pw = s["${c.id}.password"] ?: return none
                SubsonicSource(c.id, c.url, c.account, pw) to true
            }
            SourceKind.jellyfin -> {
                val t = s["${c.id}.token"] ?: return none
                val u = s["${c.id}.user"] ?: return none
                JellyfinSource(c.id, c.url, t, u) to true
            }
            SourceKind.spotify -> {
                val t = s["${c.id}.token"] ?: return none
                val cid = c.clientID ?: return none
                val key = "${c.id}.token"
                SpotifySource(c.id, SpotifyAuth(cid, t, onRefresh = { s[key] = it })) to true
            }
            SourceKind.local -> model.local.source(c.id) to true
        }
    }

    /** Efface tous les secrets de la connexion. */
    fun forgetSecrets() {
        for (k in listOf("sid", "did", "token", "user", "password")) model.secrets[secretKey(k)] = null
    }
}

/** Type de connexion pas disponible (identifiants absents). */
class UnavailableSource(override val id: String, override val kind: SourceKind) : MusicSource {
    override suspend fun artists(): List<ArtistItem> = throw SourceError.NeedsLogin
    override suspend fun albums(artist: ArtistItem?, genre: GenreItem?): List<AlbumItem> = throw SourceError.NeedsLogin
    override suspend fun tracks(album: AlbumItem): List<Track> = throw SourceError.NeedsLogin
    override suspend fun tracks(artist: ArtistItem?, genre: GenreItem?): List<Track> = throw SourceError.NeedsLogin
    override suspend fun playlists(): List<PlaylistItem> = throw SourceError.NeedsLogin
    override suspend fun tracks(playlist: PlaylistItem): List<Track> = throw SourceError.NeedsLogin
    override suspend fun search(query: String): SearchResults = throw SourceError.NeedsLogin
    override suspend fun stream(track: Track, quality: StreamQuality): StreamSource = throw SourceError.NeedsLogin
    override suspend fun coverURLs(cover: CoverRef): List<String> = emptyList()
}

/** Liste des connexions, enregistrée dans les préférences de l'app (sans secret). */
object ConnectionStore {
    const val KEY = "classicpod.connexions"
    private val ser = ListSerializer(SourceConfig.serializer())
    fun load(prefs: SharedPreferences): List<SourceConfig> =
        prefs.getString(KEY, null)?.let { runCatching { Http.json.decodeFromString(ser, it) }.getOrNull() } ?: emptyList()
    fun save(prefs: SharedPreferences, list: List<SourceConfig>) {
        prefs.edit().putString(KEY, Http.json.encodeToString(ser, list)).apply()
    }
}

fun AppModel.connection(id: String?): Connection? = connections.firstOrNull { it.id == id }
fun AppModel.saveConnections() = ConnectionStore.save(prefs, connections.map { it.config })

/** Ouvre la connexion si besoin, puis reprend l'action. */
fun AppModel.requireLogin(c: Connection, action: () -> Unit) {
    if (c.connected) { action(); return }
    afterLogin = action
    sheet = SheetKind.Login(c.id)
}

/** Session refusée par le service : la connexion repasse en « identifiants à saisir ». */
fun AppModel.sessionLost(c: Connection) {
    secrets[c.secretKey("sid")] = null
    secrets[c.secretKey("token")] = null
    secrets[c.secretKey("password")] = null   // Subsonic : mot de passe refusé
    c.rebuild()
    c.connected = false
    refreshAll()
}

// MARK: - Synology Audio Station

/** Connexion à Audio Station ; lève AudioStationError.OtpRequired si le code à 6 chiffres est demandé. */
suspend fun AppModel.loginAudioStation(c: Connection, account: String, password: String, otp: String?, remember: Boolean) {
    val src = c.source as? AudioStationSource ?: return
    val r = src.client.login(account, password, otp, secrets[c.secretKey("did")], remember)
    secrets[c.secretKey("sid")] = r.sid
    r.deviceID?.let { secrets[c.secretKey("did")] = it }
    c.config = c.config.copy(account = account)
    c.rebuild()
    saveConnections()
    loginDone(c)
}

/** Nouvelle connexion Audio Station : adresse vérifiée, connexion (code à 6 chiffres si demandé), puis ajout. */
suspend fun AppModel.createAudioStation(name: String, url: String, account: String, password: String, otp: String?, remember: Boolean) {
    val client = AudioStationClient(url)
    client.check()
    val r = client.login(account, password, otp, null, remember)
    val cfg = SourceConfig(kind = SourceKind.audioStation, name = name.trim(), url = url, account = account)
    secrets["${cfg.id}.sid"] = r.sid
    r.deviceID?.let { secrets["${cfg.id}.did"] = it }
    addConnection(Connection(cfg, this))
}

// MARK: - Subsonic, Jellyfin (identifiant + mot de passe)

/**
 * Vérifie l'adresse et les identifiants ; renvoie les secrets à ranger dans le coffre.
 * Subsonic : le mot de passe (jeton salé recalculé à chaque requête) ; Jellyfin : jeton d'accès + utilisateur.
 */
private suspend fun verifyServer(kind: SourceKind, url: String, account: String, password: String, deviceID: String): Map<String, String> =
    try {
        when (kind) {
            SourceKind.subsonic -> { SubsonicSource(deviceID, url, account, password).ping(); mapOf("password" to password) }
            SourceKind.jellyfin -> {
                val a = JellyfinSource.authenticate(url, account, password, deviceID)
                mapOf("token" to a.token, "user" to a.userID)
            }
            else -> throw SourceError.Unsupported
        }
    } catch (e: SourceError.NeedsLogin) { throw SourceError.Message(tr("Identifiant ou mot de passe incorrect.")) }

suspend fun AppModel.createServer(kind: SourceKind, name: String, url: String, account: String, password: String) {
    val cfg = SourceConfig(kind = kind, name = name.trim(), url = url, account = account)
    for ((k, v) in verifyServer(kind, url, account, password, cfg.id)) secrets["${cfg.id}.$k"] = v
    addConnection(Connection(cfg, this))
}

suspend fun AppModel.loginServer(c: Connection, account: String, password: String) {
    for ((k, v) in verifyServer(c.kind, c.config.url, account, password, c.id)) secrets[c.secretKey(k)] = v
    c.config = c.config.copy(account = account)
    c.rebuild()
    saveConnections()
    loginDone(c)
}

fun AppModel.loginDone(c: Connection) {
    sheet = null
    show(tr("Connecté à « {0} »", c.name))
    refreshAll()
    val a = afterLogin; afterLogin = null
    a?.invoke()
    warmConnections()
}

fun AppModel.logout(c: Connection) {
    (c.source as? AudioStationSource)?.let { src -> scope.launch { src.client.logout() } }
    c.forgetSecrets()
    c.rebuild()
    dataCache.clear()
    show(tr("Déconnecté de « {0} »", c.name))
    refreshAll()
}

/** Nouvelle connexion (déjà testée) ajoutée en fin de liste. */
fun AppModel.addConnection(c: Connection) {
    connections.add(c)
    saveConnections()
    sheet = null
    show(tr("« {0} » ajoutée à l'accueil", c.name))
    refreshAll()
    scope.launch { checkHealth(c) }
}

fun AppModel.removeConnection(c: Connection, deleteFiles: Boolean = false) {
    if (c.kind == SourceKind.local) { local.detach(); if (deleteFiles) local.deleteAll() }
    (c.source as? AudioStationSource)?.let { src -> scope.launch { src.client.logout() } }
    c.forgetSecrets()
    connections.removeAll { it.id == c.id }
    removeFavorites(c.id)
    offline.removeSource(c.id)
    updateSettings { s -> s.copy(playlistOrders = s.playlistOrders.filterKeys { !it.startsWith(c.id + "|") }) }
    saveConnections()
    dataCache.clear()
    show(tr("« {0} » supprimée", c.name))
}

fun AppModel.moveConnectionUp(c: Connection) {
    val i = connections.indexOfFirst { it.id == c.id }
    if (i <= 0) return
    val x = connections.removeAt(i); connections.add(i - 1, x)
    saveConnections()
    show(tr("Ordre enregistré"))
}

/** Nouvelle adresse (vérifiée avant) ; la session est oubliée si l'adresse change. */
suspend fun AppModel.setAddress(c: Connection, url: String) {
    if (c.kind == SourceKind.audioStation) AudioStationClient(url).check()
    if (url != c.config.url) { secrets[c.secretKey("sid")] = null; secrets[c.secretKey("token")] = null }
    c.config = c.config.copy(url = url)
    c.rebuild()
    saveConnections()
    sheet = null
    show(if (c.connected) tr("Adresse enregistrée") else tr("Adresse enregistrée — reconnectez-vous"))
    refreshAll()
}

/** Synology Audio Station : espace personnel seulement, ou personnel et partagé. */
fun AppModel.setPersonalOnly(c: Connection, on: Boolean) {
    c.config = c.config.copy(library = if (on) "personal" else null)
    c.rebuild()
    saveConnections()
    dataCache.clear()                      // listes déjà vues : recalculées avec le nouveau filtre
    show(if (on) tr("« {0} » : espace personnel seulement", c.name) else tr("« {0} » : espaces personnel et partagé", c.name))
    refreshAll()
}

fun AppModel.rename(c: Connection, name: String) {
    val n = name.trim()
    if (n.isEmpty()) return
    c.config = c.config.copy(name = n)
    saveConnections()
    sheet = null
    for (s in stack) { if (s.sourceID == c.id && s.isSourceRoot) s.title = n; s.refresh() }
}
