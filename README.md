<p align="right"><a href="README.en.md">🇬🇧 English</a></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/banniere-sombre.svg">
  <img src="docs/img/banniere-clair.svg" width="100%" alt="ClassicPod — votre musique, à la molette : un iPhone avec l'interface à molette de ClassicPod">
</picture>

<p align="center">
  Un lecteur pour iPhone et Android qui réunit vos bibliothèques musicales dans une seule interface,<br>
  avec la molette et les gestes des baladeurs d'autrefois.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6847197879"><img src="https://toolbox.marketingtools.apple.com/api/badges/download-on-the-app-store/black/fr-fr" height="44" alt="Télécharger dans l'App Store"></a>
  <br><sub>Android : bientôt sur Google Play (test fermé en cours de préparation)</sub>
</p>

<p align="center">
  <a href="https://sadjo.github.io/classicpod/fr/">Site</a> ·
  <a href="https://sadjo.github.io/classicpod/fr/documentation.html">Mode d'emploi</a> ·
  <a href="https://sadjo.github.io/classicpod/fr/assistance.html">Assistance</a> ·
  <a href="ROADMAP.md">Feuille de route</a> ·
  <a href="CHANGELOG.md">Notes de version</a> ·
  <a href="https://github.com/sadjo/classicpod/issues/new/choose">Signaler un bug ou une idée</a>
</p>

---

## Pourquoi ClassicPod ?

Votre musique est éparpillée : un NAS à la maison, un serveur Navidrome ou Jellyfin…
ClassicPod les rassemble derrière **une seule molette** : on tourne pour parcourir, on appuie pour écouter.
Pas de compte à créer, pas de publicité, aucune donnée collectée.

## Vos sources de musique

| Service | Ce que vous retrouvez |
|---|---|
| **Synology Audio Station** | Toute la bibliothèque de votre NAS, notes, playlists (double authentification prise en charge) |
| **Subsonic / OpenSubsonic** | Navidrome, Airsonic, Gonic, Ampache… |
| **Jellyfin / Emby** | Votre serveur multimédia |
| **Mes fichiers** | Votre propre musique copiée dans l'app : depuis l'app Fichiers, le Finder / iTunes, un dossier lié (Android) ou le transfert Wi-Fi |
| **Spotify** | *Bientôt* : votre bibliothèque, lue par l'app Spotify et pilotée depuis ClassicPod (compte Premium) |

Plusieurs connexions, même du même type, et l'ordre de votre choix dans le menu principal.

## Ce qui rend l'écoute agréable

- **La molette** : tourner pour défiler, centre pour choisir, MENU pour revenir, appuis maintenus pour les raccourcis.
  Tout se fait aussi au doigt.
- **Albums et artistes en carrousel**, avec les pochettes en grand.
- **« En cours »** façon vinyle : la molette règle la position, le volume, l'aléatoire ou la répétition.
- **Favoris** en tête du menu principal.
- **Sur le téléphone** : gardez un titre, un album ou une playlist pour l'écouter sans réseau.
- **Mes fichiers** : vos propres morceaux (MP3, AAC, ALAC, FLAC…), classés par tags, avec pochettes, noms officiels
  et photos d'artistes trouvés en ligne (MusicBrainz), sans jamais modifier vos fichiers.
- **Lecture en arrière-plan** : écran verrouillé, notification (Android), casque et Bluetooth.
- **Votre style** : couleurs, thème clair ou sombre, taille du texte, vibrations, mode plein écran.
- **Aide intégrée** : un guide de première utilisation et une aide complète dans les réglages.

## Démarrer en 3 étapes

1. Ouvrez ClassicPod : le guide de première utilisation vous présente la molette.
2. **Ajoutez une connexion** : choisissez le service, puis l'adresse et le compte.
3. Tournez, appuyez, écoutez.

Le [mode d'emploi](https://sadjo.github.io/classicpod/fr/documentation.html) détaille chaque service et chaque réglage.

## Vos données restent chez vous

ClassicPod parle directement à vos serveurs, depuis le téléphone. Les mots de passe et jetons sont gardés dans
le trousseau d'iOS, ou chiffrés par le coffre de clés d'Android ; rien ne transite par un serveur de l'éditeur.
Pour Mes fichiers, la recherche des infos et pochettes n'envoie que des noms d'artiste, d'album et de titre
(MusicBrainz, Cover Art Archive, iTunes, Wikidata), et se désactive dans les réglages.
Voir la [politique de confidentialité](https://sadjo.github.io/classicpod/fr/confidentialite.html).

## Besoin d'aide ?

- Dans l'app : **Réglages → Aide**, avec l'envoi d'un signalement accompagné d'un diagnostic (sans identifiant).
- La page [Assistance](https://sadjo.github.io/classicpod/fr/assistance.html).
- Les [tickets](https://github.com/sadjo/classicpod/issues/new/choose) : « Signaler un bug » ou « Proposer une évolution ».

## Bientôt

La publication sur **Google Play**, Spotify, Apple Music, plus de personnalisation et des widgets :
voir la **[feuille de route](ROADMAP.md)** et celle du [site](https://sadjo.github.io/classicpod/fr/feuille-de-route.html).

## Pour les curieux et les développeurs

| App | Dossier | Technologies |
|---|---|---|
| iPhone | `ios/` | Swift, SwiftUI, AVFoundation |
| Android | `android/` | Kotlin, Jetpack Compose, Media3 |

Compilation (tout tourne dans Docker), organisation du code et publication : voir le
**[wiki](https://github.com/sadjo/classicpod/wiki)**, dont la page [Android](https://github.com/sadjo/classicpod/wiki/Android).

---

<sub>© 2026 sadjo — tous droits réservés (voir [LICENSE](LICENSE)). ClassicPod n'est affilié ni à Apple, ni à Google, ni à Synology,
ni à Spotify, ni aux projets Subsonic, Navidrome, Jellyfin ou Emby.</sub>
