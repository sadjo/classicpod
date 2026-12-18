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
                if p == .background { model.player.save(); model.stopTransferIfShown() }   // dernière lecture gardée ; transfert Wi-Fi arrêté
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
                // Diamètre de la molette : 67 % du petit côté du téléphone, le même en portrait et en paysage
                // (≈ 264 pt sur un iPhone 16), réduit seulement si la hauteur manque.
                let shortSide = min(w + g.safeAreaInsets.leading + g.safeAreaInsets.trailing,
                                    g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
                let wheel = shortSide * 0.672
                if w > g.size.height {
                    // Paysage : écran à gauche, molette à droite (à portée de pouce).
                    let h = g.size.height
                    let d = min(h * 0.86, wheel)
                    let gap = w * 0.03, pad: CGFloat = immersive ? 6 : 16
                    // Molette centrée entre l'écran et le bord du téléphone (marge, zone de sécurité comprise) ;
                    // l'écran garde sa largeur.
                    let shift = max(0, (pad + g.safeAreaInsets.trailing - gap) / 2)
                    HStack(spacing: gap) {
                        ScreenView(theme: theme)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.black.opacity(0.55), lineWidth: 2))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ClickWheel(theme: theme)
                            .frame(width: d, height: d)
                            .offset(x: shift)
                    }
                    .padding(.vertical, immersive ? 6 : 14)
                    .padding(.horizontal, pad)
                    .background {
                        if !immersive {
                            // Corps de l'appareil jusqu'au bord droit du téléphone (la molette y déborde de la zone de sécurité).
                            RoundedRectangle(cornerRadius: 34, style: .continuous)
                                .fill(LinearGradient(colors: [theme.bodyTop, theme.bodyBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .padding(2)
                                .padding(.trailing, -g.safeAreaInsets.trailing)
                        }
                    }
                    .onAppear { model.safeInsets = g.safeAreaInsets }
                    .onChange(of: g.safeAreaInsets) { _, v in model.safeInsets = v }
                } else {
                let d = min(wheel, g.size.height * 0.45)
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
        // Mes fichiers : fichiers ou dossiers choisis dans l'app Fichiers, copiés dans l'app.
        .fileImporter(isPresented: $model.filePicker, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { model.importPicked(urls) }
        }
        .sheet(item: $model.sheet) { kind in
            switch kind {
            case .login(let id):
                switch model.connection(id)?.kind {
                case .spotify: SpotifyLoginSheet(connectionID: id)
                default: LoginSheet(connectionID: id)
                }
            case .deezerLogin(let id):
                Text(tr("Deezer n'est pas disponible dans cette édition.") + (id ?? "")).padding()
            case .spotifyLogin(let id): SpotifyLoginSheet(connectionID: id)
            case .address(let id): AddressSheet(connectionID: id)
            case .search(let id): SearchSheet(connectionID: id)
            case .rename(let id): RenameSheet(connectionID: id)
            case .addConnection: AddConnectionSheet()
            case .gatewayAddress:
                EmptyView()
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
            // Flèche de retour (style moderne) : un appui revient à l'écran précédent, comme MENU.
            if !theme.classic {
                Text(back ? "‹" : " ").frame(width: 16, alignment: .leading).foregroundStyle(theme.muted)
                    .frame(width: 34, height: 34, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { if back { model.menu() } }
                    .padding(.trailing, -18)
            }
            Text(title).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: theme.classic ? .leading : .center)
            // Écrans d'une connexion Spotify : logo officiel (attribution exigée par Spotify).
            if model.isSpotify(model.top.sourceID) {
                SpotifyLogo(dark: !theme.barBackground.isLight, height: 20)
            }
            // Mode immersif (barre d'état masquée) : niveau de la batterie à côté de l'état de lecture, ou tout à droite
            // s'il n'y a rien en lecture.
            if model.settings.immersive { BatteryIndicator(battery: model.battery, theme: theme) }
            // Titre en cours de chargement : petit indicateur discret (l'écran « En cours » ne bouge plus).
            if model.player.buffering, model.player.errorMessage == nil {
                ProgressView().controlSize(.mini).tint(theme.muted).scaleEffect(theme.scale)
                    .transition(.opacity)
            }
            // Appui sur l'indicateur de lecture : ouvre « En cours » (zone de toucher agrandie).
            if model.player.current != nil {
                Image(systemName: model.player.isPlaying ? "play.fill" : "pause.fill")
                    .font(.system(size: 11 * theme.scale))
                    .frame(width: 34, height: 34).contentShape(Rectangle())
                    .onTapGesture { model.openNowPlaying() }
                    .padding(.trailing, -11)
            } else if !model.settings.immersive {
                Color.clear.frame(width: 34, height: 34).padding(.trailing, -11)   // titre centré au même endroit
            }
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
            // Moins de lignes si l'écran est bas (paysage) : lignes d'au moins 40 pt à la taille de texte choisie.
            let visible = max(3, min(theme.visibleRows, Int(g.size.height / (40 * theme.scale))))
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
                        Text(tr("appui central : réessayer")).font(.caption).foregroundStyle(theme.muted)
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
                    // Favori, gardé sur l'iPhone, présent sur le NAS : juste après le titre.
                    if let marks = item.marks?(), !marks.isEmpty {
                        HStack(spacing: 4 * theme.scale) {
                            ForEach(marks, id: \.self) { m in
                                switch m {
                                case .explicit:
                                    Text("E").font(.system(size: 10 * theme.scale, weight: .bold)).foregroundStyle(selected ? rowFill : theme.listTop)
                                        .frame(width: 15 * theme.scale, height: 15 * theme.scale)
                                        .background(muted, in: RoundedRectangle(cornerRadius: 2.5 * theme.scale))
                                        .accessibilityLabel(tr("Explicite"))
                                case .favorite: Image(systemName: "star.fill").font(.system(size: 11 * theme.scale)).foregroundStyle(selected ? ink : Color(hex: "F5B82E"))
                                case .phone: Image(systemName: "iphone").font(.system(size: 12 * theme.scale)).foregroundStyle(muted)
                                case .pending: Image(systemName: "arrow.down.circle").font(.system(size: 11 * theme.scale)).foregroundStyle(muted)
                                case .nas: MenuIconView(icon: .source(.audioStation), ink: ink, fill: rowFill).frame(width: 15 * theme.scale, height: 15 * theme.scale)
                                }
                            }
                        }
                        .layoutPriority(1)
                    }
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
    /// Épaisseur visible des barres d'avancement et de volume, active ou non (la zone tactile garde controlHeight).
    static let barThickness: CGFloat = 6

    /// Côté de la pochette : 42 % de la hauteur, moins si le reste de l'écran (textes à la taille choisie, barres,
    /// pastilles, espacements) ne tiendrait plus en dessous ; limitée aussi par la largeur (pochette + vinyle).
    static func coverSide(in size: CGSize, scale: CGFloat) -> CGFloat {
        let h = size.height
        let texts = 57 * 1.2 * scale + 30                      // titre, artiste, album, source (Spotify : 2 lignes), « n sur m »
        let rest = 24 + h * 0.025 * 5 + texts + 40 + controlHeight * 2 + 6
        return max(60, min(h * 0.42, h - rest, (size.width - 32) / 1.52))
    }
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
    /// Pochette dont l'étiquette reprend les couleurs (Spotify : la pochette elle-même n'y est jamais posée).
    var paletteURL: URL? = nil
    @State private var clock = VinylClock()
    @State private var palette: [Color]?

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
        .task(id: paletteURL) {
            guard let u = paletteURL else { palette = nil; return }
            var img = RemoteImageCache.shared.object(forKey: u as NSURL)
            if img == nil, let data = await CoverStore.imageData(u) { img = UIImage(data: data) }
            withAnimation(.easeInOut(duration: 0.4)) { palette = img.flatMap(ArtworkPalette.colors) }
        }
    }

    private func disc(_ d: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            // Sillons.
            ForEach(0..<14, id: \.self) { i in
                Circle().stroke(Color.white.opacity(i % 3 == 0 ? 0.07 : 0.035), lineWidth: 0.6)
                    .frame(width: d * (0.96 - CGFloat(i) * 0.042), height: d * (0.96 - CGFloat(i) * 0.042))
            }
            // Étiquette : la pochette en rond ; sans pochette (Spotify), étiquette ClassicPod avec un nom et un repère,
            // pour que la rotation se voie.
            RemoteImage(url: coverURL) { img in img.resizable().scaledToFill() } placeholder: {
                ZStack {
                    if let palette { LinearGradient(colors: palette, startPoint: .top, endPoint: .bottom) } else { theme.accent }
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: max(1, d * 0.004)).padding(d * 0.035)
                    Text("ClassicPod").font(.system(size: max(7, d * 0.032), weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                        .offset(y: -d * 0.085)
                    Capsule().fill(Color.white.opacity(0.8)).frame(width: d * 0.012, height: d * 0.05).offset(y: d * 0.1)
                }
            }
                .frame(width: d * 0.36, height: d * 0.36)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
            // Trou central.
            Circle().fill(Color.black).frame(width: d * 0.035, height: d * 0.035)
        }
    }
}

/// Couleurs dominantes d'une pochette (haut et bas), un peu ravivées : fond de l'étiquette du disque pour Spotify
/// (règles de Spotify : « extraire la couleur de la pochette pour le fond »).
enum ArtworkPalette {
    static func colors(_ img: UIImage) -> [Color]? {
        guard let cg = img.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 2 * 2 * 4)
        guard let ctx = CGContext(data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        // Rangée du haut (indices 0-1) et du bas (2-3) de l'image réduite à 2×2.
        func mean(_ a: Int, _ b: Int) -> Color {
            let c = (0..<3).map { k in (CGFloat(px[a * 4 + k]) + CGFloat(px[b * 4 + k])) / 510 }
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, al: CGFloat = 0
            UIColor(red: c[0], green: c[1], blue: c[2], alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &al)
            return Color(hue: Double(h), saturation: Double(min(1, s * 1.25)), brightness: Double(min(0.85, max(0.3, v * 1.1))))
        }
        return [mean(0, 1), mean(2, 3)]   // mémoire du contexte : première rangée = haut de l'image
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
                if g.size.width > g.size.height * 1.3 {
                    // Paysage : une ligne (pochette et vinyle sur toute la hauteur disponible ; titre, artiste, album,
                    // source, position), puis l'avancement, le volume, l'aléatoire et la répétition sur toute la largeur.
                    VStack(spacing: 10) {
                        // Pochette du haut de l'écran jusqu'à la barre d'avancement (limitée en largeur pour laisser au
                        // moins 40 % de la ligne au texte).
                        GeometryReader { row in
                            let side = max(40, min(row.size.height, row.size.width * 0.6 / 1.52))
                            HStack(spacing: 14) {
                                coverBlock(p, side: side, maxWidth: row.size.width * 0.6)
                                // Éléments répartis sur la hauteur de la pochette (espaces égaux entre eux).
                                info(song, p, leading: true, sourceOnOwnLine: true, titleLines: 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: side)
                            }
                            .frame(width: row.size.width, height: row.size.height)
                        }
                        .frame(maxHeight: .infinity)
                        // Barres de 6 pt centrées dans 22 pt : 2 pt entre elles donnent le même écart visible (18 pt)
                        // qu'entre le volume et les pastilles (10 pt d'espacement).
                        VStack(spacing: 2) { bars(p) }
                        chips(p).padding(.horizontal, NowPlayingView.barInset)   // sous les barres, alignés sur leurs bords
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let gap = g.size.height * 0.025
                    VStack(spacing: gap) {
                        // Taille réduite si le texte est grand : titre, barres et pastilles restent toujours visibles.
                        let side = NowPlayingView.coverSide(in: g.size, scale: theme.scale)
                        coverBlock(p, side: side, maxWidth: g.size.width - 32)
                        info(song, p)
                        // Barres de 6 pt centrées dans 22 pt : 8 pt de moins entre elles pour le même écart visible
                        // qu'entre le volume et les pastilles.
                        VStack(spacing: gap - 8) { bars(p) }
                        chips(p).padding(.horizontal, NowPlayingView.barInset)   // alignés sur les bords de la barre de volume
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 4) {
                    Text(tr("Rien en lecture")).font(.headline)
                    Text(tr("Choisissez un morceau")).font(.subheadline).foregroundStyle(theme.muted)
                }
                .foregroundStyle(theme.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Pochette décalée à gauche, vinyle qui sort à droite (étiquette = pochette) et tourne pendant la lecture.
    /// Spotify (règles de la marque) : pochette jamais posée sur le disque qui tourne, coins de 4 pt, aucun message
    /// par-dessus (en cas d'erreur, la pochette n'est pas affichée).
    @ViewBuilder private func coverBlock(_ p: Player, side: CGFloat, maxWidth: CGFloat) -> some View {
            let spotify = model.isSpotify(p.current?.id.source)
            let art = spotify && p.errorMessage != nil ? nil : p.coverURL
            ZStack {
                // Tourne quand le son sort (Spotify : quand l'app Spotify joue, le son ne passe pas par ClassicPod).
                Vinyl(coverURL: spotify ? nil : p.coverURL, playing: p.audible || (p.remote != nil && p.isPlaying), theme: theme,
                      paletteURL: spotify ? p.coverURL : nil)
                    .frame(width: side * 0.94, height: side * 0.94)
                    .offset(x: side * 0.3)
                RemoteImage(url: art) { img in img.resizable().scaledToFill() } placeholder: {
                    ZStack { theme.chip; Image(systemName: "music.note").font(.system(size: 40)).foregroundStyle(theme.muted) }
                }
                .frame(width: side, height: side)
                // Fond opaque : le disque ne se voit pas à travers la pochette pendant son chargement.
                .background(theme.screenBackground)
                .clipShape(RoundedRectangle(cornerRadius: spotify ? SpotifyBrand.artworkCorner : 8))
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
                        Text(p.pendingSkip ? tr("appui central : réessayer · titre suivant dans {0} s", p.skipDelay) : tr("appui central : réessayer"))
                            .font(.system(size: 10 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(width: min(maxWidth, side * 1.6))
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
    }

    /// Source du titre : étiquette colorée, ou pour Spotify son logo officiel, qui mène au titre dans Spotify
    /// (« Écouter sur Spotify », ou « Obtenir Spotify gratuitement » si l'app n'est pas installée).
    @ViewBuilder private func sourceBadge(_ conn: Connection, _ song: Track) -> some View {
        if conn.kind == .spotify {
            let installed = SpotifyBrand.installed
            Button {
                Haptics.click()
                if installed, let u = SpotifyBrand.url("track", song.id.raw) { UIApplication.shared.open(u) }
                else { UIApplication.shared.open(SpotifyBrand.appStore) }
            } label: {
                HStack(spacing: 8) {
                    SpotifyLogo(dark: !theme.screenBackground.isLight, height: 20 * min(theme.scale, 1.15))
                    Text(installed ? tr("Écouter sur Spotify ›") : tr("Obtenir Spotify gratuitement ›"))
                        .font(.system(size: 12 * theme.scale, weight: .semibold)).foregroundStyle(theme.muted).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
        } else {
            SourceTag(name: conn.name, kind: conn.kind, scale: theme.scale)
        }
    }

    /// Titre, artiste, album · source, position dans la file.
    @ViewBuilder private func info(_ song: Track, _ p: Player, leading: Bool = false, title: Bool = true,
                                   sourceOnOwnLine: Bool = false, titleLines: Int = 1) -> some View {
            let conn = model.connection(song.id.source)
            let device = p.remote != nil ? p.remoteDevice.map { tr("sur {0}", $0) } : nil
            // Étape en cours (ouverture de Spotify…) : à la place de la position, en gris, sans alerte.
            let position = Group {
                if let n = p.notice, p.errorMessage == nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini).tint(theme.muted); Text(n) }
                } else {
                    Text(tr("{0} sur {1}", p.index + 1, p.queue.count))
                }
            }.font(.system(size: 12 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1)
            VStack(alignment: leading ? .leading : .center, spacing: 2) {
                if title {
                    Text(song.displayTitle).font(.system(size: 18 * theme.scale, weight: .bold)).lineLimit(titleLines)
                        .multilineTextAlignment(leading ? .leading : .center).fixedSize(horizontal: false, vertical: true)
                }
                if sourceOnOwnLine { Spacer(minLength: 0) }
                Text(song.artist).font(.system(size: 14 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1)
                if sourceOnOwnLine { Spacer(minLength: 0) }
                if !song.album.isEmpty {
                    // Paysage : jusqu'à 2 lignes, comme le titre.
                    Text(song.album).font(.system(size: 13 * theme.scale)).foregroundStyle(theme.muted).lineLimit(titleLines)
                        .multilineTextAlignment(leading ? .leading : .center).fixedSize(horizontal: false, vertical: true)
                }
                // Source : étiquette colorée selon le service (et appareil Spotify Connect à côté).
                if sourceOnOwnLine {
                    if !song.album.isEmpty { Spacer(minLength: 0) }
                    HStack(spacing: 6) {
                        if let conn { sourceBadge(conn, song) }
                        if let device { Text(device).font(.system(size: 12 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    position
                } else {
                    if conn?.kind == .spotify, let conn {
                        // Spotify : logo et lien sur leur ligne (jamais tronqués), appareil et position en dessous.
                        sourceBadge(conn, song).padding(.top, 3)
                        HStack(spacing: 6) {
                            if let device { Text(device).font(.system(size: 12 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1) }
                            position
                        }
                    } else {
                        HStack(spacing: 6) {
                            if let conn { sourceBadge(conn, song) }
                            if let device { Text(device).font(.system(size: 12 * theme.scale)).foregroundStyle(theme.muted).lineLimit(1) }
                            position
                        }
                        .padding(.top, 3)
                    }
                }
            }
            .foregroundStyle(theme.ink)
    }

    /// Avancement et volume.
    @ViewBuilder private func bars(_ p: Player) -> some View {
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
    }

    /// Aléatoire et répétition.
    @ViewBuilder private func chips(_ p: Player) -> some View {
            // Aléatoire et répétition : sélectionnés par l'appui central, réglés en tournant la molette.
            HStack(spacing: 8) {
                // Toucher une pastille : la sélectionne et change sa valeur.
                modeChip("shuffle", tr("Aléatoire"), p.shuffle ? tr("Oui") : tr("Non"), on: p.shuffle, focused: p.wheelMode == .shuffle)
                    .onTapGesture { Haptics.click(); p.wheelMode = .shuffle; p.setShuffle(!p.shuffle) }
                modeChip(p.repeatMode == .one ? "repeat.1" : "repeat", tr("Répétition"), p.repeatMode.label,
                         on: p.repeatMode != .off, focused: p.wheelMode == .repeatMode)
                    .onTapGesture {
                        Haptics.click(); p.wheelMode = .repeatMode
                        let all = Player.RepeatMode.allCases
                        p.setRepeat(all[((all.firstIndex(of: p.repeatMode) ?? 0) + 1) % all.count])
                    }
            }
    }
}

/// Étiquette de la source d'un titre : nom de la connexion sur la couleur du service.
struct SourceTag: View {
    let name: String
    let kind: SourceKind
    var scale: CGFloat = 1

    static func colors(_ k: SourceKind) -> (bg: Color, fg: Color) {
        switch k {
        case .audioStation: (Color(hex: "8EE07A"), Color(hex: "143D0C"))     // vert clair
        case .subsonic: (Color(hex: "F08A24"), .white)                       // orange
        case .deezer: (Color(hex: "A238FF"), .white)                         // violet
        case .spotify: (Color(hex: "13723A"), .white)                        // vert foncé
        case .jellyfin: (Color(hex: "2F7BEA"), .white)                       // bleu
        case .local: (Color(hex: "6B6F7A"), .white)                          // gris
        }
    }

    var body: some View {
        let c = Self.colors(kind)
        Text(name).font(.system(size: 11 * scale, weight: .semibold)).lineLimit(1)
            .foregroundStyle(c.fg)
            .padding(.horizontal, 7 * scale).padding(.vertical, 2 * scale)
            .background(c.bg, in: Capsule())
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
            // Barre fine, de même épaisseur active ou non (la barre active se distingue par son opacité) ;
            // zone tactile pleine hauteur.
            let thick = NowPlayingView.barThickness
            ZStack(alignment: .leading) {
                // Remplissage découpé par la forme arrondie de la barre : au début, il suit l'arrondi (pas de trait).
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.chip)
                    Rectangle().fill(LinearGradient(colors: [theme.accent.mix(.white, 0.24), theme.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * v)
                        .animation(dragValue == nil && animated ? .easeOut(duration: 0.2) : nil, value: v)
                }
                .frame(height: thick)
                .clipShape(Capsule())
            }
            .frame(width: g.size.width, height: g.size.height)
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

#if os(iOS)
/// Image distante pour « En cours » (pochette et étiquette du disque) : chargée une seule fois et gardée en mémoire,
/// avec deux nouvelles tentatives. AsyncImage abandonnait si l'écran se redessinait pendant le chargement
/// (avancement, disque qui tourne) et restait alors sur l'image par défaut.
struct RemoteImage<Content: View, Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var image: UIImage?

    static var cache: NSCache<NSURL, UIImage> { RemoteImageCache.shared }

    var body: some View {
        Group {
            if let image { content(Image(uiImage: image)) } else { placeholder() }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = Self.cache.object(forKey: url as NSURL) { image = hit; return }
            image = nil
            for attempt in 0..<3 {
                if Task.isCancelled { return }
                if let data = await CoverStore.imageData(url), let img = UIImage(data: data) {
                    Self.cache.setObject(img, forKey: url as NSURL)
                    image = img
                    return
                }
                try? await Task.sleep(for: .milliseconds(600 * (attempt + 1)))
            }
        }
    }
}

enum RemoteImageCache {
    nonisolated(unsafe) static let shared: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 40; return c }()
}
#endif
