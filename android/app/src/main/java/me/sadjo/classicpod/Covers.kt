package me.sadjo.classicpod

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import me.sadjo.classicpod.core.CoverRef
import me.sadjo.classicpod.core.MusicSource
import java.io.File
import java.security.MessageDigest

// Pochettes : mémoire + disque (cache/covers, images réduites à 400 px), préchargement en arrière-plan (port de Covers.swift).

class CoverStore(context: Context) {
    private val images = mutableStateMapOf<CoverRef, ImageBitmap>()
    private val missing = HashSet<CoverRef>()
    private val inflight = HashSet<CoverRef>()
    private val scope = MainScope()
    private var prefetchJob: Job? = null
    private val gate = Semaphore(4)
    /** Connexion d'une image (adresses à essayer). */
    var source: (String) -> MusicSource? = { null }
    private val dir = File(context.cacheDir, "covers").apply { mkdirs() }

    fun image(key: CoverRef): ImageBitmap? = images[key]

    private fun cacheFile(key: CoverRef) =
        File(dir, MessageDigest.getInstance("SHA-256").digest(key.cacheKey.toByteArray()).joinToString("") { "%02x".format(it) } + ".jpg")

    /** Demande une pochette (disque, sinon réseau) ; sans effet si elle est déjà là ou en cours. */
    fun request(key: CoverRef) {
        if (images.containsKey(key) || key in missing || key in inflight) return
        inflight += key
        scope.launch { try { gate.withPermit { load(key) } } finally { inflight -= key } }
    }

    /** Précharge une liste de pochettes (4 à la fois), sans bloquer l'interface. */
    fun prefetch(keys: List<CoverRef>) {
        val todo = keys.filter { !images.containsKey(it) && it !in missing }
        prefetchJob?.cancel()
        if (todo.isEmpty()) return
        prefetchJob = scope.launch { for (k in todo) { request(k); delay(5) } }
    }

    private suspend fun load(key: CoverRef) {
        val file = cacheFile(key)
        val disk = withContext(Dispatchers.IO) { if (file.exists()) BitmapFactory.decodeFile(file.path) else null }
        if (disk != null) { images[key] = disk.asImageBitmap(); return }
        val urls = listOfNotNull(key.url) + (source(key.source)?.let { s -> withContext(Dispatchers.Default) { runCatching { s.coverURLs(key) }.getOrDefault(emptyList()) } } ?: emptyList())
        var bytes: ByteArray? = null
        for (u in urls) { if (bytes == null) bytes = imageBytes(u) }
        val bmp = bytes?.let { b -> withContext(Dispatchers.Default) { squareSmall(b, 400) } }
        if (bmp == null) { missing += key; return }
        images[key] = bmp.asImageBitmap()
        withContext(Dispatchers.IO) { runCatching { file.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 85, it) } } }
    }

    /** Vide le cache disque et mémoire. */
    fun clear() {
        images.clear(); missing.clear()
        dir.listFiles()?.forEach { it.delete() }
    }
}

/** Recadre une image au carré (centre) et la réduit. */
fun squareSmall(bytes: ByteArray, side: Int): Bitmap? {
    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    var sample = 1
    while (minOf(opts.outWidth, opts.outHeight) / (sample * 2) >= side) sample *= 2
    val src = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
    val s = minOf(src.width, src.height)
    val sq = Bitmap.createBitmap(src, (src.width - s) / 2, (src.height - s) / 2, s, s)
    return if (s > side) Bitmap.createScaledBitmap(sq, side, side, true) else sq
}

/** Image d'une pochette, avec un dégradé et l'initiale tant qu'elle n'est pas chargée (ou s'il n'y en a pas). */
@Composable
fun CoverImage(model: AppModel, key: CoverRef, modifier: Modifier = Modifier, corner: Dp = 6.dp) {
    LaunchedEffect(key) { model.covers.request(key) }
    val img = model.covers.image(key)
    Box(modifier.aspectRatio(1f).clip(RoundedCornerShape(corner)), contentAlignment = Alignment.Center) {
        if (img != null) {
            Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        } else {
            val h = (key.label.fold(0) { a, c -> (a * 31 + c.code) % 360 }).toFloat()
            Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(
                Color.hsv(h, 0.45f, 0.55f), Color.hsv((h + 43f) % 360f, 0.55f, 0.3f)))))
            BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val size = with(LocalDensity.current) { (maxWidth * 0.5f).toSp() }
                Text(key.label.take(1).uppercase(), color = Color.White.copy(alpha = 0.35f), fontSize = size, fontWeight = FontWeight.Black)
            }
        }
    }
}

/** Image distante d'« En cours » (pochette) : chargée une fois, gardée en mémoire, deux nouvelles tentatives. */
object RemoteImageCache {
    private val cache = object : android.util.LruCache<String, ImageBitmap>(40) {}
    operator fun get(url: String): ImageBitmap? = cache.get(url)
    operator fun set(url: String, img: ImageBitmap) { cache.put(url, img) }
}

@Composable
fun rememberRemoteImage(url: String?): ImageBitmap? {
    var image by remember(url) { mutableStateOf(url?.let { RemoteImageCache[it] }) }
    LaunchedEffect(url) {
        if (url == null || image != null) return@LaunchedEffect
        for (attempt in 0 until 3) {
            val b = imageBytes(url)
            val bmp = b?.let { withContext(Dispatchers.Default) { squareSmall(it, 800) } }
            if (bmp != null) { val i = bmp.asImageBitmap(); RemoteImageCache[url] = i; image = i; return@LaunchedEffect }
            delay(600L * (attempt + 1))
        }
    }
    return image
}

/** Couleurs dominantes d'une image (haut et bas), un peu ravivées : étiquette du disque pour Spotify. */
fun artworkPalette(img: ImageBitmap): List<Color> {
    val small = Bitmap.createScaledBitmap(img.asAndroidBitmap(), 2, 2, true)
    fun mean(a: Int, b: Int): Color {
        val p1 = small.getPixel(a % 2, a / 2); val p2 = small.getPixel(b % 2, b / 2)
        val r = ((p1 shr 16 and 0xff) + (p2 shr 16 and 0xff)) / 510f
        val g = ((p1 shr 8 and 0xff) + (p2 shr 8 and 0xff)) / 510f
        val bl = ((p1 and 0xff) + (p2 and 0xff)) / 510f
        val hsv = FloatArray(3)
        android.graphics.Color.RGBToHSV((r * 255).toInt(), (g * 255).toInt(), (bl * 255).toInt(), hsv)
        return Color.hsv(hsv[0], minOf(1f, hsv[1] * 1.25f), (hsv[2] * 1.1f).coerceIn(0.3f, 0.85f))
    }
    return listOf(mean(0, 1), mean(2, 3))
}
