#if os(iOS)
import SwiftUI

/// Lettre d'index d'un titre : première lettre sans accent, « # » pour les chiffres et symboles.
func indexLetter(_ title: String) -> String {
    guard let c = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        .uppercased().unicodeScalars.first(where: { !CharacterSet.whitespaces.contains($0) }) else { return "#" }
    return ("A"..."Z").contains(String(c)) ? String(c) : "#"
}

/// Index alphabétique d'une liste : lettres présentes (dans l'ordre de la liste) et premier élément de chacune.
/// Seuls les éléments « avec pochette » (artistes, albums) comptent : les lignes d'action (Carrousel…) sont ignorées.
struct LetterIndex {
    var letters: [String] = []
    var first: [String: Int] = [:]
    var letterOf: [Int: String] = [:]

    init(_ items: [MenuItem]) {
        for (i, it) in items.enumerated() where it.cover != nil {
            let l = indexLetter(it.title)
            letterOf[i] = l
            if first[l] == nil { first[l] = i; letters.append(l) }
        }
        // « # » en tête, puis A…Z (l'ordre du NAS peut placer les chiffres n'importe où).
        letters.sort { a, b in a == "#" ? b != "#" : (b == "#" ? false : a < b) }
    }

    var isUseful: Bool { letters.count >= 2 }
}

extension Screen {
    /// Index alphabétique, recalculé seulement quand la liste change.
    var letterIndex: LetterIndex {
        if let c = letterCache, c.count == items.count, c.firstID == items.first?.id { return c.index }
        let idx = LetterIndex(items)
        letterCache = (items.count, items.first?.id, idx)
        return idx
    }
}

/// Règle alphabétique : la lettre de la sélection est surlignée ; toucher ou glisser le doigt saute à une lettre.
struct AlphabetBar: View {
    enum Axis { case vertical, horizontal }
    let axis: Axis
    let index: LetterIndex
    let current: String?
    let theme: Theme
    /// Lettre visée pendant le glissement du doigt (grande lettre affichée au centre par la vue parente).
    @Binding var scrubbing: String?
    let jump: (Int) -> Void

    var body: some View {
        GeometryReader { g in
            let n = max(index.letters.count, 1)
            let len = axis == .vertical ? g.size.height : g.size.width
            let cellLen = len / CGFloat(n)
            let layout = axis == .vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                ForEach(index.letters, id: \.self) { l in
                    let on = l == (scrubbing ?? current)
                    Text(l)
                        .font(.system(size: min(cellLen * 0.8, 12), weight: on ? .heavy : .semibold))
                        .foregroundStyle(on ? theme.accent : theme.muted)
                        .scaleEffect(on ? 1.35 : 1)
                        .frame(width: axis == .vertical ? g.size.width : cellLen,
                               height: axis == .vertical ? cellLen : g.size.height)
                }
            }
            .background(Capsule().fill(theme.screenBackground.opacity(scrubbing == nil ? 0.55 : 0.85)))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let p = axis == .vertical ? v.location.y : v.location.x
                        let i = min(max(Int(p / cellLen), 0), n - 1)
                        let l = index.letters[i]
                        if l != scrubbing {
                            scrubbing = l
                            if let target = index.first[l] { jump(target) }
                        }
                    }
                    .onEnded { _ in withAnimation(.easeOut(duration: 0.25)) { scrubbing = nil } }
            )
        }
    }
}

/// Grande lettre affichée au centre pendant qu'on glisse sur la règle.
struct LetterBubble: View {
    let letter: String?
    let theme: Theme
    var body: some View {
        if let letter {
            Text(letter).font(.system(size: 54, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 86, height: 86)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.accent.opacity(0.9)))
                .shadow(radius: 8)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}
#endif
