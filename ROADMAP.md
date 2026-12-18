# Feuille de route

<sub>[🇬🇧 English](ROADMAP.en.md)</sub>

Ce qui arrive dans ClassicPod. Les priorités évoluent selon vos retours : proposez une idée ou votez pour une
fonction en ouvrant un [ticket « Proposer une évolution »](https://github.com/sadjo/classicpod/issues/new/choose).

| Fonction | État |
|---|---|
| [Android](#android) | 🧪 En test, publication sur Google Play en préparation |
| [Spotify](#spotify) | 🧪 En test, en attente de l'accord de Spotify |
| [Apple Music](#apple-music) | 🔍 À l'étude |
| [Affichage en paysage](#affichage-en-paysage) | ✅ Disponible (1.1) |
| [Plus de personnalisation](#plus-de-personnalisation) | 📐 Prévu |
| [Widgets iOS](#widgets-ios) | 📐 Prévu |
| [Mes fichiers](#mes-fichiers) | ✅ Disponible (1.3) |

---

## Android

**État : en test, publication sur Google Play en préparation.**

ClassicPod existe aussi pour Android, avec la même molette, les mêmes écrans et les mêmes connexions : Synology Audio
Station, Subsonic / OpenSubsonic et Jellyfin / Emby. Lecture en arrière-plan avec la notification et les commandes de
l'écran verrouillé, titres gardés sur le téléphone pour l'écoute sans réseau, favoris, carrousel, réglages
d'apparence. Il faut Android 8.0 ou plus récent.

Avant la sortie publique, Google impose un test fermé de deux semaines ; l'app sera ensuite proposée sur Google Play.

## Spotify

**État : en test, en attente de l'accord de Spotify.**

La connexion Spotify est déjà écrite et fonctionne : ClassicPod affiche votre bibliothèque Spotify (titres likés,
albums, artistes, playlists) et pilote l'app Spotify officielle, qui joue la musique. Si l'app Spotify est fermée,
ClassicPod la réveille, lance la lecture et vous ramène automatiquement ; l'écran « En cours » suit ensuite Spotify en
temps réel et la molette commande lecture, pause, titres et position.

Pourquoi elle n'est pas encore là : Spotify limite les nouvelles apps à quelques comptes de test tant qu'il n'a pas
accordé son accès étendu. Dès cet accord, Spotify sera activé par une mise à jour, sans rien à installer de plus.
Il faudra un compte Spotify Premium et l'app Spotify sur l'iPhone.

## Apple Music

**État : à l'étude.**

Une connexion Apple Music, sur le même modèle que les autres : votre bibliothèque Apple Music (albums, artistes,
playlists, titres ajoutés) dans le carrousel et les menus de la molette, et la recherche dans le catalogue. La lecture
passerait par le lecteur officiel d'Apple (MusicKit), avec l'autorisation que vous donnez une fois.
Un abonnement Apple Music sera nécessaire pour écouter le catalogue.

## Affichage en paysage

**État : disponible dans la 1.1, à enrichir.**

Tournez l'iPhone : l'écran passe à gauche, la molette à droite, à portée de pouce. En lecture, la pochette et les
informations sur une ligne, l'avancement et le volume en dessous. Idéal posé sur un bureau ou dans un support.
À venir : un grand carrousel de pochettes plein écran.

## Plus de personnalisation

**État : prévu.**

- **Icône de l'app** : plusieurs icônes au choix (molette noire, blanche, couleurs), changées depuis les réglages.
- **Corps de l'appareil** : finitions et matières (noir, blanc, aluminium, couleurs vives, translucide).
- **Molette** : couleur, matière et taille des boutons, indépendamment du corps.
- **Couleurs et thèmes** : des thèmes complets prêts à l'emploi (rétro, nuit, pastel…), et vos propres thèmes
  composés à partir de l'écran, du corps, de la molette et de la sélection.

## Widgets iOS

**État : prévu.**

Votre musique sans ouvrir l'app :
- **En cours** sur l'écran d'accueil : la pochette, le titre et les boutons lecture / pause, précédent et suivant ;
- **Favoris** : vos albums et playlists préférés, lancés d'un toucher ;
- **Écran verrouillé** : un widget compact avec le titre en cours.

## Mes fichiers

**État : disponible dans la 1.3.**

Une nouvelle connexion « Mes fichiers » pour écouter vos propres fichiers, sans serveur, sur iPhone et Android :
- **Import depuis l'app Fichiers** (iCloud Drive, clé USB, autres apps), par le partage d'iOS, ou par câble depuis le
  Finder (macOS) ou iTunes (Windows) ; sur Android, copie de fichiers ou **dossier lié** du téléphone, lu sur place ;
- **Transfert Wi-Fi** : depuis votre ordinateur, sur le même Wi-Fi, ouvrez l'adresse affichée par ClassicPod,
  saisissez le code à 4 chiffres et glissez-déposez vos morceaux et vos dossiers ;
- les titres, artistes, albums et pochettes sont lus dans les fichiers (MP3, AAC, ALAC, FLAC…) et rangés comme pour
  les autres connexions : carrousel, favoris, molette ;
- **infos et pochettes trouvées en ligne** (MusicBrainz) : noms officiels, pochettes et photos d'artistes, sans jamais
  modifier vos fichiers ; les albums douteux vont dans « À vérifier ».

Voir le [mode d'emploi](https://sadjo.github.io/classicpod/fr/documentation.html#mes-fichiers).

---

Les fonctions déjà disponibles sont décrites dans le [mode d'emploi](https://sadjo.github.io/classicpod/fr/documentation.html).
