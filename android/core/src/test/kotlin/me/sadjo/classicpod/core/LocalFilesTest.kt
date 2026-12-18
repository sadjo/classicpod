package me.sadjo.classicpod.core

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.Socket
import java.nio.file.Files

// « Mes fichiers » : chemins, déduction des tags, regroupement, transfert Wi-Fi, reconnaissance MusicBrainz.
// Port de ios/Tests/ClassicPodCoreTests/LocalFilesTests.swift (plus un essai de bout en bout du serveur de transfert).

private fun file(path: String, title: String = "", artist: String = "", albumArtist: String = "", album: String = "",
                 track: Int = 0, duration: Int = 200, genre: String = ""): LocalFile {
    val t = LocalTags(title = title, artist = artist, albumArtist = albumArtist, album = album, track = track, duration = duration, genre = genre)
    val inferred = PathTags.fill(t, path)
    return LocalFile(path, 1000, 1.0, t, inferred)
}

private fun index(files: List<LocalFile>): LocalIndex = LocalIndex().also { i -> for (f in files) i.files[f.path] = f }

private fun tempDir(prefix: String): File = Files.createTempDirectory(prefix).toFile()

class LocalCheminsTest {
    @Test fun cheminsSurs() {
        assertEquals("Album/01 Titre.mp3", safeRelativePath("Album/01 Titre.mp3"))
        assertNull(safeRelativePath("../etc/passwd"))
        assertNull(safeRelativePath("a/../b.mp3"))
        assertNull(safeRelativePath("/abs.mp3"))
        assertNull(safeRelativePath("a//b.mp3"))
        assertNull(safeRelativePath("a\\b.mp3"))
        assertNull(safeRelativePath("a/\u0000b.mp3"))
        assertNull(safeRelativePath(""))
        assertEquals("Été/Chanson.mp3", safeRelativePath("Été/Chanson.mp3"))
        // Forme décomposée (e + accent) ramenée à la forme composée.
        assertEquals("Été/Chanson.mp3", safeRelativePath("Été/Chanson.mp3"))
    }

    @Test fun formats() {
        assertTrue(LocalFormats.isAudio("a/B.FLAC"))
        assertFalse(LocalFormats.isAudio("a/b.ogg", LocalFormats.apple))
        assertTrue(LocalFormats.isAudio("a/b.ogg"))
        assertFalse(LocalFormats.isAudio("a/b.txt"))
    }

    @Test fun deductionDuChemin() {
        val t = LocalTags()
        val inf = PathTags.fill(t, "Daft Punk/Discovery/03 - Digital Love.mp3")
        assertTrue(t.title == "Digital Love" && t.track == 3 && t.album == "Discovery" && t.artist == "Daft Punk")
        assertEquals(setOf("title", "track", "album", "artist"), inf)

        val u = LocalTags()
        PathTags.fill(u, "Divers/Nina Simone - Feeling Good.m4a")
        assertTrue(u.artist == "Nina Simone" && u.title == "Feeling Good" && u.album == "Divers")

        val v = LocalTags()
        PathTags.fill(v, "Pink Floyd - The Wall/CD2/1-05 Comfortably Numb.flac")
        assertTrue(v.toString(), v.album == "The Wall" && v.artist == "Pink Floyd" && v.disc == 1 && v.track == 5 && v.title == "Comfortably Numb")

        val w = LocalTags(title = "Vrai titre", artist = "Vrai artiste")
        val inf2 = PathTags.fill(w, "x/y/01 autre.mp3")
        assertTrue(w.title == "Vrai titre" && w.artist == "Vrai artiste" && "title" !in inf2)
    }

    @Test fun artistePrincipal() {
        assertEquals("Daft Punk", primaryArtist("Daft Punk feat. Pharrell Williams"))
        assertEquals("Eminem", primaryArtist("Eminem ft. Rihanna"))
        assertEquals("David Guetta", primaryArtist("David Guetta (feat. Sia)"))
        assertEquals("Simon & Garfunkel", primaryArtist("Simon & Garfunkel"))
        assertEquals(normalizeName("The Beatles"), normalizeName("beatles, the"))
        assertEquals(normalizeName("Beyoncé"), normalizeName("BEYONCE"))
    }

    @Test fun ordreNaturel() {
        assertEquals(listOf("2.mp3", "10.mp3", "b.mp3", "Été.mp3"), listOf("Été.mp3", "10.mp3", "b.mp3", "2.mp3").sortedWith(standardOrder))
    }
}

class LocalBibliothequeTest {
    @Test fun regroupementEtFeat() {
        val lib = LocalLibrary("local", index(listOf(
            file("RAM/01.mp3", title = "Give Life Back to Music", artist = "Daft Punk", album = "Random Access Memories", track = 1),
            file("RAM/08.mp3", title = "Get Lucky", artist = "Daft Punk feat. Pharrell Williams", album = "Random Access Memories", track = 8),
            file("RAM/02.mp3", title = "The Game of Love", artist = "daft punk", album = "Random Access Memories", track = 2),
        )))
        assertEquals(1, lib.albums.size)
        val a = lib.albums[0]
        assertEquals("Daft Punk", a.artist)
        assertEquals(listOf(1, 2, 8), a.entries.map { it.track })
        assertEquals(listOf("Daft Punk"), lib.artists.map { it.name })
        val k = lib.artists[0].id.raw
        assertEquals(3, lib.tracks(k, null).size)
    }

    @Test fun compilationEtDisques() {
        val lib = LocalLibrary("local", index(listOf(
            file("Hits/01.mp3", title = "A", artist = "Un", album = "Hits 2020"),
            file("Hits/02.mp3", title = "B", artist = "Deux", album = "Hits 2020"),
            file("Hits/03.mp3", title = "C", artist = "Trois", album = "Hits 2020"),
            file("Wall/CD1/01.mp3", title = "In the Flesh?", artist = "Pink Floyd", album = "The Wall"),
            file("Wall/CD2/01.mp3", title = "Hey You", artist = "Pink Floyd", album = "The Wall"),
        )))
        assertEquals(2, lib.albums.size)
        assertEquals(LocalLibrary.variousArtists, lib.albums.first { it.title == "Hits 2020" }.artist)
        assertEquals(2, lib.albums.first { it.title == "The Wall" }.entries.size)
    }

    @Test fun correctionsPrioritairesEtCleStable() {
        val idx = index(listOf(file("x/01.mp3", title = "get lucky", artist = "daft punk", album = "ram")))
        val before = LocalLibrary("l", idx.snapshot())
        idx.corrections["x/01.mp3"] = LocalCorrection(title = "Get Lucky", album = "Random Access Memories", albumArtist = "Daft Punk", cover = "abc.img")
        val lib = LocalLibrary("l", idx.snapshot())
        assertEquals("Random Access Memories", lib.albums[0].title)
        assertEquals(before.albums[0].key, lib.albums[0].key)            // décisions gardées après correction
        assertEquals("Get Lucky", lib.tracks(lib.albums[0])[0].title)
        assertEquals("c:abc.img", lib.albums[0].cover)
        idx.revert(lib.albums[0].key, listOf("x/01.mp3"))
        assertEquals("ram", LocalLibrary("l", idx).albums[0].title)
        assertEquals(AlbumDecision.State.kept, idx.decisions[lib.albums[0].key]?.state)
    }

    @Test fun dossiers() {
        val lib = LocalLibrary("l", index(listOf(file("A/1.mp3", title = "un"), file("A/B/2.mp3", title = "deux"), file("C/3.mp3"), file("4.mp3"))))
        val (folders, tracks) = lib.folder("")
        assertTrue(folders == listOf("A", "C") && tracks.size == 1)
        val (af, at) = lib.folder("A")
        assertTrue(af == listOf("A/B") && at.map { it.title } == listOf("un"))
        assertEquals(2, lib.paths("A").size)
    }

    @Test fun sourceEtPochettes() = runBlocking {
        val idx = index(listOf(file("Alb/01.mp3", title = "t", artist = "a", album = "Alb")))
        idx.folderImages = mapOf("Alb" to "Alb/cover.jpg")
        val src = LocalSource("l", File("/racine"), File("/pochettes"), idx)
        val albums = src.albums(null, null)
        assertEquals(listOf(File("/racine/Alb/cover.jpg").toURI().toString()), src.coverURLs(albums[0].cover!!))
        assertEquals(1, src.tracks(albums[0]).size)
        assertEquals(1, src.search("alb").albums.size)
    }

    @Test fun dossierLieLuParSonAdresse() = runBlocking {
        val idx = index(listOf(file("lie:3/Alb/01.mp3", title = "t", artist = "a", album = "Alb")))
        idx.folderImages = mapOf("lie:3/Alb" to "lie:3/Alb/cover.jpg")
        idx.documents = mapOf("lie:3/Alb/01.mp3" to "content://doc/1", "lie:3/Alb/cover.jpg" to "content://doc/2")
        val src = LocalSource("l", File("/racine"), File("/pochettes"), idx)
        val t = src.tracks(null, null).single()
        assertEquals(StreamSource.Content("content://doc/1"), src.stream(t, StreamQuality.original))
        assertEquals(listOf("content://doc/2"), src.coverURLs(src.albums(null, null)[0].cover!!))
    }

    @Test fun indexEnJSON() {
        val idx = index(listOf(file("A/01 Un.mp3", album = "A")))
        idx.corrections["A/01 Un.mp3"] = LocalCorrection(title = "Un", origin = LocalCorrection.Origin.user)
        idx.decisions["k"] = AlbumDecision(AlbumDecision.State.review, listOf(ReleaseProposal("r", null, "T", "A", 2001, 3, 0.7)), "sig")
        val text = idx.encode()
        assertTrue(text.contains("\"embeddedCover\"").not() && text.contains("\"inferred\"") && text.contains("\"notFound\"").not())
        val back = LocalIndex.decode(text)
        assertEquals(idx.files, back.files)
        assertEquals(idx.corrections, back.corrections)
        assertEquals(AlbumDecision.State.review, back.decisions["k"]?.state)
        assertTrue(LocalIndex.decode("n'importe quoi").isEmpty)
    }
}

class LocalParcoursTest {
    @Test fun scanIncrementalEtFLAC() = runBlocking {
        val root = tempDir("mesfichiers")
        val covers = File(root, ".pochettes")
        try {
            File(root, "Artiste/Album").mkdirs()
            File(root, "Artiste/Album/01 Un.mp3").writeText("x")
            File(root, "Artiste/Album/cover.jpg").writeText("x")
            File(root, "notes.txt").writeText("x")
            // FLAC minimal : STREAMINFO (44,1 kHz, 441 000 échantillons = 10 s) + VORBIS_COMMENT.
            val flac = ByteArrayOutputStream()
            flac.write("fLaC".toByteArray())
            val info = ByteArray(34)
            val rate = 44100; val samples = 441_000
            info[10] = (rate shr 12 and 0xff).toByte(); info[11] = (rate shr 4 and 0xff).toByte(); info[12] = ((rate and 0x0f) shl 4).toByte()
            info[14] = (samples shr 24 and 0xff).toByte(); info[15] = (samples shr 16 and 0xff).toByte()
            info[16] = (samples shr 8 and 0xff).toByte(); info[17] = (samples and 0xff).toByte()
            flac.write(byteArrayOf(0x00, 0, 0, 34)); flac.write(info)
            fun le(n: Int) = byteArrayOf((n and 0xff).toByte(), (n shr 8 and 0xff).toByte(), (n shr 16 and 0xff).toByte(), (n shr 24 and 0xff).toByte())
            val comments = listOf("TITLE=Deux", "ARTIST=Artiste", "ALBUM=Album", "TRACKNUMBER=2/10", "DATE=1999-01-01")
            val vc = ByteArrayOutputStream()
            vc.write(le(3)); vc.write("abc".toByteArray()); vc.write(le(comments.size))
            for (c in comments) { vc.write(le(c.toByteArray().size)); vc.write(c.toByteArray()) }
            flac.write(byteArrayOf(0x84.toByte(), 0, (vc.size() shr 8).toByte(), (vc.size() and 0xff).toByte())); flac.write(vc.toByteArray())
            File(root, "Artiste/Album/02.flac").writeBytes(flac.toByteArray())

            val idx = LocalIndex()
            val reader: LocalTagReader = { LocalTags() to null }
            assertEquals(2, LocalScanner.scan(root, covers, idx, reader = reader))
            val f = idx.files["Artiste/Album/02.flac"]!!
            assertTrue(f.tags.toString(), f.tags.title == "Deux" && f.tags.track == 2 && f.tags.duration == 10 && f.tags.year == 1999)
            assertEquals("Un", idx.files["Artiste/Album/01 Un.mp3"]?.tags?.title)
            assertEquals("Artiste/Album/cover.jpg", idx.folderImages["Artiste/Album"])
            assertEquals(0, LocalScanner.scan(root, covers, idx, reader = reader))   // rien de changé
            File(root, "Artiste/Album/01 Un.mp3").delete()
            LocalScanner.scan(root, covers, idx, reader = reader)
            assertEquals(1, idx.files.size)
        } finally { root.deleteRecursively() }
    }

    @Test fun pochetteIntegreeEtDossierLie() = runBlocking {
        val covers = tempDir("pochettes")
        try {
            val picture = ByteArray(500) { it.toByte() }
            val listing = LocalListing(audio = mapOf("lie:0/A/01 Un.mp3" to ListedFile(10, 5.0, "content://x/1"), "lie:0/A/02 Deux.mp3" to ListedFile(10, 5.0, "content://x/2")))
            val idx = LocalIndex()
            LocalScanner.scan(listing, covers, idx, { null }, { LocalTags(album = "A") to picture })
            val name = idx.files["lie:0/A/01 Un.mp3"]?.embeddedCover
            assertNotNull(name)
            assertEquals(name, idx.files["lie:0/A/02 Deux.mp3"]?.embeddedCover)
            assertEquals(1, covers.listFiles()!!.size)                        // une seule copie par album
            assertEquals("content://x/2", idx.documents["lie:0/A/02 Deux.mp3"])
            LocalScanner.cleanCovers(covers, LocalIndex())
            assertEquals(0, covers.listFiles()!!.size)
        } finally { covers.deleteRecursively() }
    }
}

class TransfertWifiTest {
    private fun core(root: File, free: Long = 10_000_000_000) = TransferCore(root, "<html>".toByteArray(), "Android", code = "1234", freeSpace = { free })
    private fun head(s: String) = HTTPHead.parse(s.toByteArray())!!

    @Test fun analyse() {
        val h = head("PUT /api/fichiers/Mon%20Album/01%20%C3%89t%C3%A9.mp3?x=1 HTTP/1.1\r\nHost: a\r\nContent-Length: 12\r\nCookie: a=b; cp=xyz")
        assertTrue(h.method == "PUT" && h.path == "/api/fichiers/Mon Album/01 Été.mp3" && h.contentLength == 12L)
        assertEquals("a=b; cp=xyz", h.headers["cookie"])
        assertEquals(24, HTTPHead.headerEnd("GET / HTTP/1.1\r\nA: b\r\n\r\nreste".toByteArray()))
        assertNull(HTTPHead.parse("GET /%ZZ HTTP/1.1".toByteArray()))
        assertNull(HTTPHead.parse("GET / HTTP/1.1\r\nsans deux-points".toByteArray()))
    }

    @Test fun codeEtEnvoi() {
        val root = tempDir("transfert")
        try {
            val c = core(root)
            assertEquals(200, c.respond(head("GET / HTTP/1.1")).status)
            assertEquals(401, c.respond(head("GET /api/fichiers HTTP/1.1")).status)
            assertEquals(403, c.respond(head("POST /api/code HTTP/1.1"), """{"code":"0000"}""".toByteArray()).status)
            val ok = c.respond(head("POST /api/code HTTP/1.1"), """{"code":"1234"}""".toByteArray())
            assertEquals(200, ok.status)
            val cookie = ok.headers["Set-Cookie"]!!.split(";").first()
            assertEquals(200, c.respond(head("GET /api/info HTTP/1.1\r\nCookie: $cookie")).status)

            // Chemins dangereux et formats refusés.
            for (bad in listOf("/api/fichiers/..%2F..%2Fx.mp3", "/api/fichiers/a/../x.mp3", "/api/fichiers/.cache/x.mp3")) {
                val r = c.beginUpload(head("PUT $bad HTTP/1.1\r\nCookie: $cookie\r\nContent-Length: 1"))
                if (r !is TransferCore.Start.Refused) { fail("accepté : $bad"); return }
                assertEquals(400, r.response.status)
            }
            assertEquals(415, (c.beginUpload(head("PUT /api/fichiers/a.exe HTTP/1.1\r\nCookie: $cookie\r\nContent-Length: 1")) as TransferCore.Start.Refused).response.status)
            // Autre écran : autre session.
            assertEquals(401, (core(root, free = 1000).beginUpload(head("PUT /api/fichiers/a.mp3 HTTP/1.1\r\nCookie: $cookie\r\nContent-Length: 1")) as TransferCore.Start.Refused).response.status)
            assertEquals(411, (c.beginUpload(head("PUT /api/fichiers/a.mp3 HTTP/1.1\r\nCookie: $cookie")) as TransferCore.Start.Refused).response.status)
            val small = TransferCore(root, ByteArray(0), "Android", code = "1234", freeSpace = { 1000 })
            val ck = small.respond(head("POST /api/code HTTP/1.1"), """{"code":1234}""".toByteArray()).headers["Set-Cookie"]!!.split(";").first()
            assertEquals(507, (small.beginUpload(head("PUT /api/fichiers/a.mp3 HTTP/1.1\r\nCookie: $ck\r\nContent-Length: 1")) as TransferCore.Start.Refused).response.status)

            // Envoi complet.
            val up = (c.beginUpload(head("PUT /api/fichiers/Album/01.mp3 HTTP/1.1\r\nCookie: $cookie\r\nContent-Length: 3")) as TransferCore.Start.Accepted).upload
            up.temporary.writeText("abc")
            assertEquals(201, c.finishUpload(up, 3).status)
            assertTrue(File(root, "Album/01.mp3").exists())
            assertEquals(1, c.listing().size)
            assertEquals(204, c.respond(head("DELETE /api/fichiers/Album HTTP/1.1\r\nCookie: $cookie")).status)
            assertTrue(c.listing().isEmpty())
        } finally { root.deleteRecursively() }
    }

    @Test fun tropDEssais() {
        val c = core(File(System.getProperty("java.io.tmpdir")))
        repeat(4) { assertEquals(403, c.respond(head("POST /api/code HTTP/1.1"), """{"code":"9"}""".toByteArray()).status) }
        assertEquals(429, c.respond(head("POST /api/code HTTP/1.1"), """{"code":"9"}""".toByteArray()).status)
        assertEquals(429, c.respond(head("POST /api/code HTTP/1.1"), """{"code":"1234"}""".toByteArray()).status)
    }

    /** Serveur réel sur la boucle locale : page, code, envoi en flux, liste, chemin refusé, suppression, arrêt. */
    @Test fun serveurDeBoutEnBout() {
        val root = tempDir("transfert-serveur")
        val changes = mutableListOf<String>()
        val server = TransferServer(core(root).also { it.onChange = { p -> synchronized(changes) { changes += p } } })
        try {
            val port = server.start(0)
            val base = "http://127.0.0.1:$port"
            fun call(method: String, path: String, body: ByteArray? = null, cookie: String? = null): Triple<Int, String, HttpURLConnection> {
                val c = java.net.URI(base + path).toURL().openConnection() as HttpURLConnection
                c.requestMethod = method
                cookie?.let { c.setRequestProperty("Cookie", it) }
                if (body != null) { c.doOutput = true; c.setFixedLengthStreamingMode(body.size); c.outputStream.use { it.write(body) } }
                val code = c.responseCode
                val text = (if (code < 400) c.inputStream else c.errorStream)?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
                return Triple(code, text, c)
            }
            val (pageCode, page, _) = call("GET", "/")
            assertTrue(pageCode == 200 && page == "<html>")
            assertEquals(401, call("GET", "/api/fichiers").first)
            val (codeStatus, _, conn) = call("POST", "/api/code", """{"code":"1234"}""".toByteArray())
            assertEquals(200, codeStatus)
            val cookie = conn.getHeaderField("Set-Cookie").split(";").first()
            // Envoi de 300 Ko (plusieurs paquets).
            val data = ByteArray(300_000) { (it % 251).toByte() }
            assertEquals(201, call("PUT", "/api/fichiers/Mon%20Album/01%20%C3%89t%C3%A9.mp3", data, cookie).first)
            assertTrue(File(root, "Mon Album/01 Été.mp3").readBytes().contentEquals(data))
            assertTrue(File(root, "Mon Album").listFiles()!!.none { it.name.endsWith(".part") })
            val (listCode, list, _) = call("GET", "/api/fichiers", cookie = cookie)
            assertTrue(listCode == 200 && list.contains("Mon Album/01 Été.mp3") && list.contains("\"taille\":300000"))
            // Chemin « ../ » envoyé tel quel (sans normalisation du client).
            Socket("127.0.0.1", port).use { s ->
                s.getOutputStream().write("PUT /api/fichiers/../x.mp3 HTTP/1.1\r\nHost: a\r\nCookie: $cookie\r\nContent-Length: 1\r\n\r\nx".toByteArray())
                val answer = s.getInputStream().readBytes().toString(Charsets.UTF_8)
                assertTrue(answer, answer.startsWith("HTTP/1.1 400"))
            }
            assertEquals(204, call("DELETE", "/api/fichiers/Mon%20Album", cookie = cookie).first)
            assertFalse(File(root, "Mon Album").exists())
            assertEquals(listOf("Mon Album/01 Été.mp3", "Mon Album"), synchronized(changes) { changes.toList() })
        } finally {
            server.stop()
            root.deleteRecursively()
        }
        assertFalse(server.running)
    }
}

class MetadonneesTest {
    private fun release(id: String, title: String, artist: String, tracks: List<Pair<String, Int>>, status: String = "Official") =
        MBRelease(id, title, artist, "art-$id", 2001, tracks.size, "rg-$id", "Album", status = status, genres = listOf("electronic"),
            tracks = tracks.mapIndexed { i, (t, l) -> MBTrack(t, artist, l, i + 1, 1) })

    private val discovery = listOf("One More Time" to 320, "Aerodynamic" to 212, "Digital Love" to 301, "Harder, Better, Faster, Stronger" to 224)

    private fun query(titles: List<Pair<String, Int>>, album: String = "Discovery", artist: String = "Daft Punk") =
        AlbumQuery(artist, album, titles.mapIndexed { i, (t, d) -> AlbumQuery.Item("D/$i.mp3", t, artist, d) })

    @Test fun ressemblance() {
        assertEquals(1.0, Similarity.ratio("The Beatles", "beatles"), 0.0)
        assertTrue(Similarity.ratio("Abbey Road", "Abbey Road (Remastered)") >= 0.9)
        assertTrue(Similarity.ratio("Discovery", "Homework") < 0.4)
    }

    @Test fun albumSur() {
        val q = query(listOf("one more time" to 321, "Aerodynamic" to 211, "digital love" to 300, "Harder Better Faster Stronger" to 226))
        val o = Matcher.decide(q, listOf(release("r1", "Discovery", "Daft Punk", discovery)))
        if (o !is Matcher.Outcome.Sure) { fail("non reconnu"); return }
        val files = q.items.associate { it.path to file(it.path, title = it.title, artist = "Daft Punk", album = "Discovery", duration = it.duration) }
        val c = Matcher.corrections(q, o.release, files)
        assertEquals("One More Time", c["D/0.mp3"]?.title)
        assertEquals("Harder, Better, Faster, Stronger", c["D/3.mp3"]?.title)
        assertEquals(3, c["D/2.mp3"]?.track)
        assertTrue(c["D/0.mp3"]?.genre == "Electronic" && c["D/0.mp3"]?.year == 2001 && c["D/0.mp3"]?.releaseID == "r1")
    }

    @Test fun albumDouteuxOuAbsent() {
        // Mauvaises durées et une piste en moins : à vérifier.
        val q = query(listOf("One More Time" to 400, "Aerodynamic" to 100, "Digital Love" to 500))
        val o = Matcher.decide(q, listOf(release("r1", "Discovery", "Daft Punk", discovery)))
        if (o !is Matcher.Outcome.Review) { fail("pas à vérifier"); return }
        assertEquals("r1", o.proposals.first().releaseID)
        // Rien de proche.
        val other = release("r2", "Homework", "Daft Punk", listOf("Revolution 909" to 326, "Da Funk" to 328))
        assertTrue(Matcher.decide(query(listOf("Titre" to 100), album = "Mon album", artist = "Moi"), listOf(other)) is Matcher.Outcome.None)
    }

    @Test fun titreGardeSiTresDifferent() {
        val q = query(discovery)
        val files = q.items.mapIndexed { i, it -> it.path to file(it.path, title = if (i == 1) "Mon titre perso" else it.title, artist = "Daft Punk", album = "Discovery") }.toMap()
        val c = Matcher.corrections(q, release("r1", "Discovery", "Daft Punk", discovery), files)
        assertNull(c["D/1.mp3"]?.title)
    }

    @Test fun lectureMusicBrainz() {
        val json = """
        {"id":"rel","title":"Discovery","date":"2001-03-12","status":"Official",
         "artist-credit":[{"name":"Daft Punk","joinphrase":"","artist":{"id":"dp"}}],
         "release-group":{"id":"rg","primary-type":"Album","secondary-types":[]},
         "genres":[{"name":"house","count":3},{"name":"electronic","count":9}],
         "media":[{"position":1,"track-count":2,"tracks":[
            {"position":1,"title":"One More Time","length":320357},
            {"position":2,"title":"Aerodynamic","length":212000,"artist-credit":[{"name":"Daft Punk","joinphrase":" feat. "},{"name":"X"}]}]}]}
        """
        val r = MBParse.release(parseObject(json))
        assertTrue(r.title == "Discovery" && r.artist == "Daft Punk" && r.artistID == "dp" && r.year == 2001)
        assertTrue(r.trackCount == 2 && r.tracks[0].length == 320 && r.tracks[1].artist == "Daft Punk feat. X")
        assertTrue(r.genres.first() == "electronic" && r.releaseGroupID == "rg" && r.primaryType == "Album" && r.status == "Official")
    }

    @Test fun titreIsole() {
        val recs = parseObject("""{"recordings":[{"title":"Feeling Good","length":171000,"artist-credit":[{"name":"Nina Simone"}],
            "releases":[{"id":"comp","title":"Best Of","status":"Official","date":"1990","release-group":{"primary-type":"Album","secondary-types":["Compilation"]},
                         "media":[{"position":1,"track":[{"number":"7"}]}]},
                        {"id":"orig","title":"I Put a Spell on You","status":"Official","date":"1965","release-group":{"primary-type":"Album"},
                         "media":[{"position":1,"track":[{"number":"4"}]}]}]}]}""").objects("recordings")
        val (t, r) = Matcher.pickRecording(AlbumQuery.Item("x.mp3", "Feeling Good", "Nina Simone", 171), recs)!!
        assertTrue(r.id == "orig" && t.position == 4 && r.year == 1965)
        assertNull(Matcher.pickRecording(AlbumQuery.Item("x.mp3", "Autre chose", "Personne", 30), recs))
    }

    @Test fun requeteEtLimite() = runBlocking {
        val u = MetadataClient.mbURL("release", mapOf("query" to "release:\"AC/DC + 1\"", "limit" to "10"))
        assertTrue(u, u.contains("%2B") && u.contains("fmt=json"))
        assertEquals("\"AC\\/DC\"", MetadataClient.lucene("AC/DC"))
        val limiter = RateLimiter(200)
        val start = System.currentTimeMillis()
        repeat(3) { limiter.wait() }
        assertTrue(System.currentTimeMillis() - start >= 380)
    }

    @Test fun traitementComplet() = runBlocking {
        // Faux services : recherche → 1 sortie, détail → titres, pochette → image, artiste → pas de photo.
        val detail = """
        {"id":"r1","title":"Discovery","date":"2001","status":"Official","artist-credit":[{"name":"Daft Punk","artist":{"id":"dp"}}],
         "release-group":{"id":"rg","primary-type":"Album"},"media":[{"position":1,"tracks":[
         {"position":1,"title":"One More Time","length":320000},{"position":2,"title":"Aerodynamic","length":212000}]}]}
        """
        val search = """{"releases":[{"id":"r1","title":"Discovery","track-count":2,"artist-credit":[{"name":"Daft Punk"}]}]}"""
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte()) + ByteArray(2000) { 1 }
        val asked = mutableListOf<String>()
        val client = MetadataClient(0.0) { url, headers ->
            assertEquals(MetadataClient.userAgent, headers["User-Agent"])
            asked += url
            when {
                url.contains("/ws/2/release?") -> search.toByteArray() to 200
                url.contains("/ws/2/release/r1") -> detail.toByteArray() to 200
                url.contains("coverartarchive.org/release/r1") -> jpeg to 200
                url.contains("/ws/2/artist/dp") -> "{}".toByteArray() to 200
                else -> ByteArray(0) to 404
            }
        }
        val idx = index(listOf(file("Daft Punk/Discovery/01 one more time.mp3", duration = 321), file("Daft Punk/Discovery/02 aerodynamic.mp3", duration = 212)))
        val lib = LocalLibrary("l", idx)
        assertEquals(1, MetadataEnricher.pending(lib).size)
        val r = MetadataEnricher(client).process(lib.rawAlbums[0], idx)
        assertEquals(AlbumDecision.State.applied, r.decision.state)
        assertEquals(listOf("Aerodynamic", "One More Time"), r.corrections.values.mapNotNull { it.title }.sorted())
        assertTrue(r.cover.contentEquals(jpeg))
        assertTrue(r.artistPhoto?.first == normalizeName("Daft Punk") && r.artistPhoto?.second == null)
        assertTrue(asked.none { it.contains("itunes") })

        val dir = tempDir("pochettes")
        try {
            val stored = idx.snapshot()
            stored.store(r, lib.rawAlbums[0], dir)
            val after = LocalLibrary("l", stored)
            assertTrue(after.albums[0].cover?.startsWith("c:") == true)
            assertTrue(MetadataEnricher.pending(after).isEmpty())
            assertEquals("", stored.artistPhotos[normalizeName("Daft Punk")])
            assertEquals("One More Time", after.tracks(after.albums[0])[0].title)
        } finally { dir.deleteRecursively() }
    }
}
