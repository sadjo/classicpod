# Écran de l'émulateur Android dans le navigateur (ordinateur ou téléphone), avec le tactile : ws-scrcpy
# (https://github.com/NetrisTV/ws-scrcpy, licence MIT). Lancé par scripts/android-navigateur.sh.
FROM node:20-bookworm

RUN apt-get update \
 && apt-get install -y --no-install-recommends adb git python3 make g++ \
 && rm -rf /var/lib/apt/lists/*

ARG WS_SCRCPY=v0.8.1
RUN git clone --depth 1 --branch "$WS_SCRCPY" https://github.com/NetrisTV/ws-scrcpy.git /opt/ws-scrcpy \
 && cd /opt/ws-scrcpy && npm install && npm run dist \
 && cd dist && npm install --omit=dev

WORKDIR /opt/ws-scrcpy/dist
# Serveur adb propre au conteneur (port 5038), pour ne pas gêner celui du poste (5037).
ENV ANDROID_ADB_SERVER_PORT=5038
CMD ["sh", "-c", "adb start-server && adb connect 127.0.0.1:5555 && exec node index.js"]
