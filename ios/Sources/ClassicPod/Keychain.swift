#if os(iOS)
import Foundation
import Security
import CoreHaptics
import UIKit
import ClassicPodCore

/// Trousseau de l'iPhone : session Audio Station (sid) et jeton d'appareil DSM (did). Jamais le mot de passe.
enum Keychain {
    private static let service = "me.sadjo.classicpod"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ key: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Retours haptiques (Core Haptics : plus forts et plus nets que UIImpactFeedbackGenerator) :
/// un cran de molette, un clic de bouton ; intensité réglable (Apparence → Vibrations).
@MainActor enum Haptics {
    static var level: HapticLevel = .moyenne

    private static var engine: CHHapticEngine?
    private static let fallback = UIImpactFeedbackGenerator(style: .heavy)

    /// (intensité, netteté) pour un cran de molette et pour un clic, selon le niveau.
    private static var tickParams: (Float, Float) {
        switch level { case .non: (0, 0); case .faible: (0.65, 0.55); case .moyenne: (0.85, 0.7); case .forte: (1.0, 0.85) }
    }
    private static var clickParams: (Float, Float) {
        switch level { case .non: (0, 0); case .faible: (0.75, 0.4); case .moyenne: (0.95, 0.5); case .forte: (1.0, 0.6) }
    }

    private static func ensureEngine() -> CHHapticEngine? {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        if engine == nil {
            engine = try? CHHapticEngine()
            engine?.playsHapticsOnly = true
            engine?.isAutoShutdownEnabled = true
            engine?.resetHandler = { Task { @MainActor in try? Haptics.engine?.start() } }
        }
        try? engine?.start()
        return engine
    }

    private static func play(_ p: (Float, Float)) {
        guard level != .non else { return }
        guard let engine = ensureEngine() else { fallback.impactOccurred(intensity: CGFloat(p.0)); return }
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: p.0),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: p.1),
        ], relativeTime: 0)
        if let pattern = try? CHHapticPattern(events: [event], parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        } else {
            fallback.impactOccurred(intensity: CGFloat(p.0))
        }
    }

    static func tick() { play(tickParams) }
    static func click() { play(clickParams) }
}
#endif
