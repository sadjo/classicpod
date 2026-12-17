#!/usr/bin/env bash
# Émulateur Android sans fenêtre dans Docker (essais sans téléphone) : image système API 35, accélération KVM du poste.
#
#   scripts/android-emulateur.sh          # démarre l'émulateur (conteneur « classicpod-emu ») et attend la fin du démarrage
#   scripts/android-emulateur.sh stop     # l'arrête
#   scripts/android-emulateur.sh fenetre  # affiche son écran dans une fenêtre du bureau (scrcpy, souris = doigt)
#
# Ensuite : scripts/deployer-android.sh (adb voit « emulator-5554 ») ; captures : adb exec-out screencap -p > ecran.png
# Depuis l'émulateur, le poste est joignable à l'adresse 10.0.2.2 (ex. serveur Navidrome de test : http://10.0.2.2:4533).
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=classicpod-emu
IMAGE=classicpod-android-emu:dev

if [ "${1:-}" = fenetre ]; then
  # scrcpy : celui du système, sinon l'archive officielle dans ~/.local/opt (téléchargée au besoin, sans sudo).
  S=$(command -v scrcpy || ls -d "$HOME"/.local/opt/scrcpy-linux-x86_64-*/scrcpy 2>/dev/null | tail -1 || true)
  if [ -z "$S" ]; then
    V=$(curl -s https://api.github.com/repos/Genymobile/scrcpy/releases/latest | python3 -c "import sys,json;print(json.load(sys.stdin)['tag_name'])")
    mkdir -p "$HOME/.local/opt"
    curl -sL "https://github.com/Genymobile/scrcpy/releases/download/$V/scrcpy-linux-x86_64-$V.tar.gz" | tar xz -C "$HOME/.local/opt"
    S="$HOME/.local/opt/scrcpy-linux-x86_64-$V/scrcpy"
  fi
  # adb du poste (celui livré avec scrcpy, d'une autre version, relancerait le serveur adb).
  cd "$(dirname "$S")" && ADB=$(command -v adb) setsid nohup "$S" -s emulator-5554 --no-audio \
    --window-title "ClassicPod — émulateur Android" >/tmp/scrcpy-classicpod.log 2>&1 </dev/null &
  echo "Fenêtre ouverte (journal : /tmp/scrcpy-classicpod.log)."; exit 0
fi
if [ "${1:-}" = stop ]; then docker rm -f "$NAME" >/dev/null 2>&1 || true; echo "Émulateur arrêté."; exit 0; fi
[ -e /dev/kvm ] || { echo "/dev/kvm absent : virtualisation matérielle requise." >&2; exit 1; }
docker image inspect classicpod-android:dev >/dev/null 2>&1 || docker build -t classicpod-android:dev android/toolchain
docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -t "$IMAGE" -f android/toolchain/emulator.Dockerfile android/toolchain
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host --device /dev/kvm --group-add "$(stat -c %g /dev/kvm)" \
  --user "$(id -u):$(id -g)" -e HOME=/tmp "$IMAGE" >/dev/null
echo "Démarrage de l'émulateur (une à deux minutes)…"
for _ in $(seq 1 90); do
  [ "$(adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && { echo "Émulateur prêt (emulator-5554)."; exit 0; }
  sleep 4
done
echo "L'émulateur ne répond pas : docker logs $NAME" >&2; exit 1
