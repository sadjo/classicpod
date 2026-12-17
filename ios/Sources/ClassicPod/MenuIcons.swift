#if os(iOS)
import ClassicPodCore
import SwiftUI

/// Icônes des lignes de menu, dessinées dans le style de l'icône du carrousel : traits de 1,6 sur une grille de 24,
/// couleur du texte de la ligne, aplats discrets. Pictogrammes évocateurs (pas les logos officiels des services).
enum MenuIcon: Equatable {
    case carousel, star, nowPlaying, shuffle, gear
    /// Déplacer (ordre des connexions) : deux flèches haut / bas dans une pastille.
    case move
    case source(SourceKind)
}

struct MenuIconView: View {
    let icon: MenuIcon
    let ink: Color
    let fill: Color

    var body: some View {
        if icon == .carousel {
            CarouselIcon(ink: ink, fill: fill)
        } else if icon == .source(.spotify) {
            // Icône officielle de Spotify (jamais redessinée : règles de la marque).
            SpotifyLogo(dark: ink.isLight, iconOnly: true)   // encre claire = fond sombre : logo blanc
        } else {
            Canvas { ctx, size in
                let k = min(size.width, size.height) / 24
                ctx.scaleBy(x: k, y: k)
                draw(&ctx)
            }
        }
    }

    private var line: StrokeStyle { StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round) }

    private func draw(_ ctx: inout GraphicsContext) {
        let soft = GraphicsContext.Shading.color(ink.opacity(0.14))
        let solid = GraphicsContext.Shading.color(ink)
        switch icon {
        case .carousel:
            break
        case .star:
            var p = Path()
            for i in 0..<10 {
                let r: CGFloat = i % 2 == 0 ? 9.5 : 4
                let a = CGFloat(Double(i) * .pi / 5 - .pi / 2)
                let pt = CGPoint(x: 12 + r * cos(a), y: 12.8 + r * sin(a))
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
            p.closeSubpath()
            ctx.fill(p, with: soft)
            ctx.stroke(p, with: solid, style: line)
        case .nowPlaying:
            // Petit baladeur : boîtier, écran, molette.
            let body = Path(roundedRect: CGRect(x: 6.5, y: 2.5, width: 11, height: 19), cornerRadius: 2.2)
            ctx.fill(body, with: .color(fill))
            ctx.stroke(body, with: solid, style: line)
            ctx.fill(Path(roundedRect: CGRect(x: 8.5, y: 4.5, width: 7, height: 5.5), cornerRadius: 0.8), with: soft)
            ctx.stroke(Path(roundedRect: CGRect(x: 8.5, y: 4.5, width: 7, height: 5.5), cornerRadius: 0.8), with: solid, style: StrokeStyle(lineWidth: 1.1))
            ctx.stroke(Path(ellipseIn: CGRect(x: 8.7, y: 12, width: 6.6, height: 6.6)), with: solid, style: line)
            ctx.fill(Path(ellipseIn: CGRect(x: 11, y: 14.3, width: 2, height: 2)), with: solid)
        case .shuffle:
            var a = Path(); a.move(to: CGPoint(x: 3, y: 7)); a.addCurve(to: CGPoint(x: 19, y: 17), control1: CGPoint(x: 11, y: 7), control2: CGPoint(x: 11, y: 17))
            var b = Path(); b.move(to: CGPoint(x: 3, y: 17)); b.addCurve(to: CGPoint(x: 19, y: 7), control1: CGPoint(x: 11, y: 17), control2: CGPoint(x: 11, y: 7))
            ctx.stroke(a, with: solid, style: line); ctx.stroke(b, with: solid, style: line)
            for y in [CGFloat(7), 17] {
                var h = Path(); h.move(to: CGPoint(x: 16.5, y: y - 2.8)); h.addLine(to: CGPoint(x: 20, y: y)); h.addLine(to: CGPoint(x: 16.5, y: y + 2.8))
                ctx.stroke(h, with: solid, style: line)
            }
        case .move:
            ctx.fill(Path(roundedRect: CGRect(x: 3, y: 2.5, width: 18, height: 19), cornerRadius: 5), with: soft)
            for (x, up) in [(CGFloat(9), true), (CGFloat(15), false)] {
                var shaft = Path(); shaft.move(to: CGPoint(x: x, y: 6)); shaft.addLine(to: CGPoint(x: x, y: 18))
                ctx.stroke(shaft, with: solid, style: line)
                let tip: CGFloat = up ? 6 : 18, back: CGFloat = up ? 9.5 : 14.5
                var head = Path(); head.move(to: CGPoint(x: x - 3, y: back)); head.addLine(to: CGPoint(x: x, y: tip))
                head.addLine(to: CGPoint(x: x + 3, y: back))
                ctx.stroke(head, with: solid, style: line)
            }
        case .gear:
            var g = Path()
            let teeth = 8
            for i in 0..<(teeth * 4) {
                let a = CGFloat(Double(i) * 2 * .pi / Double(teeth * 4) - .pi / 2)
                let r: CGFloat = (i % 4 == 1 || i % 4 == 2) ? 10 : 7.6
                let pt = CGPoint(x: 12 + r * cos(a), y: 12 + r * sin(a))
                i == 0 ? g.move(to: pt) : g.addLine(to: pt)
            }
            g.closeSubpath()
            ctx.fill(g, with: soft)
            ctx.stroke(g, with: solid, style: line)
            ctx.stroke(Path(ellipseIn: CGRect(x: 8.6, y: 8.6, width: 6.8, height: 6.8)), with: solid, style: line)
        case .source(let kind):
            drawSource(kind, &ctx, soft, solid)
        }
    }

    private func drawSource(_ kind: SourceKind, _ ctx: inout GraphicsContext, _ soft: GraphicsContext.Shading, _ solid: GraphicsContext.Shading) {
        switch kind {
        case .audioStation:
            // Carré blanc et casque.
            let sq = Path(roundedRect: CGRect(x: 2.5, y: 2.5, width: 19, height: 19), cornerRadius: 4.5)
            ctx.fill(sq, with: .color(.white))
            ctx.stroke(sq, with: solid, style: line)
            let dark = GraphicsContext.Shading.color(Color(white: 0.15))
            var arc = Path()
            arc.addArc(center: CGPoint(x: 12, y: 13.5), radius: 6, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(arc, with: dark, style: line)
            ctx.fill(Path(roundedRect: CGRect(x: 5.2, y: 12.5, width: 3.2, height: 5.5), cornerRadius: 1.2), with: dark)
            ctx.fill(Path(roundedRect: CGRect(x: 15.6, y: 12.5, width: 3.2, height: 5.5), cornerRadius: 1.2), with: dark)
        case .deezer:
            // Égaliseur : colonnes de barres.
            let heights = [2, 3, 5, 4, 3]
            for (i, n) in heights.enumerated() {
                for j in 0..<n {
                    let r = CGRect(x: 2.5 + CGFloat(i) * 4, y: 19.5 - CGFloat(j) * 3, width: 3.2, height: 2.1)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 0.5), with: solid)
                }
            }
        case .subsonic:
            // Disque : sillons et étiquette.
            ctx.fill(Path(ellipseIn: CGRect(x: 3, y: 3, width: 18, height: 18)), with: soft)
            ctx.stroke(Path(ellipseIn: CGRect(x: 3, y: 3, width: 18, height: 18)), with: solid, style: line)
            var groove = Path()
            groove.addArc(center: CGPoint(x: 12, y: 12), radius: 6, startAngle: .degrees(200), endAngle: .degrees(290), clockwise: false)
            ctx.stroke(groove, with: solid, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            ctx.stroke(Path(ellipseIn: CGRect(x: 9.5, y: 9.5, width: 5, height: 5)), with: solid, style: line)
        case .jellyfin:
            // Triangle arrondi et son cœur.
            var t = Path()
            t.move(to: CGPoint(x: 12, y: 3)); t.addLine(to: CGPoint(x: 21.5, y: 20)); t.addLine(to: CGPoint(x: 2.5, y: 20)); t.closeSubpath()
            ctx.fill(t, with: soft)
            ctx.stroke(t, with: solid, style: line)
            var i = Path()
            i.move(to: CGPoint(x: 12, y: 11)); i.addLine(to: CGPoint(x: 15.5, y: 17)); i.addLine(to: CGPoint(x: 8.5, y: 17)); i.closeSubpath()
            ctx.fill(i, with: solid)
        case .spotify:
            // Cercle et trois arcs.
            ctx.fill(Path(ellipseIn: CGRect(x: 2.5, y: 2.5, width: 19, height: 19)), with: soft)
            ctx.stroke(Path(ellipseIn: CGRect(x: 2.5, y: 2.5, width: 19, height: 19)), with: solid, style: line)
            for (y, w, lw) in [(CGFloat(9), CGFloat(11), CGFloat(1.9)), (12.3, 9, 1.6), (15.3, 7, 1.4)] {
                var a = Path()
                a.move(to: CGPoint(x: 12 - w / 2, y: y)); a.addQuadCurve(to: CGPoint(x: 12 + w / 2, y: y + 0.8), control: CGPoint(x: 12, y: y - 2.2))
                ctx.stroke(a, with: solid, style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
        case .local:
            let ph = Path(roundedRect: CGRect(x: 7, y: 2.5, width: 10, height: 19), cornerRadius: 2.5)
            ctx.fill(ph, with: soft)
            ctx.stroke(ph, with: solid, style: line)
            ctx.fill(Path(roundedRect: CGRect(x: 10.5, y: 4.2, width: 3, height: 1.2), cornerRadius: 0.6), with: solid)
        }
    }
}
#endif
