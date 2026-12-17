package me.sadjo.classicpod.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.longOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

/** Client HTTP partagé (délais de 12 s comme l'app iPhone). */
object Http {
    @Volatile var client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(12, TimeUnit.SECONDS)
        .writeTimeout(12, TimeUnit.SECONDS)
        .build()

    val json = Json { ignoreUnknownKeys = true; isLenient = true; explicitNulls = false; coerceInputValues = true }
}

/** Réponse lue entièrement (corps + statut + en-têtes). */
class HttpResult(val code: Int, val body: ByteArray, private val headers: okhttp3.Headers) {
    fun header(name: String): String? = headers[name]
    val text: String get() = body.toString(Charsets.UTF_8)
    /** Objet JSON (vide si le corps n'en est pas un). */
    val json: JsonObject get() = parseObject(text)
}

/** Envoie une requête (annulable) et lit tout le corps ; les erreurs réseau deviennent des SourceError. */
suspend fun OkHttpClient.send(request: Request): HttpResult = try {
    val resp = newCall(request).await()
    resp.use { r -> HttpResult(r.code, withContext(Dispatchers.IO) { r.body?.bytes() ?: ByteArray(0) }, r.headers) }
} catch (e: SourceError) {
    throw e
} catch (e: kotlinx.coroutines.CancellationException) {
    throw e
} catch (e: Exception) {
    throw SourceError.network(e)
}

suspend fun Call.await(): Response = suspendCancellableCoroutine { cont ->
    enqueue(object : Callback {
        override fun onResponse(call: Call, response: Response) { cont.resumeWith(Result.success(response)) }
        override fun onFailure(call: Call, e: IOException) { if (!cont.isCancelled) cont.resumeWithException(e) }
    })
    cont.invokeOnCancellation { runCatching { cancel() } }
}

// MARK: - Lecture des réponses JSON (valeurs nombre ou texte selon les services)

fun parseObject(text: String): JsonObject =
    runCatching { Http.json.parseToJsonElement(text) as? JsonObject }.getOrNull() ?: JsonObject(emptyMap())

fun parseElement(text: String): JsonElement? = runCatching { Http.json.parseToJsonElement(text) }.getOrNull()

/** Texte d'une valeur (nombre converti) ; "" si absente. */
fun JsonElement?.str(): String = when (this) {
    null, JsonNull -> ""
    is JsonPrimitive -> if (isString) content else content.let { c -> if (c == "null") "" else c.removeSuffix(".0") }
    else -> ""
}

/** Entier d'une valeur (texte converti) ; null si absente ou invalide. */
fun JsonElement?.int(): Int? = when (this) {
    is JsonPrimitive -> if (this == JsonNull) null else longOrNull?.toInt() ?: content.toIntOrNull() ?: content.toDoubleOrNull()?.toInt()
    else -> null
}

fun JsonElement?.long(): Long? = when (this) {
    is JsonPrimitive -> if (this == JsonNull) null else longOrNull ?: content.toLongOrNull()
    else -> null
}

fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.let { if (it == JsonNull) null else it.booleanOrNull }

fun JsonElement?.obj(): JsonObject? = this as? JsonObject

/** Liste d'objets (éléments non objets ignorés). */
fun JsonElement?.objects(): List<JsonObject> = (this as? JsonArray)?.mapNotNull { it as? JsonObject } ?: emptyList()

fun JsonElement?.strings(): List<String>? = (this as? JsonArray)?.map { it.str() }

fun JsonObject.str(key: String): String = this[key].str()
fun JsonObject.int(key: String): Int? = this[key].int()
fun JsonObject.obj(key: String): JsonObject? = this[key].obj()
fun JsonObject.objects(key: String): List<JsonObject> = this[key].objects()

/** Encodage application/x-www-form-urlencoded (espace en %20), clés triées (stable pour les tests). */
fun formEncode(params: Map<String, String>): String =
    params.entries.sortedBy { it.key }.joinToString("&") { (k, v) -> percentEncode(k) + "=" + percentEncode(v) }

/** Encodage par pourcentage : seuls lettres, chiffres et « -._~ » restent tels quels. */
fun percentEncode(s: String): String {
    val sb = StringBuilder()
    for (b in s.toByteArray(Charsets.UTF_8)) {
        val c = b.toInt() and 0xff
        val ch = c.toChar()
        if (c < 0x80 && (ch.isLetterOrDigit() || ch in "-._~")) sb.append(ch)
        else sb.append('%').append("0123456789ABCDEF"[c shr 4]).append("0123456789ABCDEF"[c and 15])
    }
    return sb.toString()
}

/** Ajoute un chemin à une adresse de base (barres gérées). */
fun joinPath(base: String, path: String): String = base.trimEnd('/') + "/" + path.trimStart('/')
