# Chaîne de compilation Android sous Linux : JDK 21, SDK Android (ligne de commande) et Gradle.
# Utilisée par scripts/android.sh ; le cache Gradle vit dans ~/.local/share/classicpod-android (hors dépôt).
FROM eclipse-temurin:21-jdk-noble

ENV ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends unzip curl git \
 && rm -rf /var/lib/apt/lists/*

ARG CMDLINE_TOOLS_VERSION=11076708
RUN mkdir -p "$ANDROID_HOME/cmdline-tools" \
 && curl -fsSL -o /tmp/cmdline-tools.zip \
      "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS_VERSION}_latest.zip" \
 && unzip -q /tmp/cmdline-tools.zip -d "$ANDROID_HOME/cmdline-tools" \
 && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
 && rm /tmp/cmdline-tools.zip
ENV PATH=$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH

ARG COMPILE_SDK=36
ARG BUILD_TOOLS=36.0.0
# build-tools 35 : version attendue par le plugin Android (sinon retéléchargée à chaque compilation).
RUN yes | sdkmanager --licenses >/dev/null \
 && sdkmanager --install "platform-tools" "platforms;android-${COMPILE_SDK}" "build-tools;${BUILD_TOOLS}" "build-tools;35.0.0" >/dev/null \
 && chmod -R a+rwX "$ANDROID_HOME"

# Gradle (pour générer le wrapper ; la compilation passe ensuite par ./gradlew).
ARG GRADLE_VERSION=8.14.3
RUN curl -fsSL -o /tmp/gradle.zip "https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip" \
 && unzip -q /tmp/gradle.zip -d /opt && ln -s /opt/gradle-${GRADLE_VERSION}/bin/gradle /usr/local/bin/gradle \
 && rm /tmp/gradle.zip

WORKDIR /work
