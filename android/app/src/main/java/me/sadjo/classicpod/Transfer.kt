package me.sadjo.classicpod

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.sadjo.classicpod.core.TransferCore
import me.sadjo.classicpod.core.TransferServer
import me.sadjo.classicpod.core.tr
import java.net.Inet4Address
import java.net.NetworkInterface

// Transfert Wi-Fi : serveur actif tant que l'écran est ouvert (arrêté à la fermeture et en arrière-plan, repris au
// retour), écran gardé allumé, adresse http://<IP Wi-Fi>:<port> et code à 4 chiffres (nouveau à chaque ouverture).
// Page servie : assets/transfert/index.html (copie de partage/transfert/index.html, scripts/transfert-web.sh).

class TransferSession(val core: TransferCore) {
    val server = TransferServer(core)
    var address by mutableStateOf<String?>(null)
    var running by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    /** Fichiers reçus ou supprimés (plus récent d'abord). */
    val events = mutableStateListOf<String>()
    var received by mutableStateOf(0)
}

/** Adresse IPv4 privée du téléphone sur le Wi-Fi (sinon sur un autre réseau local). */
fun wifiAddress(): String? = runCatching {
    NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }
        .sortedBy { if (it.name.startsWith("wlan")) 0 else if (it.name.startsWith("eth")) 1 else 2 }
        .flatMap { it.inetAddresses.toList() }.filterIsInstance<Inet4Address>().firstOrNull { it.isSiteLocalAddress }?.hostAddress
}.getOrNull()

private fun AppModel.deviceName(): String =
    runCatching { android.provider.Settings.Global.getString(context.contentResolver, android.provider.Settings.Global.DEVICE_NAME) }.getOrNull()
        ?: Build.MODEL ?: "Android"

fun AppModel.transferScreen(): Screen {
    stopTransfer()
    val page = runCatching { context.assets.open("transfert/index.html").use { it.readBytes() } }.getOrElse { "<p>ClassicPod</p>".toByteArray() }
    val core = TransferCore(local.root, page, deviceName(), freeSpace = { runCatching { StatFs(context.filesDir.path).availableBytes }.getOrDefault(0L) })
    val session = TransferSession(core)
    val main = Handler(Looper.getMainLooper())
    core.onChange = { path ->
        main.post {
            val deleted = !java.io.File(local.root, path).exists()
            if (!deleted) session.received++
            session.events.add(0, if (deleted) "✕ $path" else path)
            while (session.events.size > 50) session.events.removeAt(session.events.size - 1)
            local.rescanSoon()
            refreshAll()
        }
    }
    transfer = session
    val s = Screen(tr("Transfert Wi-Fi"), build = {
        val items = mutableListOf<MenuItem>()
        val addr = session.address
        when {
            session.error != null -> items += MenuItem(tr("⚠ Serveur arrêté"), session.error, action = { startTransfer(); top.refresh() })
            !session.running -> items += MenuItem(tr("Démarrage…"))
            addr == null -> items += MenuItem(tr("⚠ Pas de Wi-Fi"), tr("connectez le téléphone au même réseau que l'ordinateur"),
                action = { startTransfer(); top.refresh() })
            else -> items += MenuItem(addr, tr("à ouvrir dans le navigateur de l'ordinateur (même Wi-Fi)"))
        }
        items += MenuItem(tr("Code"), tr("demandé par la page"), session.core.code)
        items += MenuItem(tr("Fichiers reçus"), tr("rangés dans « Mes fichiers »"), "${session.received}")
        items += session.events.take(20).map { MenuItem(it.substringAfterLast('/'), it.substringBeforeLast('/', "").removePrefix("✕ ").ifEmpty { null }) }
        items += MenuItem(tr("Terminer"), tr("le serveur s'arrête en quittant cet écran"), action = { pop() })
        items
    })
    s.onCancel = {
        stopTransfer()
        local.rescan()
    }
    s.sourceID = localConnection()?.id
    startTransfer()
    return s
}

/** (Re)démarre le serveur de la session ouverte (port 8080 ou le suivant libre). */
fun AppModel.startTransfer() {
    val session = transfer ?: return
    keepScreenOn = true
    scope.launch {
        try {
            val port = withContext(Dispatchers.IO) { session.server.start(8080) }
            session.running = true
            session.error = null
            session.address = wifiAddress()?.let { "http://$it:$port" }
        } catch (e: Exception) {
            session.running = false
            session.error = e.message ?: e.toString()
        }
        refreshAll()
    }
}

/** Arrêt du serveur ; `pause` = arrière-plan (repris au retour au premier plan). */
fun AppModel.stopTransfer(pause: Boolean = false) {
    val session = transfer ?: return
    val server = session.server
    scope.launch(Dispatchers.IO) { server.stop() }
    session.running = false
    keepScreenOn = false
    if (!pause) transfer = null
    else session.error = tr("arrêté : app en arrière-plan · appui court : reprendre")
    refreshAll()
}

/** Retour au premier plan : serveur repris si l'écran du transfert est encore ouvert. */
fun AppModel.resumeTransfer() {
    val session = transfer ?: return
    if (stack.none { it.title == tr("Transfert Wi-Fi") }) { transfer = null; return }
    session.error = null
    startTransfer()
}
