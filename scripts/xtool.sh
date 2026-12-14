#!/usr/bin/env bash
# Lance xtool (Swift 6.4 + xtool, image Docker classicpod-ios:dev) sur le projet ios/.
#
#   scripts/xtool.sh setup        # une fois : Apple ID + SDK iOS extrait de Xcode.xip (interactif)
#   scripts/xtool.sh sdk install /xip/Xcode_27.1.xip
#   scripts/xtool.sh devices      # iPhone branché en USB ?
#   scripts/xtool.sh dev          # compile, signe, installe et lance l'app sur l'iPhone (USB ou Wi-Fi)
#   scripts/xtool.sh dev --network  # forcer le Wi-Fi
#
# - L'iPhone est joint par le service usbmuxd du poste (socket /var/run/usbmuxd).
# - Configuration xtool, compte Apple et SDK : ~/.local/share/classicpod-xtool (hors dépôt), monté sur /home/ubuntu
#   (l’uid du poste correspond à l’utilisateur « ubuntu » de l’image : xtool et SwiftPM y écrivent).
# - ~/Téléchargements est visible en lecture seule sous /xip (pour Xcode.xip).
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=${CLASSICPOD_IMAGE:-classicpod-ios:dev}
STATE=${CLASSICPOD_XTOOL_HOME:-$HOME/.local/share/classicpod-xtool}
XIP_DIR=${XIP_DIR:-$HOME/Téléchargements}
[ -d "$XIP_DIR" ] || XIP_DIR=$HOME/Downloads
mkdir -p "$STATE"

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "› Construction de l'image $IMAGE…"
  docker build -t "$IMAGE" ios/toolchain
fi

# iPhone en USB et en Wi-Fi : par netmuxd (service utilisateur, voir scripts/netmuxd-install.sh) s'il tourne,
# sinon par le usbmuxd du système (USB seulement).
MUX=/var/run/usbmuxd
NETMUXD=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/netmuxd.sock
[ -S "$NETMUXD" ] && MUX=$NETMUXD

# Édition (perso / appstore) : SwiftPM garde le manifeste en cache ; on force sa relecture quand l'édition change.
EDITION=${CLASSICPOD_EDITION:-perso}
MARK=ios/.build-edition
if [ "$(cat "$MARK" 2>/dev/null)" != "$EDITION" ]; then
  echo "$EDITION" > "$MARK"
  touch ios/Package.swift
  rm -rf ios/.build 2>/dev/null || true       # compilation complète (environ une minute)
fi

tty_flags=(-i)
[ -t 0 ] && [ -t 1 ] && tty_flags=(-it)

run() {
  docker run --rm "${tty_flags[@]}" --network host \
    --user "$(id -u):$(id -g)" -e HOME=/home/ubuntu -e CLASSICPOD_EDITION="${CLASSICPOD_EDITION:-perso}" \
    -v "$STATE:/home/ubuntu" -v "$PWD/ios:/work" -w /work \
    -v "$MUX:/var/run/usbmuxd" -v "$XIP_DIR:/xip:ro" \
    "$IMAGE" "$@"
}

# dev / install sans -u : choisir automatiquement l'iPhone (sinon xtool demande, ce qui bloque hors terminal).
if [[ "${1:-}" =~ ^(dev|install|launch)$ ]] && [[ "${2:-}" != "build" ]] && [[ " $* " != *" -u "* && " $* " != *" --udid "* ]]; then
  want=${CLASSICPOD_DEVICE:-iPhone}
  udid=$(run sh -c 'timeout 20 xtool devices 2>/dev/null' </dev/null \
         | grep -i "$want" | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1 || true)
  if [ -n "$udid" ]; then
    # « xtool dev » seul = « xtool dev run » : l'option -u doit suivre la sous-commande.
    [ "$1" = "dev" ] && [[ "${2:-}" != "run" && "${2:-}" != "build" ]] && set -- dev run "${@:2}"
    set -- "$@" -u "$udid"
  fi
fi

# Réseau du poste : en Wi-Fi, xtool se connecte directement à l'iPhone (adresse donnée par netmuxd).
# Le kit Spotify (xcframework) arrive en lecture seule : la signature échouerait (« Signing failed ») faute de pouvoir
# écrire dans le binaire embarqué. On résout donc les dépendances et on rend les fichiers modifiables avant xtool.
PREP='if [ "${1:-}" = dev ] || [ "${1:-}" = install ]; then swift package resolve >/dev/null 2>&1 || true;
  chmod -R u+w .build/checkouts .build/artifacts .build/out/Products 2>/dev/null || true; fi; exec xtool "$@"'
exec docker run --rm "${tty_flags[@]}" --network host \
  --user "$(id -u):$(id -g)" -e HOME=/home/ubuntu -e CLASSICPOD_EDITION="$EDITION" \
  -v "$STATE:/home/ubuntu" \
  -v "$PWD/ios:/work" -w /work \
  -v "$MUX:/var/run/usbmuxd" \
  -v "$XIP_DIR:/xip:ro" \
  "$IMAGE" sh -c "$PREP" sh "$@"
