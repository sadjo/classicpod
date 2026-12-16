import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ClassicPodCore

@Suite struct AdresseTests {
    @Test func ajouteHttps() {
        #expect(AudioStationClient.normalize("audio.exemple.fr/")?.absoluteString == "https://audio.exemple.fr")
    }
    @Test func refuseHttpPublic() {
        #expect(AudioStationClient.normalize("http://audio.exemple.fr") == nil)
    }
    @Test func accepteHttpLocal() {
        #expect(AudioStationClient.normalize("http://192.168.0.10:5000")?.port == 5000)
        #expect(AudioStationClient.normalize("http://synology.local:5000") != nil)
    }
    @Test func refuseNimporteQuoi() {
        #expect(AudioStationClient.normalize("nas") == nil)
        #expect(AudioStationClient.normalize("  ") == nil)
    }
}

@Suite struct DecodageTests {
    let dec: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

    @Test func morceaux() throws {
        let json = """
        {"data":{"offset":0,"total":1,"songs":[{"id":"music_42","title":"Thunderstruck","path":"/music/Deezer/AC_DC - Thunderstruck.mp3",
         "type":"file","additional":{"song_tag":{"album":"The Razors Edge","album_artist":"AC/DC","artist":"AC/DC","genre":"Rock",
         "track":1,"disc":1,"year":1990},"song_audio":{"duration":292,"bitrate":320000,"codec":"mp3","filesize":11700000},
         "song_rating":{"rating":4}}}]},"success":true}
        """
        let env = try dec.decode(Envelope<SongList>.self, from: Data(json.utf8))
        let s = try #require(env.data?.songs.first)
        #expect(s.displayTitle == "Thunderstruck" && s.albumArtist == "AC/DC" && s.duration == 292 && s.rating == 4)
    }

    @Test func erreurSession() throws {
        let env = try dec.decode(Envelope<SongList>.self, from: Data(#"{"error":{"code":119},"success":false}"#.utf8))
        #expect(env.success == false && env.error?.code == 119)
    }

    @Test func codesDeConnexion() {
        #expect(AudioStationError.auth(403) == .otpRequired)
        #expect(AudioStationError.auth(404) == .wrongOTP)
        #expect(AudioStationError.auth(400) == .wrongCredentials)
    }

    @Test func playlist() throws {
        let json = """
        {"data":{"playlists":[{"id":"playlist_shared_normal/12","name":"Coups de cœur","library":"shared","type":"normal",
         "additional":{"songs":[{"id":"music_1","title":"A"},{"id":"music_2","title":"B"}],"songs_total":2}}]},"success":true}
        """
        struct R: Decodable { var playlists: [Playlist] }
        let p = try #require(try dec.decode(Envelope<R>.self, from: Data(json.utf8)).data?.playlists.first)
        #expect(p.isShared && p.songs.map(\.id) == ["music_1", "music_2"] && p.additional?.songsTotal == 2)
    }

    struct SongList: Decodable { var songs: [Song] }
}

@Suite struct UrlTests {
    @Test func flux() async throws {
        let c = AudioStationClient(baseURL: URL(string: "https://audio.exemple.fr")!, sid: "abc")
        // Sans découverte réseau : les chemins par défaut sont utilisés.
        let url = try await c.makeURL(path: "AudioStation/stream.cgi/0.mp3", query: ["id": "music_1", "_sid": "abc", "method": "stream"])
        #expect(url.absoluteString == "https://audio.exemple.fr/webapi/AudioStation/stream.cgi/0.mp3?_sid=abc&id=music_1&method=stream")
    }
    @Test func encodage() {
        #expect(AudioStationClient.formEncode(["a": "é è&=", "b": "x/y"]) == "a=%C3%A9%20%C3%A8%26%3D&b=x%2Fy")
    }
}

@Suite struct ReglagesTests {
    @Test func ordreMemorise() {
        var s = AppSettings()
        #expect(s.order(for: "p1", deezer: false) == .playlist)
        #expect(s.order(for: "d1", deezer: true) == .recents)
        s.setOrder(.recents, for: "p1", deezer: false)
        #expect(s.order(for: "p1", deezer: false) == .recents)
        s.setOrder(.playlist, for: "p1", deezer: false)          // retour au défaut : choix effacé
        #expect(s.playlistOrders["p1"] == nil)
    }
    @Test func vibrationsReprises() throws {
        let ancien = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"haptics":false}"#.utf8))
        #expect(ancien.hapticLevel == .non)
        let defaut = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(defaut.hapticLevel == .moyenne && HapticLevel.forte.next == .non)
    }
    @Test func decodageTolerant() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"style":"moderne","inconnu":1}"#.utf8))
        #expect(s.style == .moderne && s.wheel == 8 && s.serverURL.isEmpty)   // plus d'adresse par défaut
    }
}

@Suite struct ModeleCommunTests {
    let src = AudioStationSource(id: "nas", client: AudioStationClient(baseURL: URL(string: "https://audio.exemple.fr")!))

    @Test func albumAllerRetour() {
        let al = src.albumItem(Album(name: "Discovery", albumArtist: "Daft Punk", year: 2001))
        #expect(al.id.source == "nas")
        #expect(al.artist == "Daft Punk" && al.year == 2001)
        let back = AudioStationSource.album(fromRaw: al.id.raw)
        #expect(back.name == "Discovery" && back.albumArtist == "Daft Punk")
    }
    @Test func titreAudioStation() {
        let s = Song(id: "music_1", title: "One More Time", additional: SongAdditional(
            songTag: SongTag(album: "Discovery", albumArtist: "Daft Punk", artist: "Daft Punk", genre: nil, track: 1, disc: 1, year: nil),
            songAudio: SongAudio(duration: 320, bitrate: nil, codec: nil, container: nil, filesize: nil), songRating: SongRating(rating: 4)))
        let t = src.track(s)
        #expect(t.id.key == "nas|music_1" && t.track == 1 && t.duration == 320 && t.rating == 4)
        #expect(t.cover?.kind == .track)
    }
    @Test func playlistPredefinieNonSupprimable() {
        let p = src.playlistItem(Playlist(id: Playlist.sharedSongsID, name: "Morceaux partagés"))
        #expect(!p.canDelete && p.badge == "SYNO")
    }
    @Test func pochetteIdentite() {
        let a = CoverRef(source: "nas", kind: .album, id: "x", label: "A")
        let b = CoverRef(source: "nas", kind: .album, id: "x", label: "B", url: URL(string: "https://img"))
        #expect(a == b && Set([a, b]).count == 1)
        #expect(CoverRef(source: "dz", kind: .album, id: "x", label: "A") != a)
    }
    @Test func configEnregistrable() throws {
        let c = SourceConfig(kind: .audioStation, name: "NAS", url: "https://audio.exemple.fr", account: "moi")
        let back = try JSONDecoder().decode(SourceConfig.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }
    @Test func titreEnregistrable() throws {
        let t = Track(id: ItemID(source: "nas", raw: "1"), title: "T", duration: 10)
        #expect(try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(t)) == t)
    }
}

@Suite struct MD5Tests {
    @Test func vecteursRFC1321() {
        #expect(MD5.hex("") == "d41d8cd98f00b204e9800998ecf8427e")
        #expect(MD5.hex("abc") == "900150983cd24fb0d6963f7d28e17f72")
        #expect(MD5.hex("message digest") == "f96b697d7cb7938d525a2f31aaf161d0")
        #expect(MD5.hex(String(repeating: "1234567890", count: 8)) == "57edf4a22be3c955ac49da2e2107b67a")
    }
    @Test func jetonSubsonic() {
        // Exemple de la documentation Subsonic : mot de passe « sesame », sel « c19b2d ».
        #expect(MD5.hex("sesame" + "c19b2d") == "26719a1196d2a940705a59634eb18eab")
    }
}

/// Essais contre de vrais serveurs (lancés seulement si les variables d'environnement sont fournies, voir README).
@Suite struct ServeursTests {
    static let env = ProcessInfo.processInfo.environment

    @Test(.enabled(if: env["SUBSONIC_URL"] != nil)) func subsonic() async throws {
        let s = SubsonicSource(id: "nav", baseURL: URL(string: Self.env["SUBSONIC_URL"]!)!, user: Self.env["SUBSONIC_USER"]!, password: Self.env["SUBSONIC_PASS"]!)
        let version = try await s.ping()
        print("Subsonic :", version)
        let artists = try await s.artists()
        let albums = try await s.albums(artist: nil, genre: nil)
        let tracks = try await s.tracks(album: albums[0])
        let all = try await s.tracks(artist: nil, genre: nil)
        let byArtist = try await s.tracks(artist: artists[0], genre: nil)
        let genres = try await s.genres()
        let found = try await s.search(artists[0].name)
        print("Subsonic : \(artists.count) artistes, \(albums.count) albums, \(all.count) titres, \(genres.count) genres, recherche \(found.artists.count)/\(found.tracks.count)")
        #expect(!artists.isEmpty && !albums.isEmpty && !tracks.isEmpty && !all.isEmpty && !byArtist.isEmpty)
        #expect(tracks.allSatisfy { $0.duration > 0 })
        guard case .http(let u, _) = try await s.stream(tracks[0], quality: .mp3_128) else { Issue.record("flux"); return }
        let (data, resp) = try await URLSession.shared.data(from: u)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200 && data.count > 1000)
        let bad = SubsonicSource(id: "x", baseURL: s.baseURL, user: s.user, password: "faux")
        await #expect(throws: SourceError.needsLogin) { _ = try await bad.ping() }
    }

    @Test(.enabled(if: env["JELLYFIN_URL"] != nil)) func jellyfin() async throws {
        let base = URL(string: Self.env["JELLYFIN_URL"]!)!
        let auth = try await JellyfinSource.authenticate(baseURL: base, user: Self.env["JELLYFIN_USER"]!, password: Self.env["JELLYFIN_PASS"]!, deviceID: "essai")
        let j = JellyfinSource(id: "jf", baseURL: base, token: auth.token, userID: auth.userID)
        let artists = try await j.artists()
        let albums = try await j.albums(artist: nil, genre: nil)
        let tracks = try await j.tracks(album: albums[0])
        let all = try await j.tracks(artist: nil, genre: nil)
        let byArtist = try await j.tracks(artist: artists[0], genre: nil)
        let artistAlbums = try await j.albums(artist: artists[0], genre: nil)
        let found = try await j.search(String(artists[0].name.prefix(4)))
        print("Jellyfin : \(artists.count) artistes, \(albums.count) albums, \(all.count) titres, recherche \(found.artists.count)/\(found.albums.count)/\(found.tracks.count)")
        #expect(!artists.isEmpty && !albums.isEmpty && !tracks.isEmpty && !byArtist.isEmpty && !artistAlbums.isEmpty)
        #expect(tracks.allSatisfy { $0.duration > 0 } && tracks.map(\.track) == tracks.map(\.track).sorted())
        guard case .http(let u, _) = try await j.stream(tracks[0], quality: .mp3_128) else { Issue.record("flux"); return }
        let (data, resp) = try await URLSession.shared.data(from: u)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200 && data.count > 1000)
        await #expect(throws: (any Error).self) {
            _ = try await JellyfinSource.authenticate(baseURL: base, user: Self.env["JELLYFIN_USER"]!, password: "faux", deviceID: "essai")
        }
    }
}

@Suite struct ErreursTests {
    @Test func classementReseau() {
        #expect(SourceError.network(URLError(.timedOut)) == .timeout)
        #expect(SourceError.network(URLError(.cannotConnectToHost)) == .unreachable("connexion refusée"))
        #expect(SourceError.network(URLError(.notConnectedToInternet)) == .unreachable("pas de réseau"))
        #expect(SourceError.network(SourceError.needsLogin) == .needsLogin)
        #expect(SourceError.timeout.isNetwork && SourceError.server(502).isNetwork && !SourceError.needsLogin.isNetwork)
    }
    @Test func classementHTTP() {
        #expect(SourceError.http(200) == nil && SourceError.http(206) == nil)
        #expect(SourceError.http(401) == .needsLogin && SourceError.http(503) == .server(503))
    }
    @Test(.enabled(if: ServeursTests.env["SUBSONIC_URL"] != nil)) func serveurArrete() async throws {
        // Port fermé : injoignable (pas « identifiants refusés »).
        let s = SubsonicSource(id: "x", baseURL: URL(string: "http://127.0.0.1:9")!, user: "u", password: "p")
        do { try await s.check(); Issue.record("aurait dû échouer") }
        catch let e as SourceError { #expect(e.isNetwork) }
    }
}

@Suite struct SpotifyTests {
    let src = SpotifySource(id: "sp", auth: SpotifyAuth(clientID: "abc", refreshToken: "r"))

    @Test func adresseDeConnexion() {
        let u = SpotifyAuth.authorizeURL(clientID: "0123456789abcdef0123456789abcdef", challenge: "défi", state: "e1")
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(u.host == "accounts.spotify.com" && q["response_type"] == "code" && q["code_challenge_method"] == "S256")
        // Adresse de retour propre à l'édition (classicpod:// ou classicpod-perso://, pour les deux apps côte à côte).
        #expect(q["redirect_uri"] == SpotifyAuth.appScheme + "://spotify" && SpotifyAuth.appScheme.hasPrefix("classicpod") && q["state"] == "e1" && (q["scope"] ?? "").contains("user-modify-playback-state"))
    }
    @Test func titreEtAlbum() throws {
        let json = #"{"id":"t1","name":"Get Lucky","duration_ms":369000,"track_number":8,"disc_number":1,"artists":[{"name":"Daft Punk"},{"name":"Pharrell Williams"}],"album":{"id":"a1","name":"Random Access Memories","release_date":"2013-05-17","images":[{"url":"https://i/640","width":640},{"url":"https://i/300","width":300}],"artists":[{"name":"Daft Punk"}]}}"#
        let t = src.track(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])
        #expect(t.id.key == "sp|t1" && t.duration == 369 && t.track == 8 && t.artist == "Daft Punk, Pharrell Williams")
        #expect(t.cover?.url?.absoluteString == "https://i/640" && t.album == "Random Access Memories")
        let a = src.album((try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])["album"] as! [String: Any])
        #expect(a.year == 2013 && a.artist == "Daft Punk")
    }
    @Test func lectureADistance() async throws {
        guard case .remote(let uri) = try await src.stream(Track(id: ItemID(source: "sp", raw: "t1"), title: "x"), quality: .original) else {
            Issue.record("flux"); return
        }
        #expect(uri == "spotify:track:t1")
    }
}

@Suite struct HorsLigneTests {
    func t(_ n: String, src: String = "a") -> Track { Track(id: ItemID(source: src, raw: n), title: n, artist: "X", album: "Y") }

    @Test func albumEtTitreSeulPartagentLeFichier() {
        var idx = OfflineIndex()
        let album = OfflineIndex.Group(id: ItemID(source: "a", raw: "alb"), kind: .album, title: "Y", trackKeys: [])
        #expect(idx.keep([t("1"), t("2")], group: album).count == 2)
        #expect(idx.keep([t("2")]).isEmpty)                          // déjà demandé : rien à retélécharger
        idx.completed(t("1").id, file: "f1.mp3", size: 10)
        idx.completed(t("2").id, file: "f2.mp3", size: 20)
        #expect(idx.totalSize == 30 && idx.pending.isEmpty)
        // L'album retiré : le titre 2 reste (gardé seul), le titre 1 est effacé.
        #expect(idx.removeGroup(album.id) == ["f1.mp3"])
        #expect(idx.isKept(t("2").id) && !idx.isWanted(t("1").id))
    }

    @Test func retraitDuTitreDansUnePlaylist() {
        var idx = OfflineIndex()
        let pl = OfflineIndex.Group(id: ItemID(source: "a", raw: "pl"), kind: .playlist, title: "P", trackKeys: [])
        idx.keep([t("1"), t("2")], group: pl)
        idx.completed(t("1").id, file: "f1.mp3", size: 1)
        #expect(idx.removeTrack(t("1").id) == ["f1.mp3"])
        #expect(idx.group(pl.id)?.trackKeys == [t("2").id.key])
        #expect(idx.pending.map(\.title) == ["2"])
        _ = idx.removeTrack(t("2").id)
        #expect(idx.groups.isEmpty && idx.isEmpty)                  // playlist vide : retirée
    }

    @Test func connexionSupprimee() {
        var idx = OfflineIndex()
        idx.keep([t("1"), t("2", src: "b")])
        idx.completed(t("1").id, file: "f1.mp3", size: 1)
        #expect(idx.removeSource("a") == ["f1.mp3"])
        #expect(idx.entries.count == 1)
    }

    @Test func renumerotationParLeServeur() {
        var idx = OfflineIndex()
        let ancien = Track(id: ItemID(source: "a", raw: "music_1"), title: "Aube", artist: "X", album: "Y", track: 3)
        let album = OfflineIndex.Group(id: ItemID(source: "a", raw: "alb_1"), kind: .album, title: "Y", trackKeys: [])
        idx.keep([ancien], group: album)
        idx.completed(ancien.id, file: "f.mp3", size: 1)
        // Après un déplacement, le serveur donne d'autres identifiants au même titre et au même album.
        var nouveau = ancien; nouveau.id = ItemID(source: "a", raw: "music_p_9")
        #expect(idx.entryKey(for: nouveau) == ancien.id.key)
        #expect(idx.keep([nouveau], group: OfflineIndex.Group(id: ItemID(source: "a", raw: "alb_p_9"), kind: .album, title: "Y", trackKeys: [])).isEmpty)
        #expect(idx.isKept(nouveau.id) && !idx.isWanted(ancien.id))
        #expect(idx.adoptGroup(id: ItemID(source: "a", raw: "alb_p_9"), kind: .album, title: "y")?.trackKeys == [nouveau.id.key])
        #expect(idx.groups.count == 1)                                     // pas de doublon de l'album
        // Un titre d'une autre connexion n'est jamais confondu.
        var autre = ancien; autre.id = ItemID(source: "b", raw: "music_1")
        #expect(idx.entryKey(for: autre) == nil)
    }

    @Test func nomsEtExtensions() {
        #expect(OfflineIndex.fileName(for: ItemID(source: "c-1", raw: "dir/x y"), ext: "mp3") == "c_1_dir_x_y.mp3")
        #expect(OfflineIndex.ext(mime: "audio/flac", suggested: nil) == "flac")
        #expect(OfflineIndex.ext(mime: nil, suggested: "titre.M4A") == "m4a")
        #expect(OfflineIndex.ext(mime: "audio/mpeg", suggested: "stream") == "mp3")
    }
}
