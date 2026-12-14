# Chaîne de compilation iOS sous Linux : Swift 6.4 + xtool (https://github.com/xtool-org/xtool).
# L'iPhone est joint par le service usbmuxd du poste (socket /var/run/usbmuxd monté par scripts/xtool.sh).
FROM swift:6.4.3-noble

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl libimobiledevice-utils zip unzip \
 && rm -rf /var/lib/apt/lists/*

# AppImage extraite (pas de FUSE dans un conteneur).
ARG XTOOL_VERSION=1.24.0
RUN curl -fsSL -o /tmp/xtool.AppImage \
      "https://github.com/xtool-org/xtool/releases/download/${XTOOL_VERSION}/xtool-x86_64.AppImage" \
 && chmod +x /tmp/xtool.AppImage \
 && cd /opt && /tmp/xtool.AppImage --appimage-extract >/dev/null \
 && mv /opt/squashfs-root /opt/xtool && chmod -R a+rX /opt/xtool \
 && ln -s /opt/xtool/AppRun /usr/local/bin/xtool \
 && rm /tmp/xtool.AppImage

WORKDIR /work
