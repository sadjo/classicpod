# Roadmap

<sub>[🇫🇷 Français](ROADMAP.md)</sub>

What's coming to ClassicPod. Priorities change based on your feedback: suggest an idea or vote for a
feature by opening a [“Suggest a feature” issue](https://github.com/sadjo/classicpod/issues/new/choose).

| Feature | Status |
|---|---|
| [Android](#android) | 🧪 In testing, Google Play release being prepared |
| [Spotify](#spotify) | 🧪 In testing, waiting for Spotify's approval |
| [Apple Music](#apple-music) | 🔍 Under consideration |
| [Landscape view](#landscape-view) | ✅ Available (1.1) |
| [More customization](#more-customization) | 📐 Planned |
| [iOS widgets](#ios-widgets) | 📐 Planned |
| [My files](#my-files) | ✅ Available (1.3) |

---

## Android

**Status: in testing, Google Play release being prepared.**

ClassicPod is also available for Android, with the same click wheel, the same screens and the same connections: Synology
Audio Station, Subsonic / OpenSubsonic and Jellyfin / Emby. Background playback with the notification and lock screen
controls, songs kept on the phone for offline listening, favorites, Carousel, appearance settings.
Requires Android 8.0 or later.

Before the public release, Google requires a two-week closed test; the app will then be available on Google Play.

## Spotify

**Status: in testing, waiting for Spotify's approval.**

The Spotify connection is already built and working: ClassicPod shows your Spotify library (liked songs,
albums, artists, playlists) and controls the official Spotify app, which plays the music. If the Spotify app is closed,
ClassicPod wakes it up, starts playback and brings you right back; the Now Playing screen then follows Spotify in
real time, and the click wheel controls play, pause, tracks and position.

Why it isn't here yet: Spotify limits new apps to a handful of test accounts until it grants extended
access. As soon as that's granted, Spotify will be turned on with an update, with nothing extra to install.
You'll need a Spotify Premium account and the Spotify app on your iPhone.

## Apple Music

**Status: under consideration.**

An Apple Music connection, built like the others: your Apple Music library (albums, artists,
playlists, added songs) in the Carousel and click wheel menus, plus catalog search. Playback
would go through Apple's official player (MusicKit), with permission you grant once.
An Apple Music subscription will be required to listen to the catalog.

## Landscape view

**Status: available in 1.1, more to come.**

Turn your iPhone: the screen moves to the left and the click wheel to the right, right under your thumb. While playing,
the cover and track info on one line, with progress and volume below. Perfect on a desk or in a stand.
Coming next: a large full-screen cover Carousel.

## More customization

**Status: planned.**

- **App icon**: several icons to choose from (black wheel, white wheel, colors), changed from Settings.
- **Device body**: finishes and materials (black, white, aluminum, bright colors, translucent).
- **Click wheel**: color, material and button size, independent of the body.
- **Colors and themes**: complete ready-to-use themes (retro, night, pastel…), and your own themes
  built from the screen, body, wheel and selection colors.

## iOS widgets

**Status: planned.**

Your music without opening the app:
- **Now Playing** on the Home Screen: the cover, the track, and play / pause, previous and next buttons;
- **Favorites**: your favorite albums and playlists, started with a tap;
- **Lock Screen**: a compact widget showing the current track.

## My files

**Status: available in 1.3.**

A new “My files” connection to play your own files, no server needed, on iPhone and Android:
- **Import from the Files app** (iCloud Drive, USB drive, other apps), from the iOS share sheet, or over a cable from
  the Finder (macOS) or iTunes (Windows); on Android, copy files or **link a folder** on the phone, read where it is;
- **Wi-Fi transfer**: from your computer, on the same Wi-Fi, open the address shown by ClassicPod, enter the
  4-digit code and drag and drop your songs and folders;
- titles, artists, albums and artwork are read from the files (MP3, AAC, ALAC, FLAC…) and organized just like
  the other connections: Carousel, favorites, click wheel;
- **info and artwork found online** (MusicBrainz): official names, covers and artist photos, without ever
  changing your files; doubtful albums go to “To review”.

See the [user guide](https://sadjo.github.io/classicpod/documentation.html#mes-fichiers).

---

Features already available are described in the [user guide](https://sadjo.github.io/classicpod/documentation.html).
