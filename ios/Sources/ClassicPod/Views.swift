#if os(iOS)
import ClassicPodCore
import SwiftUI

@main
struct ClassicPodApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
                // Retour de l'app Spotify (kit App Remote) : la lecture repart dans ClassicPod.
                .onOpenURL { url in if SpotifyRemote.shared.handle(url) { model.player.resumeAfterSpotify() } }
        }
            // Retour au premier plan : connexions rouvertes avant la première action.
            .onChange(of: phase) { _, p in
                if p == .active { model.warmConnections(); model.player.resumeAfterSpotify() }
                if p == .background { model.player.save() }     // dernière lecture gardée avant une fermeture
            }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var model = model
        let theme = Theme(settings: model.settings, systemDark: scheme == .dark)
        let immersive = model.settings.immersive
        ZStack {
            // Fond : corps de l'appareil sur tout l'écran (immersif) ou fond noir derrière l'appareil encadré.
            Group {
                if immersive {
                    LinearGradient(colors: [theme.bodyTop, theme.bodyBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                } else { Color.black }
            }
            .ignoresSafeArea()

            // Contenu dans la zone de sécurité (sous la barre d'état / la Dynamic Island, au-dessus de la barre d'accueil) :
            // SwiftUI applique lui-même les marges.
            GeometryReader { g in
                let w = g.size.width
                // Diamètre de la molette selon la largeur seule : identique en mode normal et immersif.
                let d = min(w * 0.74, g.size.height * 0.45)
                VStack(spacing: 0) {
                    ScreenView(theme: theme)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.black.opacity(0.55), lineWidth: 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    ClickWheel(theme: theme)
                        .frame(width: d, height: d)
                        .padding(.top, w * 0.055)
                        .padding(.bottom, 6)
                }
                .padding(.horizontal, w * 0.045 + (immersive ? 0 : 8))
                .padding(.top, immersive ? 2 : 14)
                .background(alignment: .top) {
                    if !immersive {
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .fill(LinearGradient(colors: [theme.bodyTop, theme.bodyBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .padding(.horizontal, 8).padding(.top, 2)
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
                .onAppear { model.safeInsets = g.safeAreaInsets }
                .onChange(of: g.safeAreaInsets) { _, v in model.safeInsets = v }
            }

            VolumeHost(view: model.player.systemVolume.view).frame(width: 1, height: 1).opacity(0.01)
            if let t = model.toast {
                Text(t).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxHeight: .infinity, alignment: .center).padding(.bottom, 120)
                    .transition(.opacity).allowsHitTesting(false)
            }
        }
        .statusBarHidden(immersive)
        .persistentSystemOverlays(immersive ? .hidden : .automatic)
        .preferredColorScheme(theme.dark ? .dark : .light)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .sheet(item: $model.sheet) { kind in
            switch kind {
            case .login(let id):
                switch model.connection(id)?.kind {
                case .spotify: SpotifyLoginSheet(connectionID: id)
                default: LoginSheet(connectionID: id)
                }
            case .deezerLogin(let id):
                Text("Deezer n'est pas disponible dans cette édition.\(id ?? "")").padding()
            case .spotifyLogin(let id): SpotifyLoginSheet(connectionID: id)
            case .address(let id): AddressSheet(connectionID: id)
            case .search(let id): SearchSheet(connectionID: id)
            case .rename(let id): RenameSheet(connectionID: id)
            case .addConnection: AddConnectionSheet()
            }
        }
    }
}

/// Niveau et charge de la batterie de l'iPhone.
@MainActor @Observable
final class BatteryWatch {
    private(set) var level: Float = -1
    private(set) var charging = false

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        update()
        for n in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
    }

    private func update() {
        level = UIDevice.current.batteryLevel
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
    }
}

struct BatteryIndicator: View {
    let battery: BatteryWatch
    let theme: Theme

    var body: some View {
        if battery.level >= 0 {
            let pct = Int((battery.level * 100).rounded())
            HStack(spacing: 3) {
                Text("\(pct) %").font(.system(size: 11, weight: .medium).monospacedDigit())
                Image(systemName: battery.charging ? "battery.100percent.bolt"
                      : pct > 87 ? "battery.100percent" : pct > 62 ? "battery.75percent"
                      : pct > 37 ? "battery.50percent" : pct > 12 ? "battery.25percent" : "battery.0percent")
                    .font(.system(size: 13))
                    .foregroundStyle(pct <= 20 && !battery.charging ? Color.red : (battery.charging ? Color.green : theme.ink))
            }
            .foregroundStyle(theme.muted)
        }
    }
}

/// Écran : barre de titre + liste du menu, ou « En cours ».
struct ScreenView: View {
    @Environment(AppModel.self) private var model
    let theme: Theme

    var body: some View {
        let s = model.top
        VStack(spacing: 0) {
            TitleBar(theme: theme, title: s.title, back: model.stack.count > 1)
            Group {
                switch s.kind {
                case .nowPlaying: NowPlayingView(theme: theme)
                case .carousel: CarouselView(screen: s, theme: theme)
                case .guide: GuideView(screen: s, theme: theme)
                case .menu: MenuListView(screen: s, theme: theme)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.screenBackground)
    }
}

struct TitleBar: View {
    @Environment(AppModel.self) private var model
    let theme: Theme
    let title: String
    let back: Bool

    var body: some View {
        HStack(spacing: 6) {
            if !theme.classic { Text(back ? "‹" : " ").frame(width: 16, alignment: .leading).foregroundStyle(theme.muted) }
            Text(title).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: theme.classic ? .leading : .center)
            // Mode immersif (barre d'état masquée) : niveau de la batterie à côté de l'état de lecture.
            if model.settings.immersive { BatteryIndicator(battery: model.battery, theme: theme) }
            // Appui sur l'indicateur de lecture : ouvre « En cours » (zone de toucher agrandie).
            Image(systemName: model.player.isPlaying ? "play.fill" : "pause.fill")
                .font(.system(size: 11 * theme.scale)).opacity(model.player.current == nil ? 0 : 1)
                .frame(width: 34, height: 34).contentShape(Rectangle())
                .onTapGesture { model.openNowPlaying() }
                .padding(.trailing, -11)
        }
        .font(.system(size: 16 * theme.scale, weight: theme.classic ? .medium : .bold))
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 12).frame(height: 34 * theme.scale)
        .background(theme.barBackground)
        .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
    }
}

struct MenuListView: View {
    @Environment(AppModel.self) private var model
    let screen: Screen
    let theme: Theme
    /// Défilement au doigt (continu, sans vibration) ; unité = une ligne.
    @State private var flick = Flick()
    /// Position de la sélection dans la fenêtre au début du geste (la surbrillance reste à la même hauteur).
    @State private var selRow = 0
    @State private var scrubbing: String?
    /// Déplacement d'une ligne au doigt (écrans avec onMove) : ligne prise et décalage vertical.
    @State private var moving: (index: Int, dy: CGFloat)?

    var body: some View {
        GeometryReader { g in
            let visible = theme.visibleRows
            let rowH = g.size.height / CGFloat(visible)
            let idx = screen.letterIndex
            let showBar = idx.isUseful && screen.items.count > visible * 2
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [theme.listTop, theme.screenBackground], startPoint: .top, endPoint: .bottom)
                if screen.loading && screen.items.isEmpty {
                    ProgressView().tint(theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = screen.error, screen.items.isEmpty {
                    VStack(spacing: 6) {
                        Text(err).foregroundStyle(theme.ink).multilineTextAlignment(.center)
                        Text("appui central : réessayer").font(.caption).foregroundStyle(theme.muted)
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let first = windowStart(visible: visible)
                    // Une ligne de plus au-dessus et en dessous pendant le défilement continu (décalage fractionnaire,
                    // dans un sens ou dans l'autre) : pas de trou en haut de l'écran.
                    let start = max(first - 1, 0)
                    VStack(spacing: 0) {
                        ForEach(Array(screen.items.enumerated().dropFirst(start).prefix(visible + 2)), id: \.element.id) { i, item in
                            // Au doigt, la liste défile librement sans surbrillance (elle sauterait d'une ligne à chaque
                            // ligne franchie) ; elle revient au calage, à la même hauteur qu'au début du geste.
                            MenuRow(item: item, selected: (moving?.index ?? screen.selection) == i && !flick.active, theme: theme)
                                .frame(height: rowH)
                                .padding(.trailing, showBar ? 18 : 0)
                                .background(moving?.index == i ? theme.screenBackground : .clear)
                                .shadow(color: .black.opacity(moving?.index == i ? 0.35 : 0), radius: 6, y: 2)
                                .offset(y: moveOffset(i, rowH: rowH))
                                .zIndex(moving?.index == i ? 1 : 0)
                                .contentShape(Rectangle())
                                .onTapGesture { screen.selection = i; model.select() }
                                .highPriorityGesture(screen.onMove == nil ? nil : DragGesture(minimumDistance: 6)
                                    .onChanged { v in
                                        if moving == nil { Haptics.click() }
                                        moving = (i, v.translation.height)
                                    }
                                    .onEnded { v in
                                        let to = moveTarget(i, dy: v.translation.height, rowH: rowH)
                                        moving = nil
                                        if to != i { Haptics.click(); screen.onMove?(i, to); screen.selection = to }
                                    })
                        }
                    }
                    .offset(y: (CGFloat(start - first) - CGFloat(flick.frac)) * rowH)
                    if screen.items.count > visible && !showBar {
                        let h = g.size.height * CGFloat(visible) / CGFloat(screen.items.count)
                        let y = g.size.height * CGFloat(first) / CGFloat(screen.items.count)
                        Capsule().fill(theme.muted.opacity(0.6)).frame(width: 3, height: max(h, 12))
                            .offset(x: g.size.width - 5, y: y)
                    }
                    if showBar {
                        AlphabetBar(axis: .vertical, index: idx, current: idx.letterOf[screen.selection], theme: theme,
                                    scrubbing: $scrubbing) { target in
                            screen.selection = target
                        }
                        .frame(width: 18, height: g.size.height - 8)
                        .offset(x: g.size.width - 19, y: 4)
                    }
                }
            }
            .clipped()
            .overlay { LetterBubble(letter: scrubbing, theme: theme) }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        let maxOff = max(screen.items.count - visible, 0)
                        guard maxOff > 0 else { return }
                        if !flick.dragging {
                            // Pendant une glissade, la surbrillance garde sa hauteur (selRow inchangé).
                            if !flick.active { selRow = min(max(screen.selection - screen.offset, 0), visible - 1) }
                            flick.begin(at: screen.offset)
                        }
                        flick.drag(units: -v.translation.height / rowH, max: maxOff) { apply($0) }
                    }
                    .onEnded { v in
                        let maxOff = max(screen.items.count - visible, 0)
                        guard maxOff > 0 else { return }
                        flick.end(velocity: -v.velocity.height / rowH, max: maxOff) { apply($0) }
                    }
            )
        }
    }

    /// Place visée par la ligne déplacée au doigt.
    private func moveTarget(_ from: Int, dy: CGFloat, rowH: CGFloat) -> Int {
        max(0, min(screen.items.count - 1, from + Int((dy / rowH).rounded())))
    }

    /// Décalage d'une ligne pendant un déplacement au doigt : la ligne prise suit le doigt, les autres s'écartent.
    private func moveOffset(_ i: Int, rowH: CGFloat) -> CGFloat {
        guard let m = moving else { return 0 }
        if i == m.index { return m.dy }
        let to = moveTarget(m.index, dy: m.dy, rowH: rowH)
        if m.index < to, i > m.index, i <= to { return -rowH }
        if to < m.index, i >= to, i < m.index { return rowH }
        return 0
    }

    /// Défilement : la liste avance, la surbrillance reste à la même hauteur.
    private func apply(_ off: Int) {
        screen.offset = off
        screen.selection = min(off + selRow, screen.items.count - 1)
    }

    /// Fenêtre de lignes visibles qui suit la sélection (molette : la surbrillance se déplace, puis la liste).
    private func windowStart(visible: Int) -> Int {
        var off = screen.offset
        if screen.selection < off { off = screen.selection }
        if screen.selection >= off + visible { off = screen.selection - visible + 1 }
        off = max(0, min(off, max(0, screen.items.count - visible)))
        if off != screen.offset { DispatchQueue.main.async { screen.offset = off } }
        return off
    }
}

struct MenuRow: View {
    let item: MenuItem
    let selected: Bool
    let theme: Theme

    /// Couleur de fond de la ligne (pour masquer les pochettes du fond derrière celle de devant).
    private var rowFill: Color {
        guard selected else { return theme.listTop }
        return theme.classic ? theme.selectionBackground : theme.accent
    }

    var body: some View {
        let ink = selected ? theme.selectionInk : theme.ink
        let muted = selected ? theme.selectionInk.opacity(0.8) : theme.muted
        HStack(spacing: 8) {
            if let sw = item.swatch {
                Circle().fill(sw).frame(width: 15, height: 15).overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 1) {
                // Icône sur la même ligne que le titre ; le sous-titre reste aligné sous le texte.
                HStack(spacing: 7) {
                    if let icon = item.icon {
                        MenuIconView(icon: icon, ink: ink, fill: rowFill).frame(width: 21 * theme.scale, height: 21 * theme.scale)
                    }
                    Text(item.title).font(.system(size: 17 * theme.scale)).foregroundStyle(ink).lineLimit(1)
                }
                if let sub = item.subtitle {
                    Text(sub).font(.system(size: 11 * theme.scale)).foregroundStyle(muted).lineLimit(1)
                        .padding(.leading, item.icon == nil ? 0 : 28 * theme.scale)
                }
            }
            Spacer(minLength: 4)
            if let b = item.badge {
                Text(b).font(.system(size: 9 * theme.scale, weight: .bold)).foregroundStyle(muted)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(selected ? Color.white.opacity(0.22) : theme.chip, in: RoundedRectangle(cornerRadius: 5))
            }
            if let d = item.detail { Text(d).font(.system(size: 14 * theme.scale)).foregroundStyle(muted).lineLimit(1) }
            if item.chevron { Image(systemName: "chevron.right").font(.system(size: 12 * theme.scale, weight: .semibold)).foregroundStyle(muted) }
        }
        .padding(.leading, 12).padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if selected {
                if theme.classic {
                    theme.selectionBackground.overlay(alignment: .leading) { theme.accent.frame(width: 3) }
                } else {
                    LinearGradient(colors: [theme.accent.mix(.white, 0.24), theme.accent], startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }
}

/// Icône du menu Carrousel : trois pochettes posées en éventail (proposition 4 de maquettes/icones-carrousel.html).
struct CarouselIcon: View {
    let ink: Color
    let fill: Color

    var body: some View {
        Canvas { ctx, size in
            let k = min(size.width, size.height) / 24
            ctx.scaleBy(x: k, y: k)
            let lw: CGFloat = 1.6
            func card(_ rect: CGRect, angle: Double, center: CGPoint, front: Bool) {
                var c = ctx
                c.translateBy(x: center.x, y: center.y)
                c.rotate(by: .degrees(angle))
                c.translateBy(x: -center.x, y: -center.y)
                let path = Path(roundedRect: rect, cornerRadius: 1.2)
                c.fill(path, with: .color(front ? fill : ink.opacity(0.14)))
                c.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineJoin: .round))
            }
            card(CGRect(x: 4, y: 7, width: 10, height: 10), angle: -14, center: CGPoint(x: 9, y: 12), front: false)
            card(CGRect(x: 10, y: 7, width: 10, height: 10), angle: 14, center: CGPoint(x: 15, y: 12), front: false)
            card(CGRect(x: 7, y: 6, width: 10, height: 11), angle: 0, center: CGPoint(x: 12, y: 11.5), front: true)
        }
    }
}

extension NowPlayingView {
    /// Largeur des icônes du volume et retrait des autres lignes pour s'aligner sur la barre de volume.
    static let iconWidth: CGFloat = 18
    /// Hauteur commune : barre d'avancement, barre de volume, pastilles.
    static let controlHeight: CGFloat = 22
    static let barInset: CGFloat = iconWidth + 8
    /// Pastille d'un mode de lecture. Sélectionnée (réglée par la molette) : fond sombre encadré de la couleur de
    /// sélection. Texte clair et gras si le mode est actif, plus sombre et fin s'il est inactif.
    func modeChip(_ icon: String, _ title: String, _ value: String, on: Bool, focused: Bool) -> some View {
        // Sélectionnée : comme une ligne de menu choisie (fond d'accent, texte blanc), lisible en « Oui » comme en « Non ».
        let ink = focused ? Color.white : (on ? theme.ink : theme.muted)
        let weight: Font.Weight = on ? .bold : .regular
        return HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12, weight: on ? .bold : .regular))
            Text(title).font(.system(size: 12, weight: weight))
            Text(value).font(.system(size: 12, weight: weight))
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity).frame(height: NowPlayingView.controlHeight)
        .contentShape(Capsule())
        .background(focused ? theme.accent : theme.chip, in: Capsule())
    }
}

/// Vinyle de l'écran « En cours » : sillons, reflet fixe, étiquette ronde = pochette. Tourne à 30 tours/min pendant
/// la lecture et s'arrête sur place à la pause (il repart de la même position).
struct Vinyl: View {
    let coverURL: URL?
    let playing: Bool
    let theme: Theme
    @State private var clock = VinylClock()

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing)) { ctx in
                    disc(d).rotationEffect(.degrees(clock.angle(at: ctx.date, playing: playing)))
                }
                // Reflet de la lumière : ne tourne pas avec le disque.
                Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.10), .clear, .clear, .white.opacity(0.07), .clear],
                                              center: .center, angle: .degrees(-30)))
                    .allowsHitTesting(false)
            }
            .frame(width: d, height: d)
            .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func disc(_ d: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            // Sillons.
            ForEach(0..<14, id: \.self) { i in
                Circle().stroke(Color.white.opacity(i % 3 == 0 ? 0.07 : 0.035), lineWidth: 0.6)
                    .frame(width: d * (0.96 - CGFloat(i) * 0.042), height: d * (0.96 - CGFloat(i) * 0.042))
            }
            // Étiquette : la pochette en rond.
            AsyncImage(url: coverURL) { img in img.resizable().scaledToFill() } placeholder: { theme.accent }
                .frame(width: d * 0.36, height: d * 0.36)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
            // Trou central.
            Circle().fill(Color.black).frame(width: d * 0.035, height: d * 0.035)
        }
    }
}

/// Angle cumulé du vinyle (pas de saut à la reprise).
final class VinylClock {
    private var total = 0.0
    private var last: Date?
    func angle(at date: Date, playing: Bool) -> Double {
        if playing {
            if let last { total += date.timeIntervalSince(last) * 180 }   // 30 tours/min (un peu moins que 33⅓)
            last = date
        } else { last = nil }
        return total.truncatingRemainder(dividingBy: 360)
    }
}

/// « En cours » : pochette, titre, position et volume (la barre active suit la molette).
struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    let theme: Theme
    @State private var coverDrag: CGFloat = 0

    var body: some View {
        let p = model.player
        GeometryReader { g in
            if let song = p.current {
                VStack(spacing: g.size.height * 0.025) {
                    // Pochette décalée à gauche, vinyle qui sort à droite (étiquette = pochette) et tourne pendant la lecture.
                    let side = g.size.height * 0.42
                    ZStack {
                        Vinyl(coverURL: p.coverURL, playing: p.audible, theme: theme)   // tourne quand le son sort
                            .frame(width: side * 0.94, height: side * 0.94)
                            .offset(x: side * 0.3)
                        AsyncImage(url: p.coverURL) { img in img.resizable().scaledToFill() } placeholder: {
                            ZStack { theme.chip; Image(systemName: "music.note").font(.system(size: 40)).foregroundStyle(theme.muted) }
                        }
                        .frame(width: side, height: side)
                        // Fond opaque : le disque ne se voit pas à travers la pochette pendant son chargement.
                        .background(theme.screenBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .shadow(color: .black.opacity(0.35), radius: 6, x: 3, y: 3)
                        .offset(x: -side * 0.22)
                    }
                    .frame(width: side * 1.52, height: side)
                    // Titre indisponible : message sur la pochette (en bas de l'écran, il sortait du cadre).
                    .overlay(alignment: .bottom) {
                        if let e = p.errorMessage {
                            VStack(spacing: 3) {
                                Text(e).font(.system(size: 12 * theme.scale, weight: .semibold)).foregroundStyle(.red)
                                    .lineLimit(5).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                                Text(p.pendingSkip ? "appui central : réessayer · titre suivant dans \(p.skipDelay) s" : "appui central : réessayer")
                                    .font(.system(size: 10 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .frame(width: min(g.size.width - 32, side * 1.6))
                            .background(theme.screenBackground.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.red.opacity(0.5), lineWidth: 1))
                            .padding(.bottom, 6)
                        }
                    }
                    .offset(x: coverDrag)
                    .contentShape(Rectangle())
                    // Toucher la pochette ou le disque : lecture / pause. Glisser à gauche : suivant ; à droite : précédent.
                    .onTapGesture { Haptics.click(); p.togglePlayPause() }
                    .gesture(DragGesture(minimumDistance: 15)
                        .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { coverDrag = v.translation.width * 0.4 } }
                        .onEnded { v in
                            let dx = v.translation.width
                            if abs(dx) > 50 && abs(dx) > abs(v.translation.height) {
                                Haptics.click()
                                if dx < 0 { p.next() } else { p.previous(restartFirst: false) }
                            }
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { coverDrag = 0 }
                        })
                    VStack(spacing: 2) {
                        Text(song.displayTitle).font(.system(size: 18 * theme.scale, weight: .bold)).lineLimit(1)
                        Text(song.artist).font(.system(size: 14 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1)
                        Text([song.album, model.sourceName(song.id), p.remote != nil ? p.remoteDevice.map { "sur " + $0 } : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 13 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1)
                        Text("\(p.index + 1) sur \(p.queue.count)").font(.system(size: 12 * theme.scale)).foregroundStyle(theme.muted).padding(.top, 2)
                    }
                    .foregroundStyle(theme.ink)
                    // Avancement continu : redessiné à chaque image pendant la lecture (position interpolée).
                    TimelineView(.animation(paused: !p.isPlaying || p.scrubTarget != nil)) { ctx in
                        let t = p.displayTime(at: ctx.date)
                        VStack(spacing: 3) {
                            HStack {
                                Text(formatDuration(t)); Spacer(); Text("−" + formatDuration(max(p.duration - t, 0)))
                            }.font(.system(size: 12).monospacedDigit()).foregroundStyle(theme.muted)
                            Bar(value: p.duration > 0 ? t / p.duration : 0, active: p.wheelMode == .position, theme: theme,
                                animated: !p.isPlaying || p.scrubTarget != nil) { f, done in
                                p.wheelMode = .position
                                if done { p.seek(to: f * p.duration) }           // recherche au lâcher (flux réseau)
                            }
                        }
                    }
                    .padding(.horizontal, NowPlayingView.barInset)   // même largeur que la barre de volume
                    .opacity(p.wheelMode == .position ? 1 : 0.5)
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").font(.system(size: 11)).frame(width: NowPlayingView.iconWidth)
                        Bar(value: Double(p.volume), active: p.wheelMode == .volume, theme: theme) { f, _ in
                            p.wheelMode = .volume
                            p.systemVolume.set(Float(f))
                        }
                        Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).frame(width: NowPlayingView.iconWidth)
                    }
                    .foregroundStyle(theme.muted)
                    .opacity(p.wheelMode == .volume ? 1 : 0.5)
                    // Aléatoire et répétition : sélectionnés par l'appui central, réglés en tournant la molette.
                    HStack(spacing: 8) {
                        // Toucher une pastille : la sélectionne et change sa valeur.
                        modeChip("shuffle", "Aléatoire", p.shuffle ? "Oui" : "Non", on: p.shuffle, focused: p.wheelMode == .shuffle)
                            .onTapGesture { Haptics.click(); p.wheelMode = .shuffle; p.setShuffle(!p.shuffle) }
                        modeChip(p.repeatMode == .one ? "repeat.1" : "repeat", "Répétition", p.repeatMode.label,
                                 on: p.repeatMode != .off, focused: p.wheelMode == .repeatMode)
                            .onTapGesture {
                                Haptics.click(); p.wheelMode = .repeatMode
                                let all = Player.RepeatMode.allCases
                                p.setRepeat(all[((all.firstIndex(of: p.repeatMode) ?? 0) + 1) % all.count])
                            }
                    }
                    .padding(.horizontal, NowPlayingView.barInset)   // alignés sur les bords de la barre de volume
                    if p.errorMessage == nil, p.buffering {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Chargement…") }
                            .font(.caption).foregroundStyle(theme.muted)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 4) {
                    Text("Rien en lecture").font(.headline)
                    Text("Choisissez un morceau").font(.subheadline).foregroundStyle(theme.muted)
                }
                .foregroundStyle(theme.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Barre d'avancement ou de volume (hauteur commune aux contrôles de « En cours »). Tactile : toucher ou glisser
/// règle la valeur ; onScrub(valeur, fini) est appelé pendant le geste et à la fin.
struct Bar: View {
    let value: Double
    let active: Bool
    let theme: Theme
    var height: CGFloat = NowPlayingView.controlHeight
    /// Animation des changements de valeur (crans de molette) ; désactivée quand la valeur suit déjà chaque image.
    var animated = true
    var onScrub: ((Double, Bool) -> Void)? = nil
    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { g in
            let v = max(0, min(1, dragValue ?? value))
            ZStack(alignment: .leading) {
                // Remplissage découpé par la forme arrondie de la barre : au début, il suit l'arrondi (pas de trait).
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.chip)
                    Rectangle().fill(LinearGradient(colors: [theme.accent.mix(.white, 0.24), theme.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * v)
                        .animation(dragValue == nil && animated ? .easeOut(duration: 0.2) : nil, value: v)
                }
                .clipShape(Capsule())
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                guard let onScrub else { return }
                let f = max(0, min(1, d.location.x / max(g.size.width, 1)))
                dragValue = f; onScrub(f, false)
            }.onEnded { d in
                guard let onScrub else { return }
                let f = max(0, min(1, d.location.x / max(g.size.width, 1)))
                onScrub(f, true); dragValue = nil
            })
        }
        .frame(height: height)
    }
}
#endif
