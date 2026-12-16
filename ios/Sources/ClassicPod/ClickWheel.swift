#if os(iOS)
import SwiftUI

/// Molette : tourner le doigt fait défiler (un cran tous les 15°) ; MENU, ◀◀, ▶▶, ▶❚❚ par un appui sur la zone ;
/// bouton central : appui court = valider, appui long (½ s) = actions.
struct ClickWheel: View {
    @Environment(AppModel.self) private var model
    let theme: Theme

    @State private var lastAngle: Double?
    @State private var accumulated = 0.0
    @State private var travelled = 0.0
    @State private var startZone: Zone?
    @State private var centerDown = false
    @State private var longFired = false
    @State private var longTask: Task<Void, Never>?
    @State private var pressedZone: Zone?
    /// Le défilement ne démarre qu'après un petit angle (évite les crans involontaires au contact).
    @State private var engaged = false

    enum Zone { case center, menu, next, previous, playPause }

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            let r = d / 2
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [theme.wheel.mix(.white, 0.07), theme.wheel, theme.wheel.mix(.black, 0.1)],
                                         center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: r))
                    .overlay(Circle().stroke(theme.wheelRing, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                label("MENU", zone: .menu).font(.system(size: d * 0.06, weight: theme.classic ? .heavy : .semibold))
                    .offset(y: -r * 0.76)
                glyph(theme.classic ? "backward.fill" : "backward.end.alt.fill", zone: .previous).offset(x: -r * 0.76)
                glyph(theme.classic ? "forward.fill" : "forward.end.alt.fill", zone: .next).offset(x: r * 0.76)
                glyph("playpause.fill", zone: .playPause).offset(y: r * 0.76)
                // Bouton central de la couleur du corps de l'appareil (même dégradé).
                Circle()
                    .fill(LinearGradient(colors: [theme.bodyTop, theme.bodyBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().stroke(theme.wheelRing.opacity(theme.classic ? 0.25 : 1), lineWidth: 1))
                    .frame(width: d * 0.38, height: d * 0.38)
                    .brightness(centerDown ? -0.08 : 0)
            }
            .frame(width: d, height: d)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { v in changed(v, r: r) }
                    .onEnded { v in ended(v, r: r) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func label(_ text: String, zone: Zone) -> some View {
        Text(text).foregroundStyle(theme.wheelInk).opacity(pressedZone == zone ? 0.45 : 1).allowsHitTesting(false)
    }

    private func glyph(_ name: String, zone: Zone) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .bold))
            .foregroundStyle(theme.wheelInk).opacity(pressedZone == zone ? 0.45 : 1).allowsHitTesting(false)
    }

    private func zone(_ p: CGPoint, r: CGFloat) -> Zone {
        let dx = p.x - r, dy = p.y - r
        if hypot(dx, dy) < r * 0.38 { return .center }
        if abs(dx) > abs(dy) { return dx > 0 ? .next : .previous }
        return dy > 0 ? .playPause : .menu
    }

    private func angle(_ p: CGPoint, r: CGFloat) -> Double { atan2(Double(p.y - r), Double(p.x - r)) * 180 / .pi }

    private func changed(_ v: DragGesture.Value, r: CGFloat) {
        if startZone == nil {
            let z = zone(v.startLocation, r: r)
            startZone = z; accumulated = 0; travelled = 0; lastAngle = angle(v.startLocation, r: r); longFired = false; engaged = false
            if z == .center {
                centerDown = true
                longTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled && centerDown { longFired = true; model.longPress() }
                }
            } else if z == .menu {
                // Maintenir MENU : retour au menu principal.
                longTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled && travelled < 8 { longFired = true; model.home() }
                }
            } else if z == .playPause {
                // Maintenir ▶❚❚ : ouvre « En cours » (sans mettre en pause).
                longTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled && travelled < 8 { longFired = true; model.openNowPlaying() }
                }
            }
            return
        }
        guard startZone != .center, let last = lastAngle else { return }
        let a = angle(v.location, r: r)
        var delta = a - last
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        lastAngle = a; accumulated += delta; travelled += abs(delta)
        let step = model.settings.wheelSensitivity.degreesPerStep
        if !engaged {
            // Zone morte : 6° avant le premier cran, puis on repart de zéro.
            guard abs(accumulated) >= 6 else { return }
            engaged = true
            accumulated = accumulated > 0 ? accumulated - 6 : accumulated + 6
        }
        while accumulated >= step { model.scroll(1); accumulated -= step }
        while accumulated <= -step { model.scroll(-1); accumulated += step }
    }

    private func ended(_ v: DragGesture.Value, r: CGFloat) {
        defer { startZone = nil; lastAngle = nil; centerDown = false; longTask?.cancel() }
        guard let z = startZone else { return }
        if z == .center {
            if !longFired { model.select() }
            return
        }
        guard travelled < 8, !longFired else { return }
        pressedZone = z
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(150)); pressedZone = nil }
        switch z {
        case .menu: model.menu()
        case .playPause: Haptics.click(); model.player.togglePlayPause()
        case .next: Haptics.click(); model.player.next()
        case .previous: Haptics.click(); model.player.previous()
        case .center: break
        }
    }
}
#endif
