import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ClassicPodCore

// « Mes fichiers » : chemins, déduction des tags, regroupement, transfert Wi-Fi, reconnaissance MusicBrainz.

private func file(_ path: String, title: String = "", artist: String = "", albumArtist: String = "", album: String = "",
                  track: Int = 0, duration: Int = 200, genre: String = "") -> LocalFile {
    var t = LocalTags()
    t.title = title; t.artist = artist; t.albumArtist = albumArtist; t.album = album; t.track = track; t.duration = duration; t.genre = genre
    var f = LocalFile(path: path, size: 1000, modified: 1, tags: t)
    f.inferred = PathTags.fill(&f.tags, path: path)
    return f
}

private func index(_ files: [LocalFile]) -> LocalIndex {
    var i = LocalIndex()
    for f in files { i.files[f.path] = f }
    return i
}

@Suite struct LocalPathTests {
    @Test func cheminsSurs() {
        #expect(safeRelativePath("Album/01 Titre.mp3") == "Album/01 Titre.mp3")
        #expect(safeRelativePath("../etc/passwd") == nil)
        #expect(safeRelativePath("a/../b.mp3") == nil)
        #expect(safeRelativePath("/abs.mp3") == nil)
        #expect(safeRelativePath("a//b.mp3") == nil)
        #expect(safeRelativePath("a\\b.mp3") == nil)
        #expect(safeRelativePath("a/\u{0}b.mp3") == nil)
        #expect(safeRelativePath("") == nil)
        #expect(safeRelativePath("Été/Chanson.mp3") == "Été/Chanson.mp3")
    }

    @Test func formats() {
        #expect(LocalFormats.isAudio("a/B.FLAC"))
        #expect(!LocalFormats.isAudio("a/b.ogg"))
        #expect(LocalFormats.isAudio("a/b.ogg", formats: LocalFormats.android))
    }

    @Test func deductionDuChemin() {
        var t = LocalTags()
        let inf = PathTags.fill(&t, path: "Daft Punk/Discovery/03 - Digital Love.mp3")
        #expect(t.title == "Digital Love" && t.track == 3 && t.album == "Discovery" && t.artist == "Daft Punk")
        #expect(inf == ["title", "track", "album", "artist"])

        var u = LocalTags()
        PathTags.fill(&u, path: "Divers/Nina Simone - Feeling Good.m4a")
        #expect(u.artist == "Nina Simone" && u.title == "Feeling Good" && u.album == "Divers")

        var v = LocalTags()
        PathTags.fill(&v, path: "Pink Floyd - The Wall/CD2/1-05 Comfortably Numb.flac")
        #expect(v.album == "The Wall" && v.artist == "Pink Floyd" && v.disc == 1 && v.track == 5 && v.title == "Comfortably Numb")

        var w = LocalTags(); w.title = "Vrai titre"; w.artist = "Vrai artiste"
        let inf2 = PathTags.fill(&w, path: "x/y/01 autre.mp3")
        #expect(w.title == "Vrai titre" && w.artist == "Vrai artiste" && !inf2.contains("title"))
    }

    @Test func artistePrincipal() {
        #expect(primaryArtist("Daft Punk feat. Pharrell Williams") == "Daft Punk")
        #expect(primaryArtist("Eminem ft. Rihanna") == "Eminem")
        #expect(primaryArtist("David Guetta (feat. Sia)") == "David Guetta")
        #expect(primaryArtist("Simon & Garfunkel") == "Simon & Garfunkel")
        #expect(normalizeName("The Beatles") == normalizeName("beatles, the"))
        #expect(normalizeName("Beyoncé") == normalizeName("BEYONCE"))
    }
}

@Suite struct LocalLibraryTests {
    @Test func regroupementEtFeat() {
        let lib = LocalLibrary(sourceID: "local", index: index([
            file("RAM/01.mp3", title: "Give Life Back to Music", artist: "Daft Punk", album: "Random Access Memories", track: 1),
            file("RAM/08.mp3", title: "Get Lucky", artist: "Daft Punk feat. Pharrell Williams", album: "Random Access Memories", track: 8),
            file("RAM/02.mp3", title: "The Game of Love", artist: "daft punk", album: "Random Access Memories", track: 2),
        ]))
        #expect(lib.albums.count == 1)
        let a = lib.albums[0]
        #expect(a.artist == "Daft Punk")
        #expect(a.entries.map(\.track) == [1, 2, 8])
        #expect(lib.artists.map(\.name) == ["Daft Punk"])
        let k = lib.artists[0].id.raw
        #expect(lib.tracks(artist: k, genre: nil).count == 3)
    }

    @Test func compilationEtDisques() {
        let lib = LocalLibrary(sourceID: "local", index: index([
            file("Hits/01.mp3", title: "A", artist: "Un", album: "Hits 2020"),
            file("Hits/02.mp3", title: "B", artist: "Deux", album: "Hits 2020"),
            file("Hits/03.mp3", title: "C", artist: "Trois", album: "Hits 2020"),
            file("Wall/CD1/01.mp3", title: "In the Flesh?", artist: "Pink Floyd", album: "The Wall"),
            file("Wall/CD2/01.mp3", title: "Hey You", artist: "Pink Floyd", album: "The Wall"),
        ]))
        #expect(lib.albums.count == 2)
        #expect(lib.albums.first { $0.title == "Hits 2020" }?.artist == LocalLibrary.variousArtists)
        #expect(lib.albums.first { $0.title == "The Wall" }?.entries.count == 2)
    }

    @Test func correctionsPrioritairesEtCleStable() {
        var idx = index([file("x/01.mp3", title: "get lucky", artist: "daft punk", album: "ram")])
        let before = LocalLibrary(sourceID: "l", index: idx)
        var c = LocalCorrection(); c.title = "Get Lucky"; c.album = "Random Access Memories"; c.albumArtist = "Daft Punk"; c.cover = "abc.img"
        idx.corrections["x/01.mp3"] = c
        let lib = LocalLibrary(sourceID: "l", index: idx)
        #expect(lib.albums[0].title == "Random Access Memories")
        #expect(lib.albums[0].key == before.albums[0].key)          // décisions gardées après correction
        #expect(lib.tracks(of: lib.albums[0])[0].title == "Get Lucky")
        #expect(lib.albums[0].cover == "c:abc.img")
        idx.revert(album: lib.albums[0].key, paths: ["x/01.mp3"])
        #expect(LocalLibrary(sourceID: "l", index: idx).albums[0].title == "ram")
        #expect(idx.decisions[lib.albums[0].key]?.state == .kept)
    }

    @Test func dossiers() {
        let lib = LocalLibrary(sourceID: "l", index: index([
            file("A/1.mp3", title: "un"), file("A/B/2.mp3", title: "deux"), file("C/3.mp3"), file("4.mp3"),
        ]))
        let root = lib.folder("")
        #expect(root.folders == ["A", "C"] && root.tracks.count == 1)
        let a = lib.folder("A")
        #expect(a.folders == ["A/B"] && a.tracks.map(\.title) == ["un"])
        #expect(lib.paths(inFolder: "A").count == 2)
    }

    @Test func sourceEtPochettes() async throws {
        var idx = index([file("Alb/01.mp3", title: "t", artist: "a", album: "Alb")])
        idx.folderImages = ["Alb": "Alb/cover.jpg"]
        let src = LocalSource(id: "l", root: URL(fileURLWithPath: "/racine"), coversDir: URL(fileURLWithPath: "/pochettes"), index: idx)
        let albums = try await src.albums(artist: nil, genre: nil)
        let urls = await src.coverURLs(albums[0].cover!)
        #expect(urls == [URL(fileURLWithPath: "/racine/Alb/cover.jpg")])
        #expect(try await src.tracks(album: albums[0]).count == 1)
        #expect(try await src.search("alb").albums.count == 1)
    }
}

@Suite struct LocalScanTests {
    @Test func scanIncrementalEtFLAC() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mesfichiers-\(UUID().uuidString)")
        let covers = root.appendingPathComponent(".pochettes")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Artiste/Album"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("x".utf8).write(to: root.appendingPathComponent("Artiste/Album/01 Un.mp3"))
        try Data("x".utf8).write(to: root.appendingPathComponent("Artiste/Album/cover.jpg"))
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        // FLAC minimal : STREAMINFO (44,1 kHz, 441 000 échantillons = 10 s) + VORBIS_COMMENT.
        var flac = Data("fLaC".utf8)
        var info = [UInt8](repeating: 0, count: 34)
        let rate = 44100, samples = 441_000
        info[10] = UInt8(rate >> 12 & 0xff); info[11] = UInt8(rate >> 4 & 0xff); info[12] = UInt8((rate & 0x0f) << 4)
        info[14] = UInt8(samples >> 24 & 0xff); info[15] = UInt8(samples >> 16 & 0xff); info[16] = UInt8(samples >> 8 & 0xff); info[17] = UInt8(samples & 0xff)
        flac += Data([0x00, 0, 0, 34]) + Data(info)
        func le(_ n: Int) -> Data { Data([UInt8(n & 0xff), UInt8(n >> 8 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 24 & 0xff)]) }
        let comments = ["TITLE=Deux", "ARTIST=Artiste", "ALBUM=Album", "TRACKNUMBER=2/10", "DATE=1999-01-01"]
        var vc = le(3) + Data("abc".utf8) + le(comments.count)
        for c in comments { vc += le(c.utf8.count) + Data(c.utf8) }
        flac += Data([0x84, 0, UInt8(vc.count >> 8), UInt8(vc.count & 0xff)]) + vc
        try flac.write(to: root.appendingPathComponent("Artiste/Album/02.flac"))

        var idx = LocalIndex()
        let reader: LocalScanner.Reader = { _ in (LocalTags(), nil) }
        let n = await LocalScanner.scan(root: root, coversDir: covers, index: &idx, reader: reader)
        #expect(n == 2)
        let f = try #require(idx.files["Artiste/Album/02.flac"])
        #expect(f.tags.title == "Deux" && f.tags.track == 2 && f.tags.duration == 10 && f.tags.year == 1999)
        #expect(idx.files["Artiste/Album/01 Un.mp3"]?.tags.title == "Un")
        #expect(idx.folderImages["Artiste/Album"] == "Artiste/Album/cover.jpg")
        #expect(await LocalScanner.scan(root: root, coversDir: covers, index: &idx, reader: reader) == 0)   // rien de changé
        try FileManager.default.removeItem(at: root.appendingPathComponent("Artiste/Album/01 Un.mp3"))
        await LocalScanner.scan(root: root, coversDir: covers, index: &idx, reader: reader)
        #expect(idx.files.count == 1)
    }
}

@Suite struct WifiTransferTests {
    func core(_ root: URL, free: Int64 = 10_000_000_000) -> TransferCore {
        TransferCore(root: root, page: Data("<html>".utf8), device: "iPhone", code: "1234", freeSpace: { free })
    }
    func head(_ s: String) -> HTTPHead { HTTPHead.parse(Data(s.utf8))! }

    @Test func analyse() {
        let h = head("PUT /api/fichiers/Mon%20Album/01%20%C3%89t%C3%A9.mp3?x=1 HTTP/1.1\r\nHost: a\r\nContent-Length: 12\r\nCookie: a=b; cp=xyz")
        #expect(h.method == "PUT" && h.path == "/api/fichiers/Mon Album/01 Été.mp3" && h.contentLength == 12)
        #expect(h.headers["cookie"] == "a=b; cp=xyz")
        #expect(HTTPHead.headerEnd(Data("GET / HTTP/1.1\r\nA: b\r\n\r\nreste".utf8)) == 24)
    }

    @Test func codeEtEnvoi() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("transfert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let c = core(root)
        #expect(c.respond(head("GET / HTTP/1.1")).status == 200)
        #expect(c.respond(head("GET /api/fichiers HTTP/1.1")).status == 401)
        #expect(c.respond(head("POST /api/code HTTP/1.1"), body: Data(#"{"code":"0000"}"#.utf8)).status == 403)
        let ok = c.respond(head("POST /api/code HTTP/1.1"), body: Data(#"{"code":"1234"}"#.utf8))
        #expect(ok.status == 200)
        let cookie = try #require(ok.headers["Set-Cookie"]?.split(separator: ";").first.map(String.init))
        #expect(c.respond(head("GET /api/info HTTP/1.1\r\nCookie: \(cookie)")).status == 200)

        // Chemins dangereux et formats refusés.
        for bad in ["/api/fichiers/..%2F..%2Fx.mp3", "/api/fichiers/a/../x.mp3", "/api/fichiers/.cache/x.mp3"] {
            guard case .failure(let r) = c.beginUpload(head("PUT \(bad) HTTP/1.1\r\nCookie: \(cookie)\r\nContent-Length: 1")) else {
                Issue.record("accepté : \(bad)"); continue
            }
            #expect(r.status == 400)
        }
        if case .failure(let r) = c.beginUpload(head("PUT /api/fichiers/a.exe HTTP/1.1\r\nCookie: \(cookie)\r\nContent-Length: 1")) { #expect(r.status == 415) }
        if case .failure(let r) = core(root, free: 1000).beginUpload(head("PUT /api/fichiers/a.mp3 HTTP/1.1\r\nCookie: \(cookie)\r\nContent-Length: 1")) {
            #expect(r.status == 401)        // autre écran : autre session
        }

        // Envoi complet.
        guard case .success(let up) = c.beginUpload(head("PUT /api/fichiers/Album/01.mp3 HTTP/1.1\r\nCookie: \(cookie)\r\nContent-Length: 3")) else {
            Issue.record("envoi refusé"); return
        }
        try Data("abc".utf8).write(to: up.temporary)
        #expect(c.finishUpload(up, received: 3).status == 201)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Album/01.mp3").path))
        #expect(c.listing().count == 1)
        #expect(c.respond(head("DELETE /api/fichiers/Album HTTP/1.1\r\nCookie: \(cookie)")).status == 204)
        #expect(c.listing().isEmpty)
    }

    @Test func tropDEssais() {
        let c = core(FileManager.default.temporaryDirectory)
        for _ in 0..<4 { #expect(c.respond(head("POST /api/code HTTP/1.1"), body: Data(#"{"code":"9"}"#.utf8)).status == 403) }
        #expect(c.respond(head("POST /api/code HTTP/1.1"), body: Data(#"{"code":"9"}"#.utf8)).status == 429)
        #expect(c.respond(head("POST /api/code HTTP/1.1"), body: Data(#"{"code":"1234"}"#.utf8)).status == 429)
    }
}

@Suite struct MetadataTests {
    func release(_ id: String, _ title: String, _ artist: String, _ tracks: [(String, Int)], status: String = "Official") -> MBRelease {
        MBRelease(id: id, title: title, artist: artist, artistID: "art-" + id, year: 2001, trackCount: tracks.count, releaseGroupID: "rg-" + id,
                  primaryType: "Album", status: status, genres: ["electronic"],
                  tracks: tracks.enumerated().map { MBTrack(title: $1.0, artist: artist, length: $1.1, position: $0 + 1, disc: 1) })
    }

    let discovery: [(String, Int)] = [("One More Time", 320), ("Aerodynamic", 212), ("Digital Love", 301), ("Harder, Better, Faster, Stronger", 224)]

    func query(_ titles: [(String, Int)], album: String = "Discovery", artist: String = "Daft Punk") -> AlbumQuery {
        AlbumQuery(artist: artist, album: album, items: titles.enumerated().map { AlbumQuery.Item(path: "D/\($0).mp3", title: $1.0, artist: artist, duration: $1.1) })
    }

    @Test func ressemblance() {
        #expect(Similarity.ratio("The Beatles", "beatles") == 1)
        #expect(Similarity.ratio("Abbey Road", "Abbey Road (Remastered)") >= 0.9)
        #expect(Similarity.ratio("Discovery", "Homework") < 0.4)
    }

    @Test func albumSur() {
        let q = query([("one more time", 321), ("Aerodynamic", 211), ("digital love", 300), ("Harder Better Faster Stronger", 226)])
        guard case .sure(let r) = Matcher.decide(q, [release("r1", "Discovery", "Daft Punk", discovery)]) else { Issue.record("non reconnu"); return }
        var files: [String: LocalFile] = [:]
        for it in q.items { files[it.path] = file(it.path, title: it.title, artist: "Daft Punk", album: "Discovery", duration: it.duration) }
        let c = Matcher.corrections(q, r, files: files)
        #expect(c["D/0.mp3"]?.title == "One More Time")
        #expect(c["D/3.mp3"]?.title == "Harder, Better, Faster, Stronger")
        #expect(c["D/2.mp3"]?.track == 3)
        #expect(c["D/0.mp3"]?.genre == "Electronic" && c["D/0.mp3"]?.year == 2001 && c["D/0.mp3"]?.releaseID == "r1")
    }

    @Test func albumDouteuxOuAbsent() {
        // Mauvaises durées et une piste en moins : à vérifier.
        let q = query([("One More Time", 400), ("Aerodynamic", 100), ("Digital Love", 500)])
        guard case .review(let p) = Matcher.decide(q, [release("r1", "Discovery", "Daft Punk", discovery)]) else { Issue.record("pas à vérifier"); return }
        #expect(p.first?.releaseID == "r1")
        // Rien de proche.
        let other = release("r2", "Homework", "Daft Punk", [("Revolution 909", 326), ("Da Funk", 328)])
        if case .none = Matcher.decide(query([("Titre", 100)], album: "Mon album", artist: "Moi"), [other]) {} else { Issue.record("trouvé à tort") }
    }

    @Test func titreGardeSiTresDifferent() {
        let q = query(discovery.map { ($0.0, $0.1) })
        var files: [String: LocalFile] = [:]
        for (i, it) in q.items.enumerated() { files[it.path] = file(it.path, title: i == 1 ? "Mon titre perso" : it.title, artist: "Daft Punk", album: "Discovery") }
        let c = Matcher.corrections(q, release("r1", "Discovery", "Daft Punk", discovery), files: files)
        #expect(c["D/1.mp3"]?.title == nil)
    }

    @Test func lectureMusicBrainz() throws {
        let json = """
        {"id":"rel","title":"Discovery","date":"2001-03-12","status":"Official",
         "artist-credit":[{"name":"Daft Punk","joinphrase":"","artist":{"id":"dp"}}],
         "release-group":{"id":"rg","primary-type":"Album","secondary-types":[]},
         "genres":[{"name":"house","count":3},{"name":"electronic","count":9}],
         "media":[{"position":1,"track-count":2,"tracks":[
            {"position":1,"title":"One More Time","length":320357},
            {"position":2,"title":"Aerodynamic","length":212000,"artist-credit":[{"name":"Daft Punk","joinphrase":" feat. "},{"name":"X"}]}]}]}
        """
        let d = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let r = MBParse.release(d)
        #expect(r.title == "Discovery" && r.artist == "Daft Punk" && r.artistID == "dp" && r.year == 2001)
        #expect(r.trackCount == 2 && r.tracks[0].length == 320 && r.tracks[1].artist == "Daft Punk feat. X")
        #expect(r.genres.first == "electronic" && r.releaseGroupID == "rg")
    }

    @Test func requeteEtLimite() async throws {
        let u = MetadataClient.mbURL("release", ["query": "release:\"AC/DC + 1\"", "limit": "10"])
        #expect(u.absoluteString.contains("%2B") && u.absoluteString.contains("fmt=json"))
        #expect(MetadataClient.lucene("AC/DC") == "\"AC\\/DC\"")
        let limiter = RateLimiter(interval: 0.2)
        let start = Date()
        for _ in 0..<3 { await limiter.wait() }
        #expect(Date().timeIntervalSince(start) >= 0.38)
    }

    @Test func traitementComplet() async throws {
        // Faux services : recherche → 1 sortie, détail → titres, pochette → image, artiste → pas de photo.
        let detail = """
        {"id":"r1","title":"Discovery","date":"2001","status":"Official","artist-credit":[{"name":"Daft Punk","artist":{"id":"dp"}}],
         "release-group":{"id":"rg","primary-type":"Album"},"media":[{"position":1,"tracks":[
         {"position":1,"title":"One More Time","length":320000},{"position":2,"title":"Aerodynamic","length":212000}]}]}
        """
        let search = #"{"releases":[{"id":"r1","title":"Discovery","track-count":2,"artist-credit":[{"name":"Daft Punk"}]}]}"#
        let jpeg = Data([0xFF, 0xD8, 0xFF]) + Data(repeating: 1, count: 2000)
        let client = MetadataClient(minInterval: 0) { req in
            let u = req.url!.absoluteString
            #expect(req.value(forHTTPHeaderField: "User-Agent") == MetadataClient.userAgent)
            if u.contains("/ws/2/release?") { return (Data(search.utf8), 200) }
            if u.contains("/ws/2/release/r1") { return (Data(detail.utf8), 200) }
            if u.contains("coverartarchive.org/release/r1") { return (jpeg, 200) }
            if u.contains("/ws/2/artist/dp") { return (Data("{}".utf8), 200) }
            return (Data(), 404)
        }
        let idx = index([file("Daft Punk/Discovery/01 one more time.mp3", duration: 321), file("Daft Punk/Discovery/02 aerodynamic.mp3", duration: 212)])
        let lib = LocalLibrary(sourceID: "l", index: idx)
        #expect(MetadataEnricher.pending(lib).count == 1)
        let r = try await MetadataEnricher(client: client).process(lib.rawAlbums[0], index: idx)
        #expect(r.decision.state == .applied)
        #expect(r.corrections.values.compactMap(\.title).sorted() == ["Aerodynamic", "One More Time"])
        #expect(r.cover == jpeg)
        #expect(r.artistPhoto?.key == normalizeName("Daft Punk") && r.artistPhoto?.data == nil)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pochettes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var stored = idx
        stored.store(r, album: lib.rawAlbums[0], coversDir: dir)
        let after = LocalLibrary(sourceID: "l", index: stored)
        #expect(after.albums[0].cover?.hasPrefix("c:") == true)
        #expect(MetadataEnricher.pending(after).isEmpty)
        #expect(stored.artistPhotos[normalizeName("Daft Punk")] == "")
    }
}
