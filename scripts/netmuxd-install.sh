#!/usr/bin/env bash
# Installe netmuxd (https://github.com/jkcoxson/netmuxd) en service utilisateur, pour que xtool trouve l'iPhone
# en USB **et en Wi-Fi** (scripts/xtool.sh l'utilise automatiquement s'il tourne). Sans sudo.
#
#   scripts/netmuxd-install.sh            # installe ou met à jour, puis démarre le service
#   scripts/netmuxd-install.sh --wifi-on  # en plus, autorise l'iPhone branché en USB à se connecter en Wi-Fi
#
# Fonctionnement : l'USB reste au service usbmuxd du système (--upstream-usbmuxd) ; netmuxd ajoute les appareils
# trouvés sur le réseau local par mDNS et réutilise les appairages de /var/lib/lockdown. Battement de cœur désactivé :
# avec iOS 27 il échoue (TLS) et retirerait l’iPhone de la liste alors que la connexion fonctionne.
set -euo pipefail

VERSION=${NETMUXD_VERSION:-v0.4.4}
BIN=$HOME/.local/bin/netmuxd
UNIT=$HOME/.config/systemd/user/netmuxd.service

dl=$(mktemp -d)
trap 'rm -rf "$dl"' EXIT
echo "› Téléchargement de netmuxd $VERSION…"
curl -fsSL -o "$dl/n.tgz" "https://github.com/jkcoxson/netmuxd/releases/download/$VERSION/netmuxd-x86_64-unknown-linux-gnu.tar.gz"
tar xzf "$dl/n.tgz" -C "$dl"
mkdir -p "$(dirname "$BIN")" "$(dirname "$UNIT")"
install -m 755 "$dl/netmuxd" "$BIN"

cat > "$UNIT" <<'UNIT'
[Unit]
Description=netmuxd : iPhone en USB (via usbmuxd) et en Wi-Fi pour xtool (projet opensubsonic / ClassicPod)
After=network-online.target

[Service]
# USB laissé au service usbmuxd du système ; iPhone en Wi-Fi trouvés par mDNS ; appairages lus dans /var/lib/lockdown.
ExecStart=%h/.local/bin/netmuxd --upstream-usbmuxd /var/run/usbmuxd --socket-path %t/netmuxd.sock --plist-storage /var/lib/lockdown --disable-heartbeat
Environment=RUST_LOG=info
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT

systemctl --user daemon-reload
systemctl --user enable --now netmuxd.service
systemctl --user restart netmuxd.service
echo "› netmuxd : $(systemctl --user is-active netmuxd)"

if [ "${1:-}" = "--wifi-on" ]; then
  echo "› Autorisation du Wi-Fi sur l'iPhone branché en USB (pymobiledevice3)…"
  docker run --rm -v /var/run/usbmuxd:/var/run/usbmuxd python:3.12-slim sh -c \
    'pip install -q --root-user-action=ignore pymobiledevice3 >/dev/null 2>&1 && pymobiledevice3 lockdown wifi-connections on'
fi
