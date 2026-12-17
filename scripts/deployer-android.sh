#!/usr/bin/env bash
# Compile l'app Android (version de développement « .dev ») et l'installe sur le téléphone ou l'émulateur.
#
#   scripts/deployer-android.sh                 # téléphone déjà connu d'adb (USB ou Wi-Fi), ou émulateur
#   scripts/deployer-android.sh 192.168.0.42:5555   # téléphone en Wi-Fi (débogage sans fil déjà appairé)
#
# Débogage sans fil (une fois) : sur le téléphone, Options pour les développeurs → Débogage sans fil →
# « Associer l'appareil avec un code », puis sur le poste : adb pair <ip>:<port d'association> <code>.
# Ensuite : adb connect <ip>:<port affiché sur l'écran Débogage sans fil>.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -n "${1:-}" ]; then adb connect "$1" >/dev/null; export ANDROID_SERIAL="$1"; fi
if ! adb get-state >/dev/null 2>&1; then
  echo "Aucun appareil Android : branchez le téléphone (débogage USB) ou passez son adresse Wi-Fi en argument." >&2
  exit 1
fi

scripts/android.sh ./gradlew :app:assembleDebug --console=plain -q
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n me.sadjo.classicpod.dev/me.sadjo.classicpod.MainActivity >/dev/null
echo "ClassicPod (dev) installée et lancée."
