#!/usr/bin/env bash
# Essayer ClassicPod Android depuis un navigateur (ordinateur ou téléphone du même réseau), au doigt :
# émulateur sans fenêtre (scripts/android-emulateur.sh) + app installée + écran diffusé par ws-scrcpy.
#
#   scripts/android-navigateur.sh          # démarre tout et affiche l'adresse à ouvrir
#   scripts/android-navigateur.sh stop     # arrête l'affichage et l'émulateur
#
# Accès réservé au réseau local (pas d'identifiant) : ne pas exposer le port 8000 sur Internet.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=classicpod-ws-scrcpy
IMAGE=classicpod-ws-scrcpy:dev
PORT=8000

if [ "${1:-}" = stop ]; then
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  scripts/android-emulateur.sh stop
  exit 0
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -t "$IMAGE" -f android/toolchain/ws-scrcpy.Dockerfile android/toolchain
docker rm -f "$NAME" >/dev/null 2>&1 || true

# Émulateur déjà lancé ? sinon démarrage, puis installation de l'app (version de dev).
if [ "$(adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" != 1 ]; then
  scripts/android-emulateur.sh
fi
ANDROID_SERIAL=emulator-5554 scripts/deployer-android.sh

# Diffusion de l'écran : le conteneur se connecte à l'émulateur avec son propre serveur adb.
docker run -d --name "$NAME" --network host "$IMAGE" >/dev/null
sleep 3
IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
echo
echo "Ouvrir dans le navigateur : http://${IP:-localhost}:$PORT"
echo "puis toucher l'appareil listé → « H264 Converter » (ou « Broadway » si l'image reste noire)."
echo "Serveur de démonstration pour ajouter une connexion Subsonic : https://demo.navidrome.org (demo / demo)."
