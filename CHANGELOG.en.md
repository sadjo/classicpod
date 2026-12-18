# Release notes — ClassicPod

<sub>[🇫🇷 Français](CHANGELOG.md)</sub>

What's new in the app published on the App Store, version by version. Upcoming features are on the
[roadmap](ROADMAP.en.md).

## 1.3 — December 18, 2026

**New**
- **My files: your own music in ClassicPod.** A new connection with Artists, Albums, Songs, Genres, Folders and
  Search, sorted by tags (album artist, “feat.” songs grouped together, compilations under “Various Artists”);
  without tags, the artist, album and title are worked out from the path (Artist/Album/01 Title.mp3).
- **Adding files on iPhone**: “Add files…” from the Files app (files or folders), dropping straight into “On My
  iPhone › ClassicPod”, file sharing from the Finder (macOS) or iTunes (Windows), “Share › ClassicPod” from another
  app. MP3, AAC / M4A, ALAC, FLAC, WAV, AIFF, CAF.
- **On Android**: “Add files…” (copied into the app) and “Link a folder…” (read where it is, no copy, never
  modified). The same formats, plus OGG and Opus.
- **Wi-Fi transfer**: the screen shows an address and a 4-digit code; from a web browser on a computer on the same
  Wi-Fi, drag in your files and folders. The transfer only runs while the screen is open.
- **Info and artwork online**: each album is recognized on MusicBrainz (name, artist, tracks and lengths); official
  names, year, genre, artwork and artist photo applied when the match is certain, otherwise suggested in “To
  review”. Your files are never modified; “Undo corrections” and “Search again” on an album. “Fill in info online”
  setting (on by default).
- **Deleting**: long press on a song, an album or a folder → Delete; “Remove from main menu”, keeping or deleting
  the files.
- **Also**: in full-screen mode, the battery sits on the far right when nothing is playing; the ‹ arrow in the top bar
  goes back to the previous screen.

**Privacy**
- Still no data collected. “Fill in info online” only sends artist, album and song names (MusicBrainz, Cover Art
  Archive, iTunes Search, Wikidata / Wikimedia Commons); Wi-Fi transfer stays on your local network.

## 1.2.1 — December 2026

**Improvements**
- App built with the iOS 27 SDK (Xcode 27).

## 1.2 — December 17, 2026

**New**
- **ClassicPod speaks English.** The app follows your phone's language: French if your iPhone is set to French,
  English otherwise. To choose the language for ClassicPod alone: iOS Settings → Apps → ClassicPod → Language (iOS
  offers this when more than one language is listed in Settings → General → Language & Region).
- Website and user guide available in English and French.

**Improvements**
- “Website” and “Privacy” links (Settings → About) open in the app's language.

## Android 1.2 — in testing (Google Play release coming)

First Android version, on par with iPhone app 1.2: click wheel, Carousel (3D, slide, fade, grid),
vinyl-style Now Playing, Synology Audio Station, Subsonic / OpenSubsonic and Jellyfin / Emby connections, favorites,
offline listening (“On this phone”), diagnostics, guide and help, landscape mode and immersive mode.
Android only: background playback with the notification and lock screen, Back button = MENU, long press
with your finger for actions. Android 8.0 or later.

## 1.1 — December 16, 2026

**New**
- **Synology Audio Station: choose which libraries are shown.** Settings → Connections → your Synology connection →
  “Displayed libraries”: *Personal and shared* (as before) or *Personal space* only (your personal
  library, home/music). The setting is per connection.
- **New icon**: the click wheel becomes a smoked-glass disc, translucent and raised (“Liquid Glass” effect).
- **Landscape mode**: turn your iPhone, the screen moves to the left and the click wheel to the right, right under your
  thumb. Now Playing on one line (cover, track and album on two lines if needed, source, position), then progress,
  volume, Shuffle and Repeat; album grid in three columns.
- **Icons in lists**: ★ for a favorite, a phone for a song, album or playlist kept on iPhone, an arrow
  for a pending download; updated right after the action.
- **Source of the current track**: a colored label (Synology light green, Subsonic orange, Jellyfin blue, “On
  iPhone” gray).

**Improvements**
- **Now Playing screen with large text**: with the Large text size, the cover shrinks so the track, the
  bars and the Shuffle / Repeat buttons all stay visible.
- **Thinner progress and volume bars**, still just as easy to touch.
- **Synology artwork found again**: album with no image in its folder (tracks stored flat) → image embedded in one of
  its tracks; albums and artists from the personal library that Audio Station's filter no longer links to their
  tracks are found anyway.
- Now Playing cover always loaded (it sometimes stayed blank while the disc showed it).
- **Click wheel**: same size in portrait and landscape; center button in the body color.
- **Quieter loading**: a small indicator at the top right of the title bar replaces the
  “Loading…” message, so the screen no longer shifts.
- **On iPhone: tracks found again after the server is reorganized.** When files move on
  the server (moved, reorganized), Audio Station renumbers the tracks: songs, albums and playlists
  already kept on iPhone are now recognized by their content, stay playable and aren't downloaded again.
- A track whose download to iPhone fails is looked up on the server, then retried automatically.
- **Recreated Synology playlists** (after moving between libraries): opened by name instead of
  Audio Station's error 412.
- **Favorites kept up to date**: an album or playlist found under another ID on the server is updated;
  a favorite that no longer exists is removed (checked when opening the Favorites menu and when returning to the app, never
  without a response from the server; a favorite hidden by the “Personal space” filter is kept).

## 1.0 — December 14, 2026

First release.

**Connections**
- Synology Audio Station (two-factor authentication, trusted iPhone), Subsonic / OpenSubsonic (Navidrome, Airsonic,
  Gonic, Ampache…), Jellyfin / Emby; several connections, even of the same type.
- Order of connections in the main menu, with the click wheel or your finger.
- Diagnostics for each connection; lists you've already seen available offline.

**The click wheel**
- Turn to scroll (a vibration at each step, adjustable sensitivity), center to select, press and hold for
  actions, MENU to go back (hold: main menu), previous, next, play / pause buttons.
- You can do everything with your finger, too: swipe a list, tap a row, alphabetical index.

**Browse and listen**
- Artists, Albums, Songs, Genres, Playlists, Search for each connection; 3D cover Carousel.
- Vinyl-style Now Playing: the click wheel sets the position, the volume, Shuffle or Repeat; gestures on the
  cover; background playback and lock screen controls.
- Favorites at the top of the main menu; shuffle all your music.
- Adjustable quality on Wi-Fi and on 4G / 5G; ratings (Synology, Subsonic); playlist deletion.

**On iPhone**
- Keep a song, an album or a playlist to listen offline; downloads on Wi-Fi (or 4G / 5G if
  allowed); storage used.

**Customization, help**
- Screen styles, light or dark theme, colors, text size, Carousel, full-screen mode, vibrations.
- First-run guide, complete help (Settings → Help), support and problem reporting with
  diagnostics (no credentials included).

**Privacy**
- No data collected: no account, no analytics, no ads; secrets stored in the iOS Keychain.
