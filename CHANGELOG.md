# Notes de version — ClassicPod

<sub>[🇬🇧 English](CHANGELOG.en.md)</sub>

Les évolutions de l'app publiée sur l'App Store, version par version. Les fonctions à venir sont sur la
[feuille de route](ROADMAP.md).

## 1.3 — 18 décembre 2026

**Nouveautés**
- **Mes fichiers : votre propre musique dans ClassicPod.** Une nouvelle connexion avec Artistes, Albums, Morceaux,
  Genres, Dossiers et Rechercher, classée par tags (artiste de l'album, « feat. » regroupés, compilations sous
  « Artistes divers ») ; sans tags, artiste, album et titre sont déduits du chemin (Artiste/Album/01 Titre.mp3).
- **Ajouter des fichiers sur l'iPhone** : « Ajouter des fichiers… » depuis l'app Fichiers (fichiers ou dossiers), dépôt
  direct dans « Sur mon iPhone › ClassicPod », partage de fichiers du Finder (macOS) ou d'iTunes (Windows), « Partager ›
  ClassicPod » depuis une autre app. MP3, AAC / M4A, ALAC, FLAC, WAV, AIFF, CAF.
- **Sur Android** : « Ajouter des fichiers… » (copie dans l'app) et « Lier un dossier… » (lu sur place, sans copie,
  jamais modifié). Les mêmes formats, plus OGG et Opus.
- **Transfert Wi-Fi** : l'écran affiche une adresse et un code à 4 chiffres ; depuis le navigateur d'un ordinateur du
  même Wi-Fi, glissez vos fichiers et dossiers. Le transfert ne fonctionne que tant que l'écran est ouvert.
- **Infos et pochettes en ligne** : chaque album est reconnu sur MusicBrainz (nom, artiste, pistes et durées) ; noms
  officiels, année, genre, pochette et photo d'artiste appliqués quand la correspondance est sûre, sinon proposés dans
  « À vérifier ». Vos fichiers ne sont jamais modifiés ; « Annuler les corrections » et « Rechercher à nouveau » sur un
  album. Réglage « Compléter les infos en ligne » (activé par défaut).
- **Suppression** : appui long sur un titre, un album ou un dossier → Supprimer ; « Retirer de l'accueil » en gardant
  ou en supprimant les fichiers.
- **Aussi** : en plein écran, la batterie se place tout à droite quand rien ne joue ; la flèche ‹ de la barre du haut
  revient à l'écran précédent.

**Confidentialité**
- Toujours aucune donnée collectée. « Compléter les infos en ligne » n'envoie que des noms d'artiste, d'album et de
  titre (MusicBrainz, Cover Art Archive, recherche iTunes, Wikidata / Wikimedia Commons) ; le transfert Wi-Fi reste
  sur le réseau local.

## 1.2.1 — décembre 2026

**Améliorations**
- App compilée avec le SDK iOS 27 (Xcode 27).

## 1.2 — 17 décembre 2026

**Nouveautés**
- **ClassicPod parle anglais.** L'app suit la langue du téléphone : en français si l'iPhone est en français, en anglais
  sinon. Pour choisir la langue de ClassicPod seule : Réglages iOS → Apps → ClassicPod → Langue (iOS propose ce choix
  quand plusieurs langues sont déclarées dans Réglages → Général → Langue et région).
- Site et mode d'emploi disponibles en anglais et en français.

**Améliorations**
- Liens « Site » et « Confidentialité » (Réglages → À propos) dans la langue de l'app.

## Android 1.2 — en test (sortie sur Google Play à venir)

Première version Android, au niveau de l'app iPhone 1.2 : molette, carrousel (3D, diapositive, fondu, grille),
« En cours » façon vinyle, connexions Synology Audio Station, Subsonic / OpenSubsonic et Jellyfin / Emby, favoris,
écoute hors ligne (« Sur le téléphone »), diagnostic, guide et aide, mode paysage et mode immersif.
Propre à Android : lecture en arrière-plan avec la notification et l'écran verrouillé, bouton Retour = MENU, appui
long au doigt pour les actions. Android 8.0 ou plus récent.

## 1.1 — 16 décembre 2026

**Nouveautés**
- **Synology Audio Station : choix des bibliothèques affichées.** Réglages → Connexions → votre connexion Synology →
  « Bibliothèques affichées » : *Perso et partagé* (comme avant) ou *Espace perso* seulement (votre bibliothèque
  personnelle, home/music). Le réglage est propre à chaque connexion.
- **Nouvelle icône** : la molette devient un disque de verre fumé, translucide et en relief (effet « Liquid Glass »).
- **Mode paysage** : tournez l'iPhone, l'écran passe à gauche et la molette à droite, à portée de pouce. « En cours »
  sur une ligne (pochette, titre et album sur deux lignes au besoin, source, position), puis avancement, volume,
  aléatoire et répétition ; grille d'albums sur trois colonnes.
- **Icônes dans les listes** : ★ favori, téléphone pour un titre, un album ou une playlist gardé sur l'iPhone, flèche
  pour un téléchargement en attente ; mises à jour aussitôt après l'action.
- **Source du titre en cours** : étiquette colorée (Synology vert clair, Subsonic orange, Jellyfin bleu, « Sur
  l'iPhone » gris).

**Améliorations**
- **Écran « En cours » en grand texte** : avec la taille de texte Grand, la pochette se réduit pour que le titre, les
  barres et les boutons Aléatoire / Répétition restent tous visibles.
- **Barres d'avancement et de volume plus fines**, toujours aussi faciles à toucher.
- **Pochettes Synology retrouvées** : album sans image dans son dossier (titres rangés à plat) → image intégrée à un de
  ses titres ; albums et artistes de la bibliothèque personnelle que le filtre d'Audio Station ne relie plus à leurs
  titres retrouvés quand même.
- Pochette de « En cours » toujours chargée (elle restait parfois vide alors que le disque l'affichait).
- **Molette** : même taille en portrait et en paysage ; bouton central de la couleur du corps.
- **Chargement plus discret** : un petit indicateur en haut à droite de la barre de titre remplace le message
  « Chargement… », l'écran ne bouge plus.
- **Sur l'iPhone : titres retrouvés après un réaménagement du serveur.** Quand des fichiers changent d'emplacement sur
  le serveur (déplacement, réorganisation), Audio Station renumérote les morceaux : les titres, albums et playlists
  déjà gardés sur l'iPhone sont désormais reconnus par leur contenu, restent lisibles et ne sont pas retéléchargés.
- Un titre dont le téléchargement vers l'iPhone échoue est recherché sur le serveur, puis réessayé automatiquement.
- **Playlists Synology recréées** (après un déplacement entre bibliothèques) : ouvertes par leur nom au lieu de
  l'erreur 412 d'Audio Station.
- **Favoris tenus à jour** : un album ou une playlist retrouvé sous un autre identifiant sur le serveur est mis à jour ;
  un favori qui n'existe plus est retiré (vérification à l'ouverture du menu Favoris et au retour dans l'app, jamais
  sans réponse du serveur ; un favori masqué par le filtre « Espace perso » est gardé).

## 1.0 — 14 décembre 2026

Première version.

**Connexions**
- Synology Audio Station (double authentification, iPhone reconnu), Subsonic / OpenSubsonic (Navidrome, Airsonic,
  Gonic, Ampache…), Jellyfin / Emby ; plusieurs connexions, même du même type.
- Ordre des connexions dans le menu principal, à la molette ou au doigt.
- Diagnostic de chaque connexion ; listes déjà vues disponibles sans réseau.

**La molette**
- Tourner pour défiler (vibration à chaque cran, sensibilité réglable), centre pour choisir, maintenu pour les
  actions, MENU pour revenir (maintenu : menu principal), boutons précédent, suivant, lecture / pause.
- Tout se fait aussi au doigt : glisser une liste, toucher une ligne, index alphabétique.

**Parcourir et écouter**
- Artistes, Albums, Morceaux, Genres, Playlists, Recherche pour chaque connexion ; carrousel 3D des pochettes.
- « En cours » façon vinyle : la molette règle la position, le volume, l'aléatoire ou la répétition ; gestes sur la
  pochette ; lecture en arrière-plan et commandes de l'écran verrouillé.
- Favoris en tête du menu principal ; lecture aléatoire de toute la musique.
- Qualité réglable en Wi-Fi et en 4G / 5G ; notes (Synology, Subsonic) ; suppression de playlists.

**Sur l'iPhone**
- Garder un titre, un album ou une playlist pour l'écouter sans réseau ; téléchargements en Wi-Fi (ou 4G / 5G si
  autorisé) ; espace utilisé.

**Personnalisation, aide**
- Styles d'écran, thème clair ou sombre, couleurs, taille du texte, carrousel, mode plein écran, vibrations.
- Guide de première utilisation, aide complète (Réglages → Aide), assistance et signalement d'un problème avec
  diagnostic (sans identifiant).

**Confidentialité**
- Aucune donnée collectée : pas de compte, pas de statistiques, pas de publicité ; secrets dans le trousseau d'iOS.
