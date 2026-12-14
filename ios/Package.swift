// swift-tools-version: 6.0
// ClassicPod : lecteur de musique iPhone à molette, connexions Synology Audio Station, Subsonic / OpenSubsonic,
// Jellyfin / Emby et Spotify. Compilé et installé avec xtool ; ClassicPodCore se teste aussi sous Linux (swift test).
import PackageDescription

let edition: [SwiftSetting] = [.define("CLASSICPOD_APPSTORE")]

let package = Package(
    name: "ClassicPod",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // Un projet xtool contient exactement une bibliothèque : l'app.
        .library(name: "ClassicPod", targets: ["ClassicPod"]),
    ],
    dependencies: [
        // Kit officiel de Spotify pour iOS (App Remote) : réveille l'app Spotify, lance la lecture et revient dans ClassicPod.
        .package(url: "https://github.com/spotify/ios-sdk", from: "5.0.1"),
    ],
    targets: [
        // Modèle commun, connexions, réglages : sans interface, compilable sous Linux.
        .target(name: "ClassicPodCore", swiftSettings: edition),
        // App SwiftUI (iOS).
        .target(name: "ClassicPod", dependencies: [
                    "ClassicPodCore",
                    .product(name: "SpotifyiOS", package: "ios-sdk", condition: .when(platforms: [.iOS])),
                ],
                swiftSettings: [.swiftLanguageMode(.v5)] + edition),
        .testTarget(name: "ClassicPodCoreTests", dependencies: ["ClassicPodCore"], swiftSettings: edition),
    ]
)
