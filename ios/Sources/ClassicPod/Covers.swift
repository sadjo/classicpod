#if os(iOS)
import CryptoKit
import ClassicPodCore
import SwiftUI

/// Pochette d'un album, image d'un artiste ou d'un titre (modèle commun, ClassicPodCore).
typealias CoverKey = CoverRef

extension AppModel {
    /// Photos d'artistes depuis Internet (Deezer) : édition perso seulement, activées sauf choix contraire.
    var artistPhotosEnabled: Bool {
        false
    }

    /// Réglages → Apparence : ligne « Photos d'artistes » (édition perso).
    func artistPhotosItems() -> [MenuItem] {
        []
    }
}

extension CoverRef {
    var cacheName: String { SHA256.hash(data: Data(cacheKey.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg" }
}

/// Cache des pochettes : mémoire + disque (Caches/covers, images réduites à 400 px), préchargement en arrière-plan.
@MainActor @Observable
final class CoverStore {
    private(set) var images: [CoverKey: UIImage] = [:]
    private var missing: Set<CoverKey> = []
    private var inflight: Set<CoverKey> = []
    /// Préchargement : pochettes prêtes / demandées.
    private(set) var prefetchDone = 0
    private(set) var prefetchTotal = 0
    private var prefetchTask: Task<Void, Never>?

    /// Connexion d'une image (adresses à essayer).
    var source: (String) -> MusicSource? = { _ in nil }
    /// Photos d'artistes depuis Internet (Deezer) activées.
    var artistPhotos: () -> Bool = { false }

    /// Réglage des photos d'artistes changé : images d'artistes oubliées (rechargées à l'affichage).
    func forgetArtists() {
        images = images.filter { $0.key.kind != .artist }
        missing = missing.filter { $0.kind != .artist }
    }

    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func image(_ key: CoverKey) -> UIImage? { images[key] }
    func isMissing(_ key: CoverKey) -> Bool { missing.contains(key) }

    /// Demande une pochette (disque, sinon réseau) ; sans effet si elle est déjà là ou en cours.
    func request(_ key: CoverKey) {
        guard images[key] == nil, !missing.contains(key), !inflight.contains(key) else { return }
        inflight.insert(key)
        Task { await load(key); inflight.remove(key) }
    }

    /// Précharge une liste de pochettes (4 à la fois), sans bloquer l'interface.
    func prefetch(_ keys: [CoverKey]) {
        let todo = keys.filter { images[$0] == nil && !missing.contains($0) }
        prefetchTask?.cancel()
        prefetchTotal = keys.count
        prefetchDone = keys.count - todo.count
        guard !todo.isEmpty else { return }
        prefetchTask = Task {
            await withTaskGroup(of: Void.self) { group in
                var it = todo.makeIterator()
                for _ in 0..<4 { if let k = it.next() { group.addTask { await self.loadIfNeeded(k) } } }
                while await group.next() != nil {
                    if Task.isCancelled { group.cancelAll(); break }
                    self.prefetchDone += 1
                    if let k = it.next() { group.addTask { await self.loadIfNeeded(k) } }
                }
            }
        }
    }

    private func loadIfNeeded(_ key: CoverKey) async {
        guard images[key] == nil, !missing.contains(key), !inflight.contains(key) else { return }
        inflight.insert(key)
        await load(key)
        inflight.remove(key)
    }

    private func load(_ key: CoverKey) async {
        let src = source(key.source)
        // Artiste d'une bibliothèque sans photo (Synology, Subsonic, Jellyfin, fichiers) : photo Deezer d'abord,
        // gardée dans un fichier à part (l'image de repli, une pochette d'album, reste sous l'autre nom).
        let photo = key.kind == .artist && artistPhotos() && ![.deezer, .spotify].contains(src?.kind)
        let file = dir.appendingPathComponent(photo ? key.cacheName.replacingOccurrences(of: ".jpg", with: "-photo.jpg") : key.cacheName)
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) { images[key] = img; return }
        var urls = key.url.map { [$0] } ?? []
        urls += await src?.coverURLs(key) ?? []
        var data: Data?
        for u in urls where data == nil { data = await Self.imageData(u) }
        guard let data, let img = UIImage(data: data) else { missing.insert(key); return }
        let small = Self.downscale(Self.squareCrop(img), to: 400)
        images[key] = small
        if let jpg = small.jpegData(compressionQuality: 0.85) { try? jpg.write(to: file, options: .atomic) }
    }

    /// Télécharge une image ; nil si la réponse n'est pas une image (pas de pochette).
    static func imageData(_ url: URL) async -> Data? {
        if url.isFileURL { return try? Data(contentsOf: url) }
        var req = URLRequest(url: url); req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("image"), data.count > 200 else { return nil }
        return data
    }

    /// Recadre une image au carré (centre).
    static func squareCrop(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = cg.width, h = cg.height, side = min(w, h)
        guard w != h, let c = cg.cropping(to: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)) else { return img }
        return UIImage(cgImage: c, scale: img.scale, orientation: img.imageOrientation)
    }

    static func downscale(_ img: UIImage, to side: CGFloat) -> UIImage {
        let s = img.size
        guard max(s.width, s.height) > side else { return img }
        let k = side / max(s.width, s.height)
        let size = CGSize(width: s.width * k, height: s.height * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Vide le cache disque et mémoire (Réglages).
    func clear() {
        images = [:]; missing = []
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// Image d'une pochette, avec un dégradé et l'initiale tant qu'elle n'est pas chargée (ou s'il n'y en a pas).
struct CoverImage: View {
    @Environment(AppModel.self) private var model
    let key: CoverKey
    var corner: CGFloat = 6

    var body: some View {
        let img = model.covers.image(key)
        // Vignette toujours carrée (1:1) : l'image est recadrée au centre, jamais déformée ni débordante.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
        ZStack {
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                let h = Double(key.label.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
                LinearGradient(colors: [Color(hue: h, saturation: 0.45, brightness: 0.55),
                                        Color(hue: (h + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.3)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(String(key.label.prefix(1)).uppercased())
                    .font(.system(size: 60, weight: .heavy)).foregroundStyle(.white.opacity(0.35))
                    .minimumScaleFactor(0.2)
            }
        }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .onAppear { model.covers.request(key) }
    }
}
#endif
