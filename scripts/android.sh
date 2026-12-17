#!/usr/bin/env bash
# Lance Gradle (JDK 21 + SDK Android, image Docker classicpod-android:dev) sur le projet android/.
#
#   scripts/android.sh ./gradlew :core:test            # tests du cœur (JVM, sans téléphone)
#   scripts/android.sh ./gradlew assembleDebug         # APK de développement
#   scripts/android.sh ./gradlew bundleRelease         # AAB pour Google Play (signature : voir android/README)
#
# - Cache Gradle et dépendances : ~/.local/share/classicpod-android (hors dépôt).
# - Le conteneur tourne avec l'uid du poste : les fichiers produits (android/**/build) lui appartiennent.
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=${CLASSICPOD_ANDROID_IMAGE:-classicpod-android:dev}
STATE=${CLASSICPOD_ANDROID_HOME:-$HOME/.local/share/classicpod-android}
mkdir -p "$STATE"

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "› Construction de l'image $IMAGE…"
  docker build -t "$IMAGE" android/toolchain
fi

tty_flags=(-i)
[ -t 0 ] && [ -t 1 ] && tty_flags=(-it)

# Variables transmises si présentes : signature et version (CI), essais contre de vrais serveurs.
envs=()
for v in CLASSICPOD_KEYSTORE CLASSICPOD_KEYSTORE_PASSWORD CLASSICPOD_KEY_ALIAS CLASSICPOD_KEY_PASSWORD \
         CLASSICPOD_VERSION_NAME CLASSICPOD_VERSION_CODE CLASSICPOD_SPOTIFY_CLIENT_ID CLASSICPOD_SUPPORT_EMAIL \
         SUBSONIC_URL SUBSONIC_USER SUBSONIC_PASS JELLYFIN_URL JELLYFIN_USER JELLYFIN_PASS; do
  [ -n "${!v:-}" ] && envs+=(-e "$v")
done

exec docker run --rm "${tty_flags[@]}" --network host \
  --user "$(id -u):$(id -g)" -e HOME=/state -e GRADLE_USER_HOME=/state/gradle -e ANDROID_USER_HOME=/state/android \
  "${envs[@]}" \
  -v "$STATE:/state" -v "$PWD/android:/work" -w /work \
  "$IMAGE" "$@"
