import Foundation

// Réglages de l'app (enregistrés en JSON dans UserDefaults) et palettes de la maquette (maquettes/app-classicpod.html).

public struct BodyColor: Sendable { public let name: String; public let top: String; public let bottom: String }
public struct WheelColor: Sendable { public let name: String; public let fill: String; public let ring: String; public let ink: String; public let dark: Bool }
public struct AccentColor: Sendable { public let name: String; public let hex: String? }

public enum Palette {
    public static let bodies: [BodyColor] = [
        .init(name: "Graphite", top: "#3a3d42", bottom: "#1f2124"), .init(name: "Noir", top: "#232325", bottom: "#0b0b0c"),
        .init(name: "Argent", top: "#e6e7e9", bottom: "#b4b7bc"), .init(name: "Blanc", top: "#fbfbf9", bottom: "#dcdcd8"),
        .init(name: "Rouge", top: "#d23b43", bottom: "#8e1a22"), .init(name: "Bleu nuit", top: "#33487a", bottom: "#16213b"),
        .init(name: "Vert sauge", top: "#a3b8a1", bottom: "#6b8170"), .init(name: "Rose poudré", top: "#efcdc9", bottom: "#c79a95"),
        .init(name: "Or", top: "#ead7ad", bottom: "#bb9d66"), .init(name: "Orange", top: "#f39a4a", bottom: "#c8571c"),
        .init(name: "Noir profond", top: "#0a0a0a", bottom: "#000000"),
    ]
    public static let wheels: [WheelColor] = [
        .init(name: "Blanc", fill: "#f3f3f1", ring: "#d6d6d2", ink: "#a2a2a7", dark: false),
        .init(name: "Gris clair", fill: "#d4d5d8", ring: "#b9babe", ink: "#6f7075", dark: false),
        .init(name: "Argent", fill: "#c3c6ca", ring: "#a3a6ab", ink: "#f4f4f6", dark: false),
        .init(name: "Anthracite", fill: "#2c2e32", ring: "#3e4146", ink: "#d7d8dc", dark: true),
        .init(name: "Noir", fill: "#121314", ring: "#2a2b2e", ink: "#b8b8bd", dark: true),
        .init(name: "Crème", fill: "#efe6d4", ring: "#d8ccb4", ink: "#9a8d74", dark: false),
        .init(name: "Rouge", fill: "#b8262f", ring: "#8f1c24", ink: "#ffd7d9", dark: true),
        .init(name: "Bleu", fill: "#2d4f8f", ring: "#203a6b", ink: "#d3e0ff", dark: true),
        .init(name: "Nuit", fill: "#141517", ring: "#1b1c1f", ink: "#ffffff", dark: true),
    ]
    /// 0 = selon le style (bleu en Classique, orange en Moderne).
    public static let accents: [AccentColor] = [
        .init(name: "Selon le style", hex: nil), .init(name: "Bleu", hex: "#3d86d8"), .init(name: "Orange", hex: "#e8612c"),
        .init(name: "Rouge", hex: "#d6343c"), .init(name: "Rose", hex: "#e0558f"), .init(name: "Violet", hex: "#8a4fd1"),
        .init(name: "Vert", hex: "#2e9a5b"), .init(name: "Menthe", hex: "#16a796"), .init(name: "Jaune", hex: "#d99a00"),
        .init(name: "Graphite", hex: "#6b7280"),
    ]
}

public enum ScreenStyle: String, Codable, CaseIterable, Sendable {
    case classique, moderne
    public var label: String { self == .classique ? "Classique" : "Moderne" }
}

public enum ScreenTheme: String, Codable, CaseIterable, Sendable {
    case clair, sombre, auto
    public var label: String { switch self { case .clair: "Clair"; case .sombre: "Sombre"; case .auto: "Auto" } }
}

/// Style du carrousel des albums et des artistes.
public enum CarouselStyle: String, Codable, CaseIterable, Sendable {
    case diapositive, troisD, fondu, grille
    public var label: String {
        switch self { case .diapositive: "Diapositive"; case .troisD: "3D"; case .fondu: "Fondu"; case .grille: "Grille" }
    }
    public var next: CarouselStyle { let a = Self.allCases; return a[(a.firstIndex(of: self)! + 1) % a.count] }
}

/// Sensibilité de la molette : angle à parcourir pour un cran.
public enum WheelSensitivity: String, Codable, CaseIterable, Sendable {
    case lente, normale, rapide
    public var label: String { switch self { case .lente: "Lente"; case .normale: "Normale"; case .rapide: "Rapide" } }
    /// Degrés par cran.
    public var degreesPerStep: Double { switch self { case .lente: 30; case .normale: 22; case .rapide: 15 } }
    public var next: WheelSensitivity { let a = Self.allCases; return a[(a.firstIndex(of: self)! + 1) % a.count] }
}

/// Vibrations : aucune, faible, moyenne, forte.
public enum HapticLevel: String, Codable, CaseIterable, Sendable {
    case non, faible, moyenne, forte
    public var label: String { switch self { case .non: "Non"; case .faible: "Faible"; case .moyenne: "Moyenne"; case .forte: "Forte" } }
    public var next: HapticLevel { let a = Self.allCases; return a[(a.firstIndex(of: self)! + 1) % a.count] }
}

/// Taille du texte de l'écran (Réglages → Apparence).
public enum TextSize: String, Codable, CaseIterable, Sendable {
    case petit, moyen, grand
    public var label: String { switch self { case .petit: "Petit"; case .moyen: "Moyen"; case .grand: "Grand" } }
    public var scale: Double { switch self { case .petit: 1; case .moyen: 1.15; case .grand: 1.3 } }
    /// Lignes en moins dans les listes (pour garder des lignes lisibles).
    public var fewerRows: Int { switch self { case .petit: 0; case .moyen: 1; case .grand: 2 } }
    public var next: TextSize { let a = Self.allCases; return a[(a.firstIndex(of: self)! + 1) % a.count] }
}

public enum PlaylistOrder: String, Codable, Sendable {
    case playlist, recents
    public var label: String { self == .playlist ? "De la playlist" : "Récents d'abord" }
    public var toggled: PlaylistOrder { self == .playlist ? .recents : .playlist }
}

public struct AppSettings: Codable, Equatable, Sendable {
    // v1 (une seule connexion Synology) : lus seulement pour la reprise automatique en v2 (voir ConnectionStore).
    public var serverURL: String = ""
    public var account: String = ""
    public var gatewayURL: String = ""
    // Qualité
    public var wifiQuality: StreamQuality = .original
    public var cellularQuality: StreamQuality = .mp3_320
    // Sur l'iPhone (écoute hors ligne) : qualité des titres gardés, téléchargement autorisé en 4G / 5G.
    public var offlineQuality: StreamQuality = .mp3_320
    public var offlineCellular: Bool = false
    /// Guide de première utilisation déjà vu.
    public var guideSeen: Bool = false
    // Apparence
    public var style: ScreenStyle = .classique
    public var theme: ScreenTheme = .sombre
    public var body: Int = 10
    public var wheel: Int = 8
    public var accent: Int = 0
    public var immersive: Bool = false
    public var haptics: Bool = true
    public var hapticLevel: HapticLevel = .moyenne
    public var carouselStyle: CarouselStyle = .troisD
    public var wheelSensitivity: WheelSensitivity = .normale
    public var textSize: TextSize = .petit
    /// Photos d'artistes depuis Internet (Deezer) ; nil = valeur de l'édition (perso : oui, App Store : non).
    public var artistPhotos: Bool? = nil
    // Playlists
    public var defaultOrder: PlaylistOrder = .playlist
    public var deezerOrder: PlaylistOrder = .recents
    /// Ordre choisi par playlist (clé : identifiant Audio Station), repris à la prochaine ouverture.
    public var playlistOrders: [String: PlaylistOrder] = [:]

    public init() {}

    public var accentHex: String {
        Palette.accents[safe: accent]?.hex ?? (style == .classique ? "#3d86d8" : "#e8612c")
    }

    /// Ordre effectif d'une playlist.
    public func order(for playlistID: String, deezer: Bool) -> PlaylistOrder {
        playlistOrders[playlistID] ?? (deezer ? deezerOrder : defaultOrder)
    }

    /// Mémorise l'ordre choisi ; revenir à l'ordre par défaut efface le choix.
    public mutating func setOrder(_ order: PlaylistOrder, for playlistID: String, deezer: Bool) {
        if order == (deezer ? deezerOrder : defaultOrder) { playlistOrders[playlistID] = nil }
        else { playlistOrders[playlistID] = order }
    }

    // Décodage tolérant : un champ ajouté plus tard prend sa valeur par défaut.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        serverURL = (try? c.decode(String.self, forKey: .serverURL)) ?? d.serverURL
        account = (try? c.decode(String.self, forKey: .account)) ?? d.account
        gatewayURL = (try? c.decode(String.self, forKey: .gatewayURL)) ?? d.gatewayURL
        wifiQuality = (try? c.decode(StreamQuality.self, forKey: .wifiQuality)) ?? d.wifiQuality
        cellularQuality = (try? c.decode(StreamQuality.self, forKey: .cellularQuality)) ?? d.cellularQuality
        offlineQuality = (try? c.decode(StreamQuality.self, forKey: .offlineQuality)) ?? d.offlineQuality
        offlineCellular = (try? c.decode(Bool.self, forKey: .offlineCellular)) ?? d.offlineCellular
        guideSeen = (try? c.decode(Bool.self, forKey: .guideSeen)) ?? d.guideSeen
        style = (try? c.decode(ScreenStyle.self, forKey: .style)) ?? d.style
        theme = (try? c.decode(ScreenTheme.self, forKey: .theme)) ?? d.theme
        body = (try? c.decode(Int.self, forKey: .body)) ?? d.body
        wheel = (try? c.decode(Int.self, forKey: .wheel)) ?? d.wheel
        accent = (try? c.decode(Int.self, forKey: .accent)) ?? d.accent
        immersive = (try? c.decode(Bool.self, forKey: .immersive)) ?? d.immersive
        haptics = (try? c.decode(Bool.self, forKey: .haptics)) ?? d.haptics
        carouselStyle = (try? c.decode(CarouselStyle.self, forKey: .carouselStyle)) ?? d.carouselStyle
        wheelSensitivity = (try? c.decode(WheelSensitivity.self, forKey: .wheelSensitivity)) ?? d.wheelSensitivity
        textSize = (try? c.decode(TextSize.self, forKey: .textSize)) ?? d.textSize
        artistPhotos = try? c.decode(Bool.self, forKey: .artistPhotos)
        // Ancien réglage « Vibrations : Non » repris comme niveau « Non ».
        hapticLevel = (try? c.decode(HapticLevel.self, forKey: .hapticLevel)) ?? (haptics ? d.hapticLevel : .non)
        defaultOrder = (try? c.decode(PlaylistOrder.self, forKey: .defaultOrder)) ?? d.defaultOrder
        deezerOrder = (try? c.decode(PlaylistOrder.self, forKey: .deezerOrder)) ?? d.deezerOrder
        playlistOrders = (try? c.decode([String: PlaylistOrder].self, forKey: .playlistOrders)) ?? d.playlistOrders
    }

    static let key = "classicpod.reglages"

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        renameKey("molette.reglages", to: key, in: defaults)
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// Reprend une valeur enregistrée sous une ancienne clé (ex. « molette.* » → « classicpod.* »).
public func renameKey(_ old: String, to new: String, in defaults: UserDefaults = .standard) {
    guard defaults.object(forKey: new) == nil, let v = defaults.object(forKey: old) else { return }
    defaults.set(v, forKey: new)
    defaults.removeObject(forKey: old)
}

public extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
