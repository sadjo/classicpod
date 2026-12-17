// App Android ClassicPod (Jetpack Compose + Media3) : édition Google Play.
plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

/** Valeur d'une variable d'environnement ou d'une propriété Gradle (-P). */
fun setting(name: String): String? =
    System.getenv(name)?.takeIf { it.isNotBlank() } ?: (findProperty(name) as String?)?.takeIf { it.isNotBlank() }

android {
    namespace = "me.sadjo.classicpod"
    compileSdk = 36

    defaultConfig {
        applicationId = "me.sadjo.classicpod"
        minSdk = 26
        targetSdk = 36
        versionCode = setting("CLASSICPOD_VERSION_CODE")?.toInt() ?: 1
        versionName = setting("CLASSICPOD_VERSION_NAME") ?: "1.2"
        // Client ID de l'app Spotify de l'éditeur (pas un secret : connexion PKCE) et adresse d'assistance.
        buildConfigField("String", "SPOTIFY_CLIENT_ID", "\"${setting("CLASSICPOD_SPOTIFY_CLIENT_ID") ?: ""}\"")
        buildConfigField("String", "SUPPORT_EMAIL", "\"${setting("CLASSICPOD_SUPPORT_EMAIL") ?: ""}\"")
    }

    signingConfigs {
        // Clé d'envoi Google Play (CI) : fichier et mots de passe fournis par les variables CLASSICPOD_KEYSTORE…
        val store = setting("CLASSICPOD_KEYSTORE")
        if (store != null && file(store).exists()) {
            create("upload") {
                storeFile = file(store)
                storePassword = setting("CLASSICPOD_KEYSTORE_PASSWORD")
                keyAlias = setting("CLASSICPOD_KEY_ALIAS") ?: "upload"
                keyPassword = setting("CLASSICPOD_KEY_PASSWORD") ?: setting("CLASSICPOD_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfigs.findByName("upload")?.let { signingConfig = it }
        }
        debug {
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    packaging { resources.excludes += setOf("META-INF/*.kotlin_module", "META-INF/versions/**") }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":core"))
    implementation(libs.coroutines.android)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.icons)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.runtime)
    implementation(libs.lifecycle.process)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.session)
    implementation(libs.media3.datasource.okhttp)
    testImplementation(libs.junit)
}
