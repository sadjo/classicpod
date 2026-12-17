package me.sadjo.classicpod.core

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.builtins.ListSerializer
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.URI

// Port de ios/Tests/ClassicPodCoreTests (édition App Store : sans Deezer ni photos d'artistes).

class AdresseTest {
    @Test fun ajouteHttps() = assertEquals("https://audio.exemple.fr", AudioStationClient.normalize("audio.exemple.fr/"))
    @Test fun refuseHttpPublic() = assertNull(AudioStationClient.normalize("http://audio.exemple.fr"))
    @Test fun accepteHttpLocal() {
        assertEquals(5000, URI(AudioStationClient.normalize("http://192.168.0.10:5000")!!).port)
        assertNotNull(AudioStationClient.normalize("http://synology.local:5000"))
    }
    @Test fun refuseNimporteQuoi() {
        assertNull(AudioStationClient.normalize("nas"))
        assertNull(AudioStationClient.normalize("  "))
    }
}

class DecodageTest {
    @Test fun morceaux() {
        val json = """
        {"data":{"offset":0,"total":1,"songs":[{"id":"music_42","title":"Thunderstruck","path":"/music/Deezer/AC_DC - Thunderstruck.mp3",
         "type":"file","additional":{"song_tag":{"album":"The Razors Edge","album_artist":"AC/DC","artist":"AC/DC","genre":"Rock",
         "track":1,"disc":1,"year":1990},"song_audio":{"duration":292,"bitrate":320000,"codec":"mp3","filesize":11700000},
         "song_rating":{"rating":4}}}]},"success":true}
        """
        val songs = Http.json.decodeFromJsonElement(ListSerializer(Song.serializer()), parseObject(json).obj("data")!!["songs"]!!)
        val s = songs.first()
        assertTrue(s.displayTitle == "Thunderstruck" && s.albumArtist == "AC/DC" && s.duration == 292 && s.rating == 4)
    }

    @Test fun codesDeConnexion() {
        assertEquals(AudioStationError.OtpRequired, AudioStationError.auth(403))
        assertEquals(AudioStationError.WrongOTP, AudioStationError.auth(404))
        assertEquals(AudioStationError.WrongCredentials, AudioStationError.auth(400))
    }

    @Test fun playlist() {
        val json = """
        {"id":"playlist_shared_normal/12","name":"Coups de cœur","library":"shared","type":"normal",
         "additional":{"songs":[{"id":"music_1","title":"A"},{"id":"music_2","title":"B"}],"songs_total":2}}
        """
        val p = Http.json.decodeFromString(Playlist.serializer(), json)
        assertTrue(p.isShared && p.songs.map { it.id } == listOf("music_1", "music_2") && p.additional?.songsTotal == 2)
    }
}

class UrlTest {
    @Test fun flux() {
        val c = AudioStationClient("https://audio.exemple.fr", sid = "abc")
        val url = c.makeURL("AudioStation/stream.cgi/0.mp3", mapOf("id" to "music_1", "_sid" to "abc", "method" to "stream"))
        assertEquals("https://audio.exemple.fr/webapi/AudioStation/stream.cgi/0.mp3?_sid=abc&id=music_1&method=stream", url)
    }
    @Test fun encodage() = assertEquals("a=%C3%A9%20%C3%A8%26%3D&b=x%2Fy", formEncode(mapOf("a" to "é è&=", "b" to "x/y")))
}

/** Client Audio Station contre un faux serveur : découverte, session expirée, flux. */
class AudioStationServeurTest {
    @Test fun decouverteEtSessionExpiree() = runBlocking {
        val server = MockWebServer()
        server.enqueue(MockResponse().setBody("""{"data":{"SYNO.API.Auth":{"path":"entry.cgi","maxVersion":7},
            "SYNO.AudioStation.Song":{"path":"AudioStation/song.cgi","maxVersion":3},
            "SYNO.AudioStation.Stream":{"path":"AudioStation/stream.cgi","maxVersion":2}},"success":true}"""))
        server.enqueue(MockResponse().setBody("""{"error":{"code":119},"success":false}"""))
        server.start()
        val c = AudioStationClient(server.url("/").toString().trimEnd('/'), sid = "s1")
        val src = AudioStationSource("nas", c)
        val err = runCatching { src.tracks(null, null) }.exceptionOrNull()
        assertEquals(SourceError.NeedsLogin, err)
        assertNull(c.sid)
        assertTrue(server.takeRequest().path!!.contains("SYNO.API.Info"))
        assertTrue(server.takeRequest().path!!.startsWith("/webapi/AudioStation/song.cgi?"))
        c.sid = "s2"
        val url = c.streamURL("music_1", StreamQuality.mp3_128)
        assertTrue(url.contains("/webapi/AudioStation/stream.cgi/0.mp3?") && url.contains("bitrate=128000") && url.contains("method=transcode"))
        server.shutdown()
    }
}

class ReglagesTest {
    @Test fun ordreMemorise() {
        var s = AppSettings()
        assertEquals(PlaylistOrder.playlist, s.order("p1"))
        s = s.withOrder(PlaylistOrder.recents, "p1")
        assertEquals(PlaylistOrder.recents, s.order("p1"))
        s = s.withOrder(PlaylistOrder.playlist, "p1")             // retour au défaut : choix effacé
        assertNull(s.playlistOrders["p1"])
    }
    @Test fun vibrationsReprises() {
        assertEquals(HapticLevel.non, AppSettings.decode("""{"haptics":false}""").hapticLevel)
        assertEquals(HapticLevel.moyenne, AppSettings.decode("{}").hapticLevel)
        assertEquals(HapticLevel.non, HapticLevel.forte.next)
    }
    @Test fun decodageTolerant() {
        val s = AppSettings.decode("""{"style":"moderne","inconnu":1}""")
        assertTrue(s.style == ScreenStyle.moderne && s.wheel == 8)
        // Valeur inconnue (réglage d'une version future) : le reste est gardé.
        val t = AppSettings.decode("""{"style":"futuriste","wheel":3}""")
        assertTrue(t.style == ScreenStyle.classique && t.wheel == 3)
    }
    @Test fun allerRetour() {
        val s = AppSettings(theme = ScreenTheme.clair, textSize = TextSize.grand).withOrder(PlaylistOrder.recents, "x")
        assertEquals(s, AppSettings.decode(s.encode()))
    }
}

class ModeleCommunTest {
    private val src = AudioStationSource("nas", AudioStationClient("https://audio.exemple.fr"))

    @Test fun albumAllerRetour() {
        val al = src.albumItem(Album(name = "Discovery", albumArtist = "Daft Punk", year = 2001))
        assertEquals("nas", al.id.source)
        assertTrue(al.artist == "Daft Punk" && al.year == 2001)
        val back = AudioStationSource.album(al.id.raw)
        assertTrue(back.name == "Discovery" && back.albumArtist == "Daft Punk")
    }
    @Test fun titreAudioStation() {
        val s = Song("music_1", "One More Time", additional = SongAdditional(
            SongTag(album = "Discovery", albumArtist = "Daft Punk", artist = "Daft Punk", track = 1, disc = 1),
            SongAudio(duration = 320), SongRating(4)))
        val t = src.track(s)
        assertTrue(t.id.key == "nas|music_1" && t.track == 1 && t.duration == 320 && t.rating == 4)
        assertEquals(CoverRef.Kind.track, t.cover?.kind)
    }
    @Test fun playlistPredefinieNonSupprimable() {
        val p = src.playlistItem(Playlist(Playlist.SHARED_SONGS_ID, "Morceaux partagés"))
        assertTrue(!p.canDelete && p.badge == "SYNO")
    }
    @Test fun pochetteIdentite() {
        val a = CoverRef("nas", CoverRef.Kind.album, "x", "A")
        val b = CoverRef("nas", CoverRef.Kind.album, "x", "B", "https://img")
        assertTrue(a == b && setOf(a, b).size == 1)
        assertNotEquals(a, CoverRef("dz", CoverRef.Kind.album, "x", "A"))
    }
    @Test fun configEnregistrable() {
        val c = SourceConfig(kind = SourceKind.audioStation, name = "NAS", url = "https://audio.exemple.fr", account = "moi")
        assertEquals(c, Http.json.decodeFromString(SourceConfig.serializer(), Http.json.encodeToString(SourceConfig.serializer(), c)))
    }
    @Test fun titreEnregistrable() {
        val t = Track(ItemID("nas", "1"), "T", duration = 10)
        assertEquals(t, Http.json.decodeFromString(Track.serializer(), Http.json.encodeToString(Track.serializer(), t)))
    }
    @Test fun duree() {
        assertEquals("4:52", formatDuration(292.7))
        assertEquals("0:00", formatDuration(Double.NaN))
    }
}

class MD5Test {
    @Test fun vecteursRFC1321() {
        assertEquals("d41d8cd98f00b204e9800998ecf8427e", MD5.hex(""))
        assertEquals("900150983cd24fb0d6963f7d28e17f72", MD5.hex("abc"))
        assertEquals("f96b697d7cb7938d525a2f31aaf161d0", MD5.hex("message digest"))
        assertEquals("57edf4a22be3c955ac49da2e2107b67a", MD5.hex("1234567890".repeat(8)))
    }
    // Exemple de la documentation Subsonic : mot de passe « sesame », sel « c19b2d ».
    @Test fun jetonSubsonic() = assertEquals("26719a1196d2a940705a59634eb18eab", MD5.hex("sesame" + "c19b2d"))
}

class ErreursTest {
    @Test fun classementReseau() {
        assertEquals(SourceError.Timeout, SourceError.network(SocketTimeoutException()))
        assertEquals(SourceError.Unreachable("connexion refusée"), SourceError.network(ConnectException()))
        assertEquals(SourceError.Unreachable("adresse inconnue"), SourceError.network(java.net.UnknownHostException()))
        assertEquals(SourceError.NeedsLogin, SourceError.network(SourceError.NeedsLogin))
        assertTrue(SourceError.Timeout.isNetwork && SourceError.Server(502).isNetwork && !SourceError.NeedsLogin.isNetwork)
    }
    @Test fun classementHTTP() {
        assertNull(SourceError.http(200)); assertNull(SourceError.http(206))
        assertEquals(SourceError.NeedsLogin, SourceError.http(401))
        assertEquals(SourceError.Server(503), SourceError.http(503))
    }
    @Test fun serveurArrete() = runBlocking {
        // Port fermé : injoignable (pas « identifiants refusés »).
        val s = SubsonicSource("x", "http://127.0.0.1:9", "u", "p")
        val e = runCatching { s.check() }.exceptionOrNull()
        assertTrue("$e", (e as? SourceError)?.isNetwork == true)
    }
}

class SubsonicTest {
    @Test fun jetonEtErreurs() = runBlocking {
        val server = MockWebServer()
        server.enqueue(MockResponse().setBody("""{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.53"}}"""))
        server.enqueue(MockResponse().setBody("""{"subsonic-response":{"status":"failed","error":{"code":40,"message":"Wrong username or password"}}}"""))
        server.start()
        val s = SubsonicSource("nav", server.url("/").toString(), "moi", "sesame")
        assertEquals("Navidrome 0.53", s.ping())
        val q = server.takeRequest().requestUrl!!
        assertEquals("/rest/ping.view", q.encodedPath)
        assertEquals(MD5.hex("sesame" + q.queryParameter("s")), q.queryParameter("t"))
        assertNull(q.queryParameter("p"))                                  // jamais le mot de passe en clair
        assertEquals(SourceError.NeedsLogin, runCatching { s.ping() }.exceptionOrNull())
        server.shutdown()
    }
}

class SpotifyTest {
    private val src = SpotifySource("sp", SpotifyAuth("abc", "r"))

    @Test fun adresseDeConnexion() {
        val u = URI(SpotifyAuth.authorizeURL("0123456789abcdef0123456789abcdef", "défi", "e1"))
        val q = u.rawQuery.split('&').associate { it.substringBefore('=') to java.net.URLDecoder.decode(it.substringAfter('='), "UTF-8") }
        assertTrue(u.host == "accounts.spotify.com" && q["response_type"] == "code" && q["code_challenge_method"] == "S256")
        assertTrue(q["redirect_uri"] == "classicpod://spotify" && q["state"] == "e1" && q["scope"]!!.contains("user-modify-playback-state"))
        assertEquals("défi", q["code_challenge"])
    }
    @Test fun titreEtAlbum() {
        val json = """{"id":"t1","name":"Get Lucky","duration_ms":369000,"track_number":8,"disc_number":1,"explicit":false,"artists":[{"name":"Daft Punk"},{"name":"Pharrell Williams"}],"album":{"id":"a1","name":"Random Access Memories","release_date":"2013-05-17","images":[{"url":"https://i/640","width":640},{"url":"https://i/300","width":300}],"artists":[{"name":"Daft Punk"}]}}"""
        val t = src.track(parseObject(json))
        assertTrue(t.id.key == "sp|t1" && t.duration == 369 && t.track == 8 && t.artist == "Daft Punk, Pharrell Williams")
        assertTrue(t.cover?.url == "https://i/640" && t.album == "Random Access Memories" && t.explicit == null)
        val a = src.album(parseObject(json).obj("album")!!)
        assertTrue(a.year == 2013 && a.artist == "Daft Punk")
    }
    @Test fun lectureADistance() = runBlocking {
        assertEquals(StreamSource.Remote("spotify:track:t1"), src.stream(Track(ItemID("sp", "t1"), "x"), StreamQuality.original))
    }
    @Test fun clientIntegre() {
        SpotifyAuth.bundledClientID = "  court "
        assertNull(SpotifyAuth.bundledClientID)
        SpotifyAuth.bundledClientID = " 0123456789abcdef0123456789abcdef "
        assertEquals("0123456789abcdef0123456789abcdef", SpotifyAuth.bundledClientID)
        SpotifyAuth.bundledClientID = null
    }
}

class HorsLigneTest {
    private fun t(n: String, src: String = "a") = Track(ItemID(src, n), n, "X", "Y")

    @Test fun albumEtTitreSeulPartagentLeFichier() {
        var idx = OfflineIndex()
        val album = OfflineIndex.Group(ItemID("a", "alb"), OfflineIndex.Group.Kind.album, "Y", trackKeys = emptyList())
        idx.keep(listOf(t("1"), t("2")), album).let { (i, todo) -> idx = i; assertEquals(2, todo.size) }
        idx.keep(listOf(t("2"))).let { (i, todo) -> idx = i; assertTrue(todo.isEmpty()) }     // déjà demandé
        idx = idx.completed(t("1").id, "f1.mp3", 10).completed(t("2").id, "f2.mp3", 20)
        assertTrue(idx.totalSize == 30L && idx.pending.isEmpty())
        // L'album retiré : le titre 2 reste (gardé seul), le titre 1 est effacé.
        idx.removeGroup(album.id).let { (i, files) -> idx = i; assertEquals(listOf("f1.mp3"), files) }
        assertTrue(idx.isKept(t("2").id) && !idx.isWanted(t("1").id))
    }

    @Test fun retraitDuTitreDansUnePlaylist() {
        var idx = OfflineIndex()
        val pl = OfflineIndex.Group(ItemID("a", "pl"), OfflineIndex.Group.Kind.playlist, "P", trackKeys = emptyList())
        idx = idx.keep(listOf(t("1"), t("2")), pl).first
        idx = idx.completed(t("1").id, "f1.mp3", 1)
        idx.removeTrack(t("1").id).let { (i, files) -> idx = i; assertEquals(listOf("f1.mp3"), files) }
        assertEquals(listOf(t("2").id.key), idx.group(pl.id)?.trackKeys)
        assertEquals(listOf("2"), idx.pending.map { it.title })
        idx = idx.removeTrack(t("2").id).first
        assertTrue(idx.groups.isEmpty() && idx.isEmpty)                    // playlist vide : retirée
    }

    @Test fun connexionSupprimee() {
        var idx = OfflineIndex().keep(listOf(t("1"), t("2", "b"))).first
        idx = idx.completed(t("1").id, "f1.mp3", 1)
        idx.removeSource("a").let { (i, files) -> idx = i; assertEquals(listOf("f1.mp3"), files) }
        assertEquals(1, idx.entries.size)
    }

    @Test fun renumerotationParLeServeur() {
        var idx = OfflineIndex()
        val ancien = Track(ItemID("a", "music_1"), "Aube", "X", "Y", track = 3)
        val album = OfflineIndex.Group(ItemID("a", "alb_1"), OfflineIndex.Group.Kind.album, "Y", trackKeys = emptyList())
        idx = idx.keep(listOf(ancien), album).first.completed(ancien.id, "f.mp3", 1)
        // Après un déplacement, le serveur donne d'autres identifiants au même titre et au même album.
        val nouveau = ancien.copy(id = ItemID("a", "music_p_9"))
        assertEquals(ancien.id.key, idx.entryKey(nouveau))
        idx.keep(listOf(nouveau), OfflineIndex.Group(ItemID("a", "alb_p_9"), OfflineIndex.Group.Kind.album, "Y", trackKeys = emptyList()))
            .let { (i, todo) -> idx = i; assertTrue(todo.isEmpty()) }
        assertTrue(idx.isKept(nouveau.id) && !idx.isWanted(ancien.id))
        assertEquals(listOf(nouveau.id.key), idx.adoptGroup(ItemID("a", "alb_p_9"), OfflineIndex.Group.Kind.album, "y").second?.trackKeys)
        assertEquals(1, idx.groups.size)                                   // pas de doublon de l'album
        // Un titre d'une autre connexion n'est jamais confondu.
        assertNull(idx.entryKey(ancien.copy(id = ItemID("b", "music_1"))))
    }

    @Test fun nomsEtExtensions() {
        assertEquals("c_1_dir_x_y.mp3", OfflineIndex.fileName(ItemID("c-1", "dir/x y"), "mp3"))
        assertEquals("flac", OfflineIndex.ext("audio/flac", null))
        assertEquals("m4a", OfflineIndex.ext(null, "titre.M4A"))
        assertEquals("mp3", OfflineIndex.ext("audio/mpeg", "stream"))
    }

    @Test fun enregistrable() {
        val idx = OfflineIndex().keep(listOf(t("1"))).first.completed(t("1").id, "f.mp3", 5)
        assertEquals(idx, OfflineIndex.decode(idx.encode()))
        assertFalse(OfflineIndex.decode("pas du json").isEmpty.not())
    }
}

/** Essais contre de vrais serveurs (lancés seulement si les variables d'environnement sont fournies). */
class ServeursTest {
    private val env = System.getenv()

    @Test fun subsonic() = runBlocking {
        assumeTrue(env["SUBSONIC_URL"] != null)
        val s = SubsonicSource("nav", env["SUBSONIC_URL"]!!, env["SUBSONIC_USER"]!!, env["SUBSONIC_PASS"]!!)
        println("Subsonic : " + s.ping())
        val artists = s.artists(); val albums = s.albums(null, null); val tracks = s.tracks(albums[0])
        assertTrue(artists.isNotEmpty() && albums.isNotEmpty() && tracks.isNotEmpty() && tracks.all { it.duration > 0 })
        assertEquals(SourceError.NeedsLogin, runCatching { SubsonicSource("x", s.baseURL, s.user, "faux").ping() }.exceptionOrNull())
    }

    @Test fun jellyfin() = runBlocking {
        assumeTrue(env["JELLYFIN_URL"] != null)
        val base = env["JELLYFIN_URL"]!!
        val auth = JellyfinSource.authenticate(base, env["JELLYFIN_USER"]!!, env["JELLYFIN_PASS"]!!, "essai")
        val j = JellyfinSource("jf", base, auth.token, auth.userID)
        val albums = j.albums(null, null); val tracks = j.tracks(albums[0])
        assertTrue(albums.isNotEmpty() && tracks.isNotEmpty() && tracks.all { it.duration > 0 })
    }
}
