package me.sadjo.classicpod

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import me.sadjo.classicpod.core.HapticLevel
import me.sadjo.classicpod.core.tr
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

// Services du téléphone : coffre des secrets (équivalent du trousseau), vibrations, réseau, batterie.

/**
 * Coffre des secrets (sessions, jetons, mots de passe Subsonic) : chiffrés en AES-GCM par une clé du Keystore Android,
 * qui ne quitte jamais le téléphone. Clés « <id de la connexion>.<nom> ».
 */
class Secrets(context: Context) {
    private val prefs = context.getSharedPreferences("classicpod.secrets", Context.MODE_PRIVATE)
    private val alias = "classicpod.secrets"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        return g.generateKey()
    }

    operator fun get(name: String): String? {
        val v = prefs.getString(name, null) ?: return null
        return runCatching {
            val raw = Base64.decode(v, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12))
            String(c.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8)
        }.getOrNull()
    }

    operator fun set(name: String, value: String?) {
        if (value == null) { prefs.edit().remove(name).apply(); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val out = c.iv + c.doFinal(value.toByteArray(Charsets.UTF_8))
        prefs.edit().putString(name, Base64.encodeToString(out, Base64.NO_WRAP)).apply()
    }
}

/** Vibrations : un cran de molette (léger) et un clic (plus franc), selon le niveau choisi. */
class Haptics(context: Context) {
    var level: HapticLevel = HapticLevel.moyenne
    private val vibrator: Vibrator? =
        if (Build.VERSION.SDK_INT >= 31) (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        else @Suppress("DEPRECATION") (context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator)

    private fun play(ms: Long, amplitude: Int) {
        val v = vibrator ?: return
        if (level == HapticLevel.non || !v.hasVibrator()) return
        val amp = if (v.hasAmplitudeControl()) amplitude else VibrationEffect.DEFAULT_AMPLITUDE
        runCatching { v.vibrate(VibrationEffect.createOneShot(ms, amp)) }
    }

    fun tick() = when (level) {
        HapticLevel.non -> Unit
        HapticLevel.faible -> play(6, 70)
        HapticLevel.moyenne -> play(8, 140)
        HapticLevel.forte -> play(10, 255)
    }

    fun click() = when (level) {
        HapticLevel.non -> Unit
        HapticLevel.faible -> play(12, 110)
        HapticLevel.moyenne -> play(16, 200)
        HapticLevel.forte -> play(20, 255)
    }
}

/** Réseau du téléphone (Wi-Fi, données mobiles, rien). */
class NetworkWatch(context: Context) {
    var online by mutableStateOf(true); private set
    /** Réseau facturé à l'usage (4G / 5G) : qualité et téléchargements « données mobiles ». */
    var onCellular by mutableStateOf(false); private set
    var onReconnect: (() -> Unit)? = null
    private val main = Handler(Looper.getMainLooper())

    init {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        online = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        onCellular = caps != null && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, c: NetworkCapabilities) {
                val up = c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                val metered = !c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                main.post { update(up, metered) }
            }
            override fun onLost(network: Network) { main.post { update(false, onCellular) } }
        })
    }

    private fun update(up: Boolean, metered: Boolean) {
        val was = online
        online = up; onCellular = metered
        if (up && !was) onReconnect?.invoke()
    }
}

/** Niveau et charge de la batterie (mode immersif : la barre d'état est masquée). */
class BatteryWatch(context: Context) {
    var level by mutableStateOf(-1); private set
    var charging by mutableStateOf(false); private set

    init {
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) { read(i) }
        }
        val i = if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(r, IntentFilter(Intent.ACTION_BATTERY_CHANGED), Context.RECEIVER_NOT_EXPORTED)
                else context.registerReceiver(r, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        i?.let(::read)
    }

    private fun read(i: Intent) {
        val l = i.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val s = i.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        level = if (l >= 0 && s > 0) l * 100 / s else -1
        val st = i.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        charging = st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_FULL
    }
}

/** Taille lisible (« 1,2 Go »). */
fun formatBytes(n: Long): String = when {
    n >= 1L shl 30 -> tr("{0} Go", String.format(java.util.Locale.FRENCH, "%.1f", n / 1073741824.0))
    n >= 1L shl 20 -> tr("{0} Mo", String.format(java.util.Locale.FRENCH, "%.1f", n / 1048576.0))
    n >= 1L shl 10 -> tr("{0} Ko", n / 1024)
    else -> tr("{0} octets", n)
}
