#if os(iOS)
import SwiftUI
import ClassicPodCore

extension Color {
    /// Couleur depuis « #rrggbb ».
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    /// Mélange linéaire avec une autre couleur (0 = self, 1 = other).
    func mix(_ other: Color, _ t: Double) -> Color {
        let a = UIColor(self).rgba, b = UIColor(other).rgba
        return Color(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
    }
}

extension UIColor {
    var rgba: (Double, Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }
}

/// Couleurs effectives de l'appareil et de l'écran, calculées depuis les réglages.
struct Theme {
    let settings: AppSettings
    let systemDark: Bool

    var dark: Bool {
        switch settings.theme { case .sombre: true; case .clair: false; case .auto: systemDark }
    }
    var classic: Bool { settings.style == .classique }
    /// Facteur de taille du texte de l'écran (Réglages → Apparence → Taille du texte).
    var scale: CGFloat { CGFloat(settings.textSize.scale) }
    /// Lignes visibles dans une liste.
    var visibleRows: Int { (classic ? 8 : 7) - settings.textSize.fewerRows }

    // Appareil
    var bodyTop: Color { Color(hex: (Palette.bodies[safe: settings.body] ?? Palette.bodies[0]).top) }
    var bodyBottom: Color { Color(hex: (Palette.bodies[safe: settings.body] ?? Palette.bodies[0]).bottom) }
    var wheelSpec: WheelColor { Palette.wheels[safe: settings.wheel] ?? Palette.wheels[0] }
    var wheel: Color { Color(hex: wheelSpec.fill) }
    var wheelRing: Color { Color(hex: wheelSpec.ring) }
    var wheelInk: Color { Color(hex: wheelSpec.ink) }
    /// Bouton central noir avec une molette foncée (style classique), sinon de la matière de la molette.
    var centerFill: Color { classic && wheelSpec.dark ? .black : wheel }

    // Écran
    var accent: Color { Color(hex: settings.accentHex) }
    var screenBackground: Color {
        if classic { return dark ? Color(hex: "#24262b") : Color(hex: "#eff0f3") }
        return dark ? Color(hex: "#121417") : Color(hex: "#f4f1ea")
    }
    var listTop: Color { classic ? (dark ? Color(hex: "#2a2d33") : Color(hex: "#f6f6f8")) : screenBackground }
    var barBackground: Color {
        if classic { return dark ? Color(hex: "#1c1e22") : .white }
        return dark ? Color(hex: "#24272c") : Color(hex: "#ebe6db")
    }
    var ink: Color { dark ? Color(hex: "#ececee") : Color(hex: "#141416") }
    var muted: Color { dark ? Color(hex: "#8a8d94") : Color(hex: "#6f6a60") }
    var line: Color { dark ? Color.white.opacity(0.07) : Color.black.opacity(0.09) }
    var chip: Color { dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }

    // Sélection
    var selectionBackground: Color {
        if classic { return dark ? accent.mix(Color(hex: "#1a1c20"), 0.78) : accent.mix(.white, 0.82) }
        return accent
    }
    var selectionInk: Color {
        if classic { return dark ? accent.mix(.white, 0.18) : accent.mix(.black, 0.15) }
        return .white
    }
}
#endif
