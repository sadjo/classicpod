import Foundation

// Transfert Wi-Fi : petit serveur HTTP/1.1 actif tant que l'écran « Transfert Wi-Fi » est ouvert. Cette partie (analyse
// des requêtes, code d'accès, routes, fichiers) est indépendante du réseau : l'app ne fait que lire et écrire sur la
// connexion (NWListener sur l'iPhone).
//
// Routes : GET / (page), POST /api/code, GET /api/info, GET /api/fichiers, PUT et DELETE /api/fichiers/<chemin>.

/// En-tête d'une requête HTTP.
public struct HTTPHead: Sendable {
    public var method: String
    /// Chemin décodé, sans la requête (« /api/fichiers/Album/01 Titre.mp3 »).
    public var path: String
    /// En-têtes, noms en minuscules.
    public var headers: [String: String]

    public var contentLength: Int64? { headers["content-length"].flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }

    /// Analyse l'en-tête (jusqu'à la ligne vide exclue).
    public static func parse(_ data: Data) -> HTTPHead? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2, first.count <= 3 else { return nil }
        var target = String(first[1])
        if let q = target.firstIndex(of: "?") { target = String(target[..<q]) }
        guard target.hasPrefix("/") else { return nil }
        // Décodage segment par segment (un « %2F » encodé reste dans son segment, et sera refusé ensuite).
        let segments = target.split(separator: "/", omittingEmptySubsequences: false).map { seg -> String? in
            String(seg).removingPercentEncoding
        }
        guard !segments.contains(where: { $0 == nil }) else { return nil }
        let decoded = segments.map { $0!.replacingOccurrences(of: "/", with: "\u{0}") }.joined(separator: "/")
        var headers: [String: String] = [:]
        for l in lines where !l.isEmpty {
            guard let c = l.firstIndex(of: ":") else { return nil }
            headers[l[..<c].lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPHead(method: String(first[0]).uppercased(), path: decoded, headers: headers)
    }

    /// Fin de l'en-tête dans les octets reçus (position après « \r\n\r\n »).
    public static func headerEnd(_ data: Data) -> Int? {
        data.range(of: Data("\r\n\r\n".utf8)).map(\.upperBound)
    }
}

public struct HTTPResponse: Error, Sendable {
    public var status: Int
    public var headers: [String: String] = [:]
    public var body = Data()

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status; self.headers = headers; self.body = body
    }
    public static func json(_ status: Int, _ object: Any) -> HTTPResponse {
        let d = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: d)
    }
    public static func error(_ status: Int, _ message: String) -> HTTPResponse { json(status, ["erreur": message]) }

    static let reasons = [200: "OK", 201: "Created", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                          404: "Not Found", 405: "Method Not Allowed", 411: "Length Required", 413: "Payload Too Large",
                          415: "Unsupported Media Type", 429: "Too Many Requests", 500: "Internal Server Error",
                          507: "Insufficient Storage"]

    /// Réponse complète (la connexion est fermée après chaque réponse).
    public var data: Data {
        var h = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "Status")\r\n"
        var all = headers
        all["Content-Length"] = String(body.count)
        all["Connection"] = "close"
        all["Cache-Control"] = "no-store"
        for (k, v) in all.sorted(by: { $0.key < $1.key }) { h += "\(k): \(v)\r\n" }
        h += "\r\n"
        return Data(h.utf8) + body
    }
}

/// Règles du transfert : code à 4 chiffres, session, fichiers. Une instance par ouverture de l'écran.
public final class TransferCore: @unchecked Sendable {
    public let root: URL
    public let code: String
    public let formats: Set<String>
    public let device: String
    /// Page web (partage/transfert/index.html, copiée dans les ressources de l'app).
    public let page: Data
    /// Espace libre (octets) ; marge gardée en plus de chaque fichier reçu.
    public var freeSpace: () -> Int64
    public static let margin: Int64 = 200 * 1024 * 1024
    /// Fichiers reçus ou supprimés (rescan, écran mis à jour).
    public var onChange: (@Sendable (String) -> Void)?

    private let lock = NSLock()
    private var tokens = Set<String>()
    private var failures = 0
    public static let maxFailures = 5

    public init(root: URL, page: Data, device: String, formats: Set<String> = LocalFormats.apple,
                code: String = String(format: "%04d", Int.random(in: 0...9999)), freeSpace: @escaping () -> Int64) {
        self.root = root; self.page = page; self.device = device; self.formats = formats; self.code = code; self.freeSpace = freeSpace
    }

    // MARK: Session

    func authorized(_ h: HTTPHead) -> Bool {
        guard let cookie = h.headers["cookie"] else { return false }
        let values = cookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        lock.lock(); defer { lock.unlock() }
        return values.contains { $0.hasPrefix("cp=") && tokens.contains(String($0.dropFirst(3))) }
    }

    func login(_ body: Data) -> HTTPResponse {
        lock.lock(); defer { lock.unlock() }
        guard failures < Self.maxFailures else { return .error(429, "trop d'essais") }
        let given = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["code"].map { "\($0)" } ?? ""
        guard given == code else { failures += 1; return .error(failures >= Self.maxFailures ? 429 : 403, "code faux") }
        failures = 0
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        tokens.insert(token)
        var r = HTTPResponse.json(200, ["ok": true])
        r.headers["Set-Cookie"] = "cp=\(token); Path=/; HttpOnly; SameSite=Strict"
        return r
    }

    // MARK: Routes

    static let filesPrefix = "/api/fichiers/"

    /// Requête complète (corps lu) hors envoi de fichier.
    public func respond(_ h: HTTPHead, body: Data = Data()) -> HTTPResponse {
        switch (h.method, h.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return HTTPResponse(status: 200, headers: ["Content-Type": "text/html; charset=utf-8",
                                                       "Content-Security-Policy": "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src 'self' data:"],
                                body: page)
        case ("POST", "/api/code"):
            return login(body)
        default: break
        }
        guard h.path.hasPrefix("/api/") else { return .error(404, "introuvable") }
        guard authorized(h) else { return .error(401, "code requis") }
        switch h.method {
        case "GET" where h.path == "/api/info":
            return .json(200, ["nom": "ClassicPod", "appareil": device, "libre": max(0, freeSpace() - Self.margin), "formats": formats.union(LocalFormats.images).sorted()])
        case "GET" where h.path == "/api/fichiers":
            return .json(200, ["fichiers": listing(), "libre": max(0, freeSpace() - Self.margin)])
        case "DELETE" where h.path.hasPrefix(Self.filesPrefix):
            return delete(String(h.path.dropFirst(Self.filesPrefix.count)))
        case "PUT":
            return .error(400, "envoi incomplet")
        default:
            return .error(405, "méthode non prise en charge")
        }
    }

    /// Fichiers présents (chemin, taille, date ISO).
    public func listing() -> [[String: Any]] {
        let iso = ISO8601DateFormatter()
        return LocalScanner.list(root: root, formats: formats).audio
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { ["chemin": $0.key, "taille": $0.value.0, "date": iso.string(from: Date(timeIntervalSince1970: $0.value.1))] }
    }

    /// Début d'un envoi (PUT) : chemin, format, session et place vérifiés. Renvoie le fichier temporaire où écrire le
    /// corps, ou la réponse d'erreur.
    public func beginUpload(_ h: HTTPHead) -> Result<Upload, HTTPResponse> {
        guard h.method == "PUT", h.path.hasPrefix(Self.filesPrefix) else { return .failure(.error(405, "méthode non prise en charge")) }
        guard authorized(h) else { return .failure(.error(401, "code requis")) }
        guard let rel = safeRelativePath(String(h.path.dropFirst(Self.filesPrefix.count))), !rel.contains("\u{0}"),
              !rel.split(separator: "/").contains(where: { $0.hasPrefix(".") || LocalScanner.skipped.contains(String($0)) }) else {
            return .failure(.error(400, "chemin refusé"))
        }
        let ext = (rel as NSString).pathExtension.lowercased()
        guard formats.contains(ext) || LocalFormats.images.contains(ext) else { return .failure(.error(415, "format non accepté")) }
        guard let length = h.contentLength, length >= 0 else { return .failure(.error(411, "taille requise")) }
        guard length + Self.margin <= freeSpace() else { return .failure(.error(507, "espace insuffisant")) }
        let target = root.appendingPathComponent(rel)
        let tmp = target.deletingLastPathComponent().appendingPathComponent("." + target.lastPathComponent + ".part")
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
        } catch { return .failure(.error(500, "écriture impossible")) }
        return .success(Upload(path: rel, target: target, temporary: tmp, length: length))
    }

    /// Fin d'un envoi : fichier mis à sa place si tout le corps a été reçu.
    public func finishUpload(_ u: Upload, received: Int64) -> HTTPResponse {
        let fm = FileManager.default
        guard received == u.length else { try? fm.removeItem(at: u.temporary); return .error(400, "envoi incomplet") }
        do {
            if fm.fileExists(atPath: u.target.path) { try fm.removeItem(at: u.target) }
            try fm.moveItem(at: u.temporary, to: u.target)
        } catch {
            try? fm.removeItem(at: u.temporary)
            return .error(500, "écriture impossible")
        }
        onChange?(u.path)
        return .json(201, ["chemin": u.path])
    }

    public func cancelUpload(_ u: Upload) { try? FileManager.default.removeItem(at: u.temporary) }

    func delete(_ raw: String) -> HTTPResponse {
        guard let rel = safeRelativePath(raw), !rel.contains("\u{0}") else { return .error(400, "chemin refusé") }
        let u = root.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: u.path) else { return .error(404, "introuvable") }
        do { try FileManager.default.removeItem(at: u) } catch { return .error(500, "suppression impossible") }
        onChange?(rel)
        return HTTPResponse(status: 204)
    }

    public struct Upload: Sendable {
        public var path: String
        public var target: URL
        public var temporary: URL
        public var length: Int64
    }
}
