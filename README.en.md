<p align="right"><a href="README.md">🇫🇷 Français</a></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/banniere-sombre.svg">
  <img src="docs/img/banniere-clair.svg" width="100%" alt="ClassicPod — your music, on a click wheel: an iPhone showing the ClassicPod click wheel interface">
</picture>

<p align="center">
  A player for iPhone and Android that brings your music libraries together in a single interface,<br>
  with the click wheel and gestures of the classic music players.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6847197879"><img src="https://toolbox.marketingtools.apple.com/api/badges/download-on-the-app-store/black/en-us" height="44" alt="Download on the App Store"></a>
  <br><sub>Android: coming soon to Google Play (closed testing being prepared)</sub>
</p>

<p align="center">
  <a href="https://sadjo.github.io/classicpod/">Website</a> ·
  <a href="https://sadjo.github.io/classicpod/documentation.html">User guide</a> ·
  <a href="https://sadjo.github.io/classicpod/assistance.html">Support</a> ·
  <a href="ROADMAP.en.md">Roadmap</a> ·
  <a href="CHANGELOG.en.md">Release notes</a> ·
  <a href="https://github.com/sadjo/classicpod/issues/new/choose">Report a bug or share an idea</a>
</p>

---

## Why ClassicPod?

Your music is scattered: a NAS at home, a Navidrome or Jellyfin server…
ClassicPod brings it all together behind **a single click wheel**: turn to browse, press to listen.
No account to create, no ads, no data collected.

## Your music sources

| Service | What you get |
|---|---|
| **Synology Audio Station** | Your NAS's entire library, ratings, playlists (two-factor authentication supported) |
| **Subsonic / OpenSubsonic** | Navidrome, Airsonic, Gonic, Ampache… |
| **Jellyfin / Emby** | Your media server |
| **My files** | Your own music copied into the app: from the Files app, the Finder / iTunes, a linked folder (Android) or Wi-Fi transfer |
| **Spotify** | *Coming soon*: your library, played by the Spotify app and controlled from ClassicPod (Premium account) |

Add several connections, even of the same type, in the order you like on the main menu.

## What makes listening a pleasure

- **The click wheel**: turn to scroll, center button to select, MENU to go back, press and hold for shortcuts.
  You can do everything with your finger, too.
- **Albums and artists in a Carousel**, with big cover art.
- **Now Playing**, vinyl style: the wheel sets the position, the volume, Shuffle or Repeat.
- **Favorites** at the top of the main menu.
- **On this phone**: keep a song, an album or a playlist to listen offline.
- **My files**: your own songs (MP3, AAC, ALAC, FLAC…), sorted by their tags, with artwork, official names
  and artist photos found online (MusicBrainz), without ever changing your files.
- **Background playback**: lock screen, notification (Android), headphones and Bluetooth.
- **Your style**: colors, light or dark theme, text size, vibrations, full-screen mode.
- **Built-in help**: a first-run guide and complete help in Settings.

## Get started in 3 steps

1. Open ClassicPod: the first-run guide introduces the click wheel.
2. **Add a connection**: choose the service, then the address and account.
3. Turn, press, listen.

The [user guide](https://sadjo.github.io/classicpod/documentation.html) covers every service and every setting.

## Your data stays with you

ClassicPod talks directly to your servers, from your phone. Passwords and tokens are stored in the iOS
Keychain, or encrypted with the Android Keystore; nothing goes through a server run by the developer.
For My files, looking up info and artwork only sends artist, album and song names
(MusicBrainz, Cover Art Archive, iTunes, Wikidata), and can be turned off in Settings.
See the [privacy policy](https://sadjo.github.io/classicpod/confidentialite.html).

## Need help?

- In the app: **Settings → Help**, where you can send a report along with a diagnostic (no credentials included).
- The [Support](https://sadjo.github.io/classicpod/assistance.html) page.
- [Issues](https://github.com/sadjo/classicpod/issues/new/choose): “Report a bug” or “Suggest a feature”.

## Coming soon

Release on **Google Play**, Spotify, Apple Music, more customization and widgets:
see the **[roadmap](ROADMAP.en.md)** and the one on the [website](https://sadjo.github.io/classicpod/feuille-de-route.html).

## For the curious and for developers

| App | Folder | Technologies |
|---|---|---|
| iPhone | `ios/` | Swift, SwiftUI, AVFoundation |
| Android | `android/` | Kotlin, Jetpack Compose, Media3 |

Building (everything runs in Docker), code organization and publishing: see the
**[wiki](https://github.com/sadjo/classicpod/wiki)**, including the [Android](https://github.com/sadjo/classicpod/wiki/Android) page.

---

<sub>© 2026 sadjo — all rights reserved (see [LICENSE](LICENSE)). ClassicPod is not affiliated with Apple, Google, Synology,
Spotify, or the Subsonic, Navidrome, Jellyfin or Emby projects.</sub>
