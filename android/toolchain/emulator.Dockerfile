# Émulateur Android sans fenêtre (essais de l'app sur le poste, sans téléphone) : image système API 35, x86_64.
# Lancé par scripts/android-emulateur.sh ; l'accélération KVM du poste est transmise au conteneur (/dev/kvm).
FROM classicpod-android:dev

RUN apt-get update \
 && apt-get install -y --no-install-recommends libpulse0 libnss3 libxcursor1 libxdamage1 libxcomposite1 libxi6 libxtst6 \
      libgl1 libdrm2 libxkbfile1 libasound2t64 libxrandr2 libxkbcommon0 libx11-xcb1 libbsd0 \
 && rm -rf /var/lib/apt/lists/*

ARG IMAGE="system-images;android-35;google_apis;x86_64"
RUN yes | sdkmanager --licenses >/dev/null \
 && sdkmanager --install emulator "$IMAGE" >/dev/null \
 && echo no | avdmanager create avd -n essai -k "$IMAGE" -d pixel_6 \
 && chmod -R a+rwX "$ANDROID_HOME" /root/.android 2>/dev/null; \
    mkdir -p /avd && mv /root/.android/avd/* /avd/ && chmod -R a+rwX /avd \
 && sed -i 's|^path=.*|path=/avd/essai.avd|' /avd/essai.ini
ENV PATH=$ANDROID_HOME/emulator:$PATH ANDROID_AVD_HOME=/avd
CMD ["emulator", "-avd", "essai", "-no-window", "-no-audio", "-gpu", "swiftshader_indirect", "-no-snapshot", "-no-boot-anim", "-memory", "3072"]
