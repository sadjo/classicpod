# ClassicPod

Lecteur de musique pour iPhone piloté par une **molette**, à la manière des baladeurs d'autrefois.
Il réunit dans une même interface la musique de vos serveurs et de vos services :

- **Synology Audio Station** (double authentification et jeton d'appareil DSM) ;
- **Subsonic / OpenSubsonic** (Navidrome, Airsonic, Gonic, Ampache…) ;
- **Jellyfin / Emby** ;
- **Spotify** (pilotage de l'app Spotify officielle : réveil, retour automatique, commande directe ; compte Premium).

Chaque connexion offre les mêmes écrans : Artistes, Albums (carrousel 3D), Morceaux, Genres, Playlists, Recherche,
Favoris, écran « En cours » avec vinyle, aléatoire et répétition. Plusieurs connexions du même type sont possibles.

Site et documentation : **https://sadjo.github.io/classicpod/**

> *English:* ClassicPod is a click-wheel music player for iPhone that brings together Synology Audio Station,
> Subsonic/OpenSubsonic, Jellyfin/Emby and Spotify (remote control of the official app). Documentation is in French.

## Compiler

L'app est un paquet Swift (iOS 17), compilé avec [xtool](https://github.com/xtool-org/xtool) — sous Linux ou macOS.

```sh
scripts/xtool.sh dev build                     # compile
scripts/xtool.sh dev                           # compile, signe et installe sur l'iPhone branché
```

Le cœur (`ClassicPodCore` : modèle commun, connexions, réglages) se teste sans iPhone :

```sh
cd ios && swift test
```

Les essais contre de vrais serveurs se lancent avec `SUBSONIC_URL`, `SUBSONIC_USER`, `SUBSONIC_PASS`, `JELLYFIN_URL`,
`JELLYFIN_USER`, `JELLYFIN_PASS`.

## Organisation

| Dossier | Contenu |
|---|---|
| `ios/Sources/ClassicPodCore` | Protocole `MusicSource`, modèle commun, adaptateurs (Audio Station, Subsonic, Jellyfin, Spotify), réglages |
| `ios/Sources/ClassicPod` | App SwiftUI : molette, écrans, lecteur, carrousel, connexions, favoris, diagnostic |
| `ios/Tests` | Tests du cœur (Swift Testing) |
| `docs/` | Site et documentation (GitHub Pages) |
| `.github/workflows` | Tests à chaque envoi ; publication sur l'App Store à chaque version (`v*`) |

## Licence

© 2026 sadjo — tous droits réservés (voir [LICENSE](LICENSE)). Le code est consultable ; toute réutilisation
nécessite un accord préalable.
