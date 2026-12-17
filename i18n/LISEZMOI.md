# Traductions de ClassicPod

Langue source : **français**. Langues : français, anglais. La langue suit celle du téléphone (français si le téléphone
est en français, anglais sinon) ; iOS et Android 13+ permettent aussi de la choisir par app dans leurs réglages.

## Principe

- Dans le code, tout texte montré à l'utilisateur passe par `tr("Texte français")`, iPhone (Swift) comme Android
  (Kotlin). La clé est le texte français lui-même : le code reste lisible et le français s'affiche si une traduction
  manque.
- Valeurs insérées : `{0}`, `{1}`… dans la clé, arguments à la suite : `tr("« {0} » ajoutée à l'accueil", c.name)`.
  Jamais d'interpolation dans la clé (`"\(x)"` en Swift, `"$x"` / `"${x}"` en Kotlin).
- Un seul catalogue pour les deux apps : `i18n/en.json` (clé française → texte anglais). Un même texte dans les deux
  apps = une seule traduction : garder exactement la même formulation française d'une app à l'autre quand le sens est
  le même.
- `scripts/traductions.py verifier | completer | generer` : contrôle, ajout des nouveaux textes, fichiers des apps.

## Règles d'écriture du code

1. **Chaîne littérale sur une seule ligne** dans l'appel : `tr("…")`. Pas de concaténation dans la clé
   (`tr("a" + "b")`), pas de chaîne multiligne. Une phrase trop longue reste sur une ligne.
2. **Phrase entière** : ne pas traduire des morceaux de phrase recollés. `"\(n) titre(s) · \(taille)"` devient
   `tr("{0} titre(s) · {1}", n, taille)`. Les séparateurs seuls (« · », « › », « ✓ ») et les noms propres
   (Synology, Spotify, ClassicPod, Navidrome…) restent tels quels, sans `tr`.
3. **Valeurs optionnelles** (Swift) : les déballer avant de les passer à `tr` (sinon « Optional(…) »).
4. **Ne pas traduire** : identifiants techniques, clés de réglages, valeurs envoyées aux serveurs (paramètres d'API,
   noms de champs JSON), journaux de diagnostic internes (`SpotifyLog.write`, `AudioStationLog.write`, `Logger`),
   noms des services, extensions de fichiers, adresses. Les messages d'erreur montrés à l'utilisateur, eux, se
   traduisent.
5. **Libellés calculés** : un libellé d'énumération (`label`) se traduit au moment où il est lu (propriété calculée qui
   appelle `tr`), pas une fois pour toutes à l'initialisation (la langue est choisie au démarrage de l'app).
   Kotlin : `enum class X(private val fr: String) { … ; val label get() = tr(fr) }` (la chaîne littérale doit alors
   être passée à `tr` ailleurs pour être repérée : écrire plutôt `val label: String get() = when (this) { a -> tr("…") … }`).
   Exceptions Kotlin : message calculé à la lecture (`override val message: String get() = tr(...)`).
6. **SwiftUI** : `Text("littéral")` serait cherché tel quel dans Localizable.strings avec un autre format : toujours
   écrire `Text(tr("…"))`. Idem pour `Button(tr("…"))`, `TextField(tr("…"), …)`, `.navigationTitle(tr("…"))`,
   `Toggle(tr("…"), …)`, `Section` (header/footer : `Text(tr(...))`), `LabeledContent(tr("…"), …)`.
8. **Mots qui changent selon l'appareil** : « iPhone » (app iPhone) et « téléphone » (app Android) sont des textes
   différents, donc deux clés : c'est normal.
9. Ne pas modifier le comportement : seulement l'habillage des textes. Les tests existants (qui comparent des textes
   français) doivent rester valables : en l'absence de traduction, `tr` renvoie le français.

## Style de la traduction anglaise

Anglais simple et chaleureux (anglais américain : « color », « favorites »), phrases courtes comme en français. Termes
fixes : molette → **click wheel** (« wheel » seul quand c'est clair), bouton central → **center button**, « En cours »
→ **Now Playing**, Réglages → **Settings**, connexion (une source) → **connection**, Sur l'iPhone → **On iPhone**,
Sur le téléphone → **On this phone**, garder sur l'iPhone → **keep on iPhone**, hors ligne → **offline**, Aléatoire →
**Shuffle**, Répétition → **Repeat**, Carrousel → **Cover Flow** non (marque) : **Carousel**, pochette → **cover** /
**artwork**, titre (morceau) → **track** / **song**, Morceaux → **Songs**, MENU reste **MENU**.
