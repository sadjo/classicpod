#if os(iOS)
import ClassicPodCore
import SwiftUI

/// Défilement continu au doigt (sans vibration) : la position suit le doigt, puis glisse sur son élan en ralentissant
/// et se cale sur l'élément le plus proche. La position est exprimée en « unités » : une pochette (carrousel)
/// ou une ligne (grille). La sélection est mise à jour au passage, sans retour haptique.
@MainActor @Observable
final class Flick {
    /// Écart fractionnaire entre la position réelle et l'unité sélectionnée (-0,5…0,5 en glissade).
    var frac: Double = 0
    /// Geste ou glissade en cours : pas d'animation implicite des positions.
    private(set) var active = false
    /// Doigt posé (geste en cours) ; un nouveau geste pendant une glissade la reprend là où elle en est.
    private(set) var dragging = false
    private var startPos = 0.0
    private var unit = 0
    private var task: Task<Void, Never>?

    func begin(at unit: Int) {
        task?.cancel()
        self.unit = unit
        startPos = Double(unit) + frac
        active = true
        dragging = true
    }

    /// Pendant le geste : position = départ + distance parcourue (en unités), avec un léger débord aux extrémités.
    func drag(units: Double, max maxUnit: Int, apply: (Int) -> Void) {
        set(min(max(startPos + units, -0.35), Double(maxUnit) + 0.35), maxUnit, apply)
    }

    /// Au lâcher : la position d'arrivée est calculée dès le départ (élan prolongé, arrondi à l'unité la plus proche),
    /// puis la liste y glisse en ralentissant (courbe de décélération, vitesse initiale = vitesse du doigt) :
    /// pas d'arrêt brusque ni de recalage en arrière à la fin.
    func end(velocity: Double, max maxUnit: Int, apply: @escaping (Int) -> Void) {
        dragging = false
        let p0 = Double(unit) + frac
        let projected = p0 + velocity / 1.6                       // distance d'élan (décroissance exponentielle)
        let target = Double(min(max(Int(projected.rounded()), 0), maxUnit))
        let delta = target - p0
        guard abs(delta) > 0.001 else { frac = 0; active = false; return }
        // Courbe 1-(1-x)³ : vitesse initiale 3·Δ/T, égale à celle du doigt si possible.
        let duration = min(max(abs(velocity) > 0.1 ? 3 * abs(delta) / abs(velocity) : 0.3, 0.25), 2.2)
        task = Task { [weak self] in
            let t0 = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                guard let self, !Task.isCancelled else { return }
                let x = min(Date().timeIntervalSince(t0) / duration, 1)
                let e = 1 - pow(1 - x, 3)
                self.set(p0 + delta * e, maxUnit, apply)
                if x >= 1 { break }
            }
            guard let self, !Task.isCancelled else { return }
            self.frac = 0
            self.active = false
        }
    }

    private func set(_ p: Double, _ maxUnit: Int, _ apply: (Int) -> Void) {
        let u = min(max(Int(p.rounded()), 0), maxUnit)
        if u != unit { unit = u; apply(u) }
        frac = p - Double(u)
    }
}

/// Carrousel des albums ou des artistes : molette (crans, vibrations) ou balayage gauche/droite (continu).
/// Styles (Apparence → Carrousel) : Diapositive, 3D (pochettes inclinées avec reflet), Fondu, Grille.
struct CarouselView: View {
    @Environment(AppModel.self) private var model
    let screen: Screen
    let theme: Theme
    @State private var flick = Flick()
    @State private var scrubbing: String?

    var body: some View {
        // Spotify : grille seulement (pochettes à plat, ni inclinées, ni reflétées, ni superposées : règles de Spotify).
        if model.settings.carouselStyle == .grille || model.isSpotify(screen.sourceID) {
            GridCarouselView(screen: screen, theme: theme)
        } else {
            flowBody
        }
    }

    private var flowBody: some View {
        let style = model.settings.carouselStyle
        return GeometryReader { g in
            // Place réservée sous les pochettes : titre, sous-titre, « n sur m » (à la taille de texte choisie) et règle ;
            // les pochettes prennent le reste (écran bas en paysage : la règle n'est plus coupée).
            let ruler: CGFloat = screen.letterIndex.isUseful ? 24 : 0
            let texts = (16 + 13 + 11) * 1.25 * theme.scale + 10
            let zone = max(80, min(g.size.height * 0.74, g.size.height - texts - ruler))
            let side = min(g.size.width * (style == .troisD ? 0.5 : 0.58), zone * 0.84)
            let sel = screen.selection
            let stepLen = max(side * 0.55, 50)
            VStack(spacing: 0) {
                ZStack {
                    if style == .fondu {
                        if let item = screen.items[safe: sel], let key = item.cover {
                            CoverImage(key: key)
                                .frame(width: side, height: side)
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                                .offset(x: -CGFloat(flick.frac) * side * 0.3)
                                .id(sel)
                                .transition(.opacity)
                        }
                    } else {
                        ForEach(window(sel), id: \.self) { i in
                            if let key = screen.items[i].cover {
                                cover(key, side: side, rel: Double(i - sel) - flick.frac, style: style)
                            }
                        }
                    }
                }
                .frame(width: g.size.width, height: zone)
                .animation(flick.active ? nil : (style == .fondu ? .easeInOut(duration: 0.3) : .spring(response: 0.32, dampingFraction: 0.86)), value: sel)

                VStack(spacing: 2) {
                    let item = screen.items[safe: sel]
                    Text(item?.title ?? "").font(.system(size: 16 * theme.scale, weight: .bold)).lineLimit(1)
                        .foregroundStyle(theme.ink)
                    Text(item?.subtitle ?? " ").font(.system(size: 13 * theme.scale)).lineLimit(1).foregroundStyle(theme.muted)
                    Text(tr("{0} sur {1}", sel + 1, screen.items.count)).font(.system(size: 11 * theme.scale)).foregroundStyle(theme.muted)
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                let idx = screen.letterIndex
                if idx.isUseful {
                    AlphabetBar(axis: .horizontal, index: idx, current: idx.letterOf[sel], theme: theme,
                                scrubbing: $scrubbing) { target in screen.selection = target }
                        .frame(height: 18)
                        .padding(.horizontal, 6).padding(.bottom, 4)
                }
            }
            .overlay { LetterBubble(letter: scrubbing, theme: theme).offset(y: -g.size.height * 0.12) }
            .background(LinearGradient(colors: [theme.listTop, theme.screenBackground], startPoint: .top, endPoint: .bottom))
            .contentShape(Rectangle())
            .onTapGesture { model.select() }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        if !flick.dragging { flick.begin(at: screen.selection) }
                        flick.drag(units: -v.translation.width / stepLen, max: screen.items.count - 1) { screen.selection = $0 }
                    }
                    .onEnded { v in
                        flick.end(velocity: -v.velocity.width / stepLen, max: screen.items.count - 1) { screen.selection = $0 }
                    }
            )
        }
        .onChange(of: screen.selection) { _, new in prefetchAround(new) }
        .onAppear { prefetchAround(screen.selection) }
    }

    /// Pochettes affichées autour de la sélection.
    private func window(_ sel: Int) -> [Int] {
        let n = screen.items.count
        guard n > 0 else { return [] }
        return Array(max(0, sel - 5)...min(n - 1, sel + 5))
    }

    private func prefetchAround(_ sel: Int) {
        let n = screen.items.count
        guard n > 0 else { return }
        for i in max(0, sel - 8)...min(n - 1, sel + 12) { if let k = screen.items[i].cover { model.covers.request(k) } }
    }

    /// Placement continu d'une pochette selon sa distance (fractionnaire) à la position courante.
    @ViewBuilder
    private func cover(_ key: CoverKey, side: CGFloat, rel: Double, style: CarouselStyle) -> some View {
        let a = abs(rel), sign: Double = rel < 0 ? -1 : 1
        let near = min(a, 1)                                  // 0 au centre, 1 dès la première voisine
        switch style {
        case .diapositive:
            CoverImage(key: key)
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                .scaleEffect(1 - 0.2 * near)
                .offset(x: CGFloat(rel) * side * 0.95)
                .opacity(a > 2.5 ? 0 : 1 - 0.25 * near)
                .zIndex(-a)
        case .troisD:
            // De face au centre ; inclinées et empilées sur les côtés, avec reflet.
            let x = sign * (Double(side) * 0.66 * near + max(a - 1, 0) * Double(side) * 0.24)
            ReflectedCover(key: key, side: side)
                .rotation3DEffect(.degrees(-sign * 62 * near), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.45)
                .scaleEffect(1 - 0.1 * near)
                .offset(x: CGFloat(x), y: side * 0.08)
                .opacity(a > 4.5 ? 0 : 1)
                .zIndex(-a)
        case .fondu, .grille:
            EmptyView()
        }
    }
}

/// Style « Grille » : deux colonnes ; un cran de molette = vignette suivante (gauche, droite, puis ligne du dessous) ;
/// balayage haut/bas continu (une unité = une ligne). Première ligne calée en haut, dernière en bas.
struct GridCarouselView: View {
    @Environment(AppModel.self) private var model
    let screen: Screen
    let theme: Theme
    @State private var flick = Flick()
    @State private var scrubbing: String?

    var body: some View {
        GeometryReader { g in
            let idx = screen.letterIndex
            let bar: CGFloat = idx.isUseful ? 18 : 0         // règle alphabétique à droite
            let pad: CGFloat = 10
            // Colonnes : 2 en portrait, plus en paysage (vignettes d'au plus 60 % de la hauteur : ≈ 2 lignes visibles).
            let cols = max(2, Int(((g.size.width - bar - pad) / (g.size.height * 0.6 + pad)).rounded(.up)))
            let cell = (g.size.width - bar - pad * CGFloat(cols + 1)) / CGFloat(cols)
            let gapName: CGFloat = 10                       // entre la pochette et son nom (cadre de sélection compris)
            let inset: CGFloat = 14                         // marges en haut et en bas de la grille
            let rowH = cell + gapName + 16 * theme.scale + pad + 6   // vignette + espace + nom + espace
            let sel = screen.selection
            let selRow = sel / cols
            let rows = (screen.items.count + cols - 1) / cols
            let content = CGFloat(rows) * rowH + inset * 2
            let rowPos = CGFloat(Double(selRow) + flick.frac)
            let centered = g.size.height / 2 - rowH / 2 - rowPos * rowH - inset
            let lowest = min(0, g.size.height - content)        // dernière ligne au bas de l'écran
            let top = max(min(centered, 0), lowest)
            let rowsAround = Int(ceil(g.size.height / rowH / 2)) + 2
            ZStack(alignment: .topLeading) {
                ForEach(visibleIndices(selRow: selRow, rowsAround: rowsAround, cols: cols), id: \.self) { i in
                    let item = screen.items[i]
                    let isSel = i == sel
                    let spotify = model.isSpotify(screen.sourceID)
                    VStack(spacing: gapName) {
                        if let key = item.cover {
                            // Sélection : cadre autour de la pochette (jamais par-dessus pour Spotify).
                            CoverImage(key: key, corner: spotify ? SpotifyBrand.artworkCorner : 6)
                                .frame(width: cell, height: cell)
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(isSel && !spotify ? theme.accent : .clear, lineWidth: 3))
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(isSel && spotify ? theme.accent : .clear, lineWidth: 3).padding(-4))
                                .shadow(color: .black.opacity(isSel ? 0.4 : 0.15), radius: isSel ? 6 : 2, y: 2)
                        }
                        Text(item.title).font(.system(size: 12 * theme.scale, weight: isSel ? .bold : .regular)).lineLimit(1)
                            .foregroundStyle(isSel ? theme.accent : theme.ink)
                            .frame(width: cell)
                    }
                    .scaleEffect(isSel ? 1.0 : 0.94)
                    .position(x: pad + cell / 2 + CGFloat(i % cols) * (cell + pad),
                              y: top + inset + CGFloat(i / cols) * rowH + rowH / 2)
                    .onTapGesture { screen.selection = i; model.select() }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .overlay(alignment: .trailing) {
                if idx.isUseful {
                    AlphabetBar(axis: .vertical, index: idx, current: idx.letterOf[sel], theme: theme,
                                scrubbing: $scrubbing) { target in screen.selection = target }
                        .frame(width: 18).padding(.vertical, 4).padding(.trailing, 1)
                }
            }
            .overlay { LetterBubble(letter: scrubbing, theme: theme) }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        if !flick.dragging { flick.begin(at: screen.selection / cols) }
                        flick.drag(units: -v.translation.height / rowH, max: max(rows - 1, 0)) { r in
                            screen.selection = min(r * cols + screen.selection % cols, screen.items.count - 1)
                        }
                    }
                    .onEnded { v in
                        flick.end(velocity: -v.velocity.height / rowH, max: max(rows - 1, 0)) { r in
                            screen.selection = min(r * cols + screen.selection % cols, screen.items.count - 1)
                        }
                    }
            )
            .animation(flick.active ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: sel)
        }
        .background(LinearGradient(colors: [theme.listTop, theme.screenBackground], startPoint: .top, endPoint: .bottom))
        .onChange(of: screen.selection) { _, new in prefetch(new) }
        .onAppear { prefetch(screen.selection) }
    }

    private func visibleIndices(selRow: Int, rowsAround: Int, cols: Int) -> [Int] {
        let n = screen.items.count
        guard n > 0 else { return [] }
        let first = max(0, (selRow - rowsAround) * cols)
        let last = min(n - 1, (selRow + rowsAround) * cols + cols - 1)
        return first <= last ? Array(first...last) : []
    }

    private func prefetch(_ sel: Int) {
        let n = screen.items.count
        guard n > 0 else { return }
        for i in max(0, sel - 12)...min(n - 1, sel + 24) { if let k = screen.items[i].cover { model.covers.request(k) } }
    }
}

/// Pochette avec reflet en dessous (style 3D).
struct ReflectedCover: View {
    let key: CoverKey
    let side: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            CoverImage(key: key, corner: 2).frame(width: side, height: side)
            CoverImage(key: key, corner: 2).frame(width: side, height: side)
                .scaleEffect(x: 1, y: -1)
                .frame(width: side, height: side * 0.32, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
        }
        .frame(height: side * 1.34, alignment: .top)
        .offset(y: side * 0.17)
    }
}
#endif
