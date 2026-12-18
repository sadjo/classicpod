package me.sadjo.classicpod.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

// Transfert Wi-Fi : petit serveur HTTP/1.1 actif tant que l'écran « Transfert Wi-Fi » est ouvert. Règles (analyse des
// requêtes, code d'accès, routes, fichiers) dans TransferCore, port de ios/Sources/ClassicPodCore/WifiTransfer.swift ;
// sur Android le serveur entier (TransferServer : ServerSocket, un fil par connexion, Connection: close) est ici.
//
// Routes : GET / (page), POST /api/code, GET /api/info, GET /api/fichiers, PUT et DELETE /api/fichiers/<chemin>.

/** En-tête d'une requête HTTP. */
class HTTPHead(
    val method: String,
    /** Chemin décodé, sans la requête (« /api/fichiers/Album/01 Titre.mp3 »). */
    val path: String,
    /** En-têtes, noms en minuscules. */
    val headers: Map<String, String>,
) {
    val contentLength: Long? get() = headers["content-length"]?.trimSpaces()?.toLongOrNull()

    companion object {
        /** Analyse l'en-tête (jusqu'à la ligne vide exclue). */
        fun parse(data: ByteArray): HTTPHead? {
            val text = strictUTF8(data) ?: String(data, Charsets.ISO_8859_1)
            val lines = text.split("\r\n").toMutableList()
            if (lines.isEmpty()) return null
            val first = lines.removeAt(0).split(" ").filter { it.isNotEmpty() }
            if (first.size < 2 || first.size > 3) return null
            val target = first[1].substringBefore('?')
            if (!target.startsWith("/")) return null
            // Décodage segment par segment (un « %2F » encodé reste dans son segment, et sera refusé ensuite).
            val segments = target.split("/").map { percentDecode(it) ?: return null }
            val decoded = segments.joinToString("/") { it.replace("/", "\u0000") }
            val headers = HashMap<String, String>()
            for (l in lines) {
                if (l.isEmpty()) continue
                val c = l.indexOf(':')
                if (c < 0) return null
                headers[l.substring(0, c).lowercase()] = l.substring(c + 1).trimSpaces()
            }
            return HTTPHead(first[0].uppercase(), decoded, headers)
        }

        /** Fin de l'en-tête dans les octets reçus (position après « \r\n\r\n »). */
        fun headerEnd(data: ByteArray, length: Int = data.size): Int? {
            for (i in 0..length - 4) {
                if (data[i] == '\r'.code.toByte() && data[i + 1] == '\n'.code.toByte() && data[i + 2] == '\r'.code.toByte() && data[i + 3] == '\n'.code.toByte()) return i + 4
            }
            return null
        }

        private fun strictUTF8(b: ByteArray): String? = try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(b)).toString()
        } catch (e: CharacterCodingException) { null }

        /** « %C3%89t%C3%A9 » → « Été » ; null si l'encodage est invalide. */
        fun percentDecode(s: String): String? {
            val out = ByteArrayOutputStream()
            var i = 0
            while (i < s.length) {
                val c = s[i]
                if (c == '%') {
                    if (i + 2 >= s.length) return null
                    val v = s.substring(i + 1, i + 3).toIntOrNull(16) ?: return null
                    out.write(v); i += 3
                } else {
                    out.write(c.toString().toByteArray(Charsets.UTF_8)); i++
                }
            }
            return strictUTF8(out.toByteArray())
        }
    }
}

class HTTPResponse(val status: Int, val headers: MutableMap<String, String> = mutableMapOf(), val body: ByteArray = ByteArray(0)) {
    companion object {
        fun json(status: Int, obj: Map<String, Any?>): HTTPResponse =
            HTTPResponse(status, mutableMapOf("Content-Type" to "application/json; charset=utf-8"), toJson(obj).toString().toByteArray())
        fun error(status: Int, message: String) = json(status, mapOf("erreur" to message))

        val reasons = mapOf(200 to "OK", 201 to "Created", 204 to "No Content", 100 to "Continue", 400 to "Bad Request", 401 to "Unauthorized",
            403 to "Forbidden", 404 to "Not Found", 405 to "Method Not Allowed", 411 to "Length Required", 413 to "Payload Too Large",
            415 to "Unsupported Media Type", 429 to "Too Many Requests", 500 to "Internal Server Error", 507 to "Insufficient Storage")

        /** Valeur Kotlin (Map, List, texte, nombre, booléen) → JSON, clés triées. */
        fun toJson(v: Any?): JsonElement = when (v) {
            null -> JsonNull
            is JsonElement -> v
            is Map<*, *> -> JsonObject(v.entries.sortedBy { it.key.toString() }.associate { it.key.toString() to toJson(it.value) })
            is Iterable<*> -> JsonArray(v.map(::toJson))
            is String -> JsonPrimitive(v)
            is Number -> JsonPrimitive(v)
            is Boolean -> JsonPrimitive(v)
            else -> JsonPrimitive(v.toString())
        }
    }

    /** Réponse complète (la connexion est fermée après chaque réponse). */
    val data: ByteArray
        get() {
            val all = HashMap(headers)
            all["Content-Length"] = body.size.toString()
            all["Connection"] = "close"
            all["Cache-Control"] = "no-store"
            val h = StringBuilder("HTTP/1.1 $status ${reasons[status] ?: "Status"}\r\n")
            for (k in all.keys.sorted()) h.append(k).append(": ").append(all[k]).append("\r\n")
            h.append("\r\n")
            return h.toString().toByteArray(Charsets.UTF_8) + body
        }
}

/** Règles du transfert : code à 4 chiffres, session, fichiers. Une instance par ouverture de l'écran. */
class TransferCore(
    val root: File,
    /** Page web (partage/transfert/index.html, copiée dans les ressources de l'app). */
    val page: ByteArray,
    val device: String,
    val formats: Set<String> = LocalFormats.android,
    val code: String = String.format(java.util.Locale.ROOT, "%04d", java.security.SecureRandom().nextInt(10000)),
    /** Espace libre (octets) ; marge gardée en plus de chaque fichier reçu. */
    var freeSpace: () -> Long,
) {
    /** Fichiers reçus ou supprimés (rescan, écran mis à jour). */
    @Volatile var onChange: ((String) -> Unit)? = null

    private val lock = Any()
    private val tokens = HashSet<String>()
    private var failures = 0

    companion object {
        const val margin: Long = 200L * 1024 * 1024
        const val maxFailures = 5
        const val filesPrefix = "/api/fichiers/"
    }

    // MARK: Session

    fun authorized(h: HTTPHead): Boolean {
        val cookie = h.headers["cookie"] ?: return false
        val values = cookie.split(";").map { it.trimSpaces() }
        synchronized(lock) { return values.any { it.startsWith("cp=") && it.substring(3) in tokens } }
    }

    fun login(body: ByteArray): HTTPResponse = synchronized(lock) {
        if (failures >= maxFailures) return HTTPResponse.error(429, "trop d'essais")
        val given = parseObject(body.toString(Charsets.UTF_8))["code"].str()
        if (given != code) {
            failures++
            return HTTPResponse.error(if (failures >= maxFailures) 429 else 403, "code faux")
        }
        failures = 0
        val token = UUID.randomUUID().toString().replace("-", "").uppercase()
        tokens += token
        val r = HTTPResponse.json(200, mapOf("ok" to true))
        r.headers["Set-Cookie"] = "cp=$token; Path=/; HttpOnly; SameSite=Strict"
        r
    }

    // MARK: Routes

    /** Requête complète (corps lu) hors envoi de fichier. */
    fun respond(h: HTTPHead, body: ByteArray = ByteArray(0)): HTTPResponse {
        if (h.method == "GET" && (h.path == "/" || h.path == "/index.html")) {
            return HTTPResponse(200, mutableMapOf("Content-Type" to "text/html; charset=utf-8",
                "Content-Security-Policy" to "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src 'self' data:"), page)
        }
        if (h.method == "POST" && h.path == "/api/code") return login(body)
        if (!h.path.startsWith("/api/")) return HTTPResponse.error(404, "introuvable")
        if (!authorized(h)) return HTTPResponse.error(401, "code requis")
        return when {
            h.method == "GET" && h.path == "/api/info" -> HTTPResponse.json(200, mapOf("nom" to "ClassicPod", "appareil" to device,
                "libre" to maxOf(0, freeSpace() - margin), "formats" to (formats + LocalFormats.images).sorted()))
            h.method == "GET" && h.path == "/api/fichiers" -> HTTPResponse.json(200, mapOf("fichiers" to listing(), "libre" to maxOf(0, freeSpace() - margin)))
            h.method == "DELETE" && h.path.startsWith(filesPrefix) -> delete(h.path.substring(filesPrefix.length))
            h.method == "PUT" -> HTTPResponse.error(400, "envoi incomplet")
            else -> HTTPResponse.error(405, "méthode non prise en charge")
        }
    }

    /** Fichiers présents (chemin, taille, date ISO). */
    fun listing(): List<Map<String, Any>> =
        LocalScanner.list(root, formats).audio.entries.sortedWith { a, b -> standardOrder.compare(a.key, b.key) }.map {
            mapOf("chemin" to it.key, "taille" to it.value.size,
                "date" to DateTimeFormatter.ISO_INSTANT.format(Instant.ofEpochSecond(it.value.modified.toLong())))
        }

    class Upload(val path: String, val target: File, val temporary: File, val length: Long)

    /** Début d'un envoi : fichier temporaire où écrire le corps, ou réponse d'erreur. */
    sealed class Start {
        class Accepted(val upload: Upload) : Start()
        class Refused(val response: HTTPResponse) : Start()
    }

    /** Début d'un envoi (PUT) : chemin, format, session et place vérifiés. */
    fun beginUpload(h: HTTPHead): Start {
        fun refuse(status: Int, message: String) = Start.Refused(HTTPResponse.error(status, message))
        if (h.method != "PUT" || !h.path.startsWith(filesPrefix)) return refuse(405, "méthode non prise en charge")
        if (!authorized(h)) return refuse(401, "code requis")
        val rel = safeRelativePath(h.path.substring(filesPrefix.length))
        if (rel == null || rel.contains("\u0000") || rel.split("/").any { it.startsWith(".") || it in LocalScanner.skipped }) {
            return refuse(400, "chemin refusé")
        }
        val ext = LocalFormats.extension(rel)
        if (ext !in formats && ext !in LocalFormats.images) return refuse(415, "format non accepté")
        val length = h.contentLength
        if (length == null || length < 0) return refuse(411, "taille requise")
        if (length + margin > freeSpace()) return refuse(507, "espace insuffisant")
        val target = File(root, rel)
        val tmp = File(target.parentFile, "." + target.name + ".part")
        try {
            target.parentFile?.mkdirs()
            tmp.writeBytes(ByteArray(0))
        } catch (e: IOException) { return refuse(500, "écriture impossible") }
        return Start.Accepted(Upload(rel, target, tmp, length))
    }

    /** Fin d'un envoi : fichier mis à sa place si tout le corps a été reçu. */
    fun finishUpload(u: Upload, received: Long): HTTPResponse {
        if (received != u.length) { u.temporary.delete(); return HTTPResponse.error(400, "envoi incomplet") }
        if (u.target.exists()) u.target.delete()
        if (!u.temporary.renameTo(u.target)) {
            u.temporary.delete()
            return HTTPResponse.error(500, "écriture impossible")
        }
        onChange?.invoke(u.path)
        return HTTPResponse.json(201, mapOf("chemin" to u.path))
    }

    fun cancelUpload(u: Upload) { u.temporary.delete() }

    fun delete(raw: String): HTTPResponse {
        val rel = safeRelativePath(raw)
        if (rel == null || rel.contains("\u0000")) return HTTPResponse.error(400, "chemin refusé")
        val f = File(root, rel)
        if (!f.exists()) return HTTPResponse.error(404, "introuvable")
        if (!f.deleteRecursively()) return HTTPResponse.error(500, "suppression impossible")
        onChange?.invoke(rel)
        return HTTPResponse(204)
    }
}

/**
 * Serveur HTTP du transfert : un fil par connexion, une requête par connexion (Connection: close). Le corps d'un envoi
 * est écrit au fil de l'eau dans le fichier temporaire (jamais gardé en mémoire).
 */
class TransferServer(val core: TransferCore) {
    @Volatile var port = 0; private set
    private var server: ServerSocket? = null
    private var pool: ExecutorService? = null

    companion object {
        const val maxHeader = 32 * 1024
        const val maxBody = 64 * 1024
        const val timeoutMs = 30_000
    }

    /** Démarre sur le port voulu, sinon le suivant libre (0 = port choisi par le système). Renvoie le port. */
    @Synchronized
    fun start(preferred: Int = 8080, attempts: Int = 20): Int {
        stop()
        var last: IOException? = null
        for (p in if (preferred == 0) listOf(0) else (preferred until preferred + attempts).toList()) {
            val s = ServerSocket()
            try {
                s.reuseAddress = true
                s.bind(InetSocketAddress(p))
            } catch (e: IOException) { runCatching { s.close() }; last = e; continue }
            server = s
            port = s.localPort
            val workers = Executors.newCachedThreadPool { r -> Thread(r, "transfert").apply { isDaemon = true } }
            pool = workers
            Thread({ acceptLoop(s, workers) }, "transfert-accueil").apply { isDaemon = true }.start()
            return port
        }
        throw last ?: IOException("aucun port libre")
    }

    @Synchronized
    fun stop() {
        runCatching { server?.close() }
        server = null
        pool?.shutdownNow()
        pool = null
    }

    val running: Boolean get() = server?.isClosed == false

    private fun acceptLoop(s: ServerSocket, workers: ExecutorService) {
        while (!s.isClosed) {
            val c = try { s.accept() } catch (e: IOException) { break }
            try { workers.execute { handle(c) } } catch (e: Exception) { runCatching { c.close() } }
        }
    }

    private fun handle(socket: Socket) {
        socket.use { sock ->
            try {
                sock.soTimeout = timeoutMs
                val input = sock.getInputStream()
                val out = sock.getOutputStream()
                // En-tête : lu jusqu'à la ligne vide ; le début éventuel du corps est gardé.
                val buf = ByteArray(maxHeader)
                var n = 0
                var end: Int? = null
                while (end == null) {
                    if (n == buf.size) { send(out, HTTPResponse.error(400, "en-tête trop long")); return }
                    val r = input.read(buf, n, buf.size - n)
                    if (r < 0) return
                    n += r
                    end = HTTPHead.headerEnd(buf, n)
                }
                val head = HTTPHead.parse(buf.copyOfRange(0, end - 4))
                if (head == null) { send(out, HTTPResponse.error(400, "requête invalide")); return }
                val extra = buf.copyOfRange(end, n)
                if (head.method == "PUT") { upload(head, extra, input, out); return }
                val length = head.contentLength ?: 0
                if (length > maxBody) { send(out, HTTPResponse.error(413, "corps trop long")); return }
                val body = ByteArrayOutputStream()
                body.write(extra, 0, minOf(extra.size.toLong(), length).toInt())
                val chunk = ByteArray(8192)
                while (body.size() < length) {
                    val r = input.read(chunk, 0, minOf(chunk.size.toLong(), length - body.size()).toInt())
                    if (r < 0) break
                    body.write(chunk, 0, r)
                }
                send(out, core.respond(head, body.toByteArray()))
            } catch (e: SocketException) {
                // connexion coupée par le navigateur
            } catch (e: IOException) {
                runCatching { send(sock.getOutputStream(), HTTPResponse.error(400, "envoi incomplet")) }
            }
        }
    }

    private fun upload(head: HTTPHead, extra: ByteArray, input: InputStream, out: OutputStream) {
        val u = when (val s = core.beginUpload(head)) {
            is TransferCore.Start.Refused -> { send(out, s.response); return }
            is TransferCore.Start.Accepted -> s.upload
        }
        if (head.headers["expect"]?.lowercase() == "100-continue") {
            out.write("HTTP/1.1 100 Continue\r\n\r\n".toByteArray()); out.flush()
        }
        var received = 0L
        try {
            u.temporary.outputStream().buffered(256 * 1024).use { f ->
                val first = minOf(extra.size.toLong(), u.length).toInt()
                f.write(extra, 0, first)
                received += first
                val chunk = ByteArray(64 * 1024)
                while (received < u.length) {
                    val r = input.read(chunk, 0, minOf(chunk.size.toLong(), u.length - received).toInt())
                    if (r < 0) break
                    f.write(chunk, 0, r)
                    received += r
                }
            }
        } catch (e: IOException) {
            core.cancelUpload(u)
            throw e
        }
        send(out, core.finishUpload(u, received))
    }

    private fun send(out: OutputStream, r: HTTPResponse) {
        out.write(r.data)
        out.flush()
    }
}
