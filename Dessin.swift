import SwiftUI

// Dessin des graphiques, sans la bibliothèque Swift Charts (l'app se fermait sur iOS 27 en ouvrant ces écrans).
// Tout est tracé dans un Canvas : aucun type générique, aucune vue par mesure.

/// Ce qu'un graphique trace, du fond vers l'avant
enum TraceGraphe {
    case bande(ClosedRange<Double>, Color)
    case seuil(Double, Color, tirets: [CGFloat] = [])
    case ligne([(x: Double, y: Double)], Color, epaisseur: CGFloat = 2, tirets: [CGFloat] = [], lisse: Bool = false)
    case barres([PointGraphe], largeur: CGFloat)            // depuis zéro
    case points([PointGraphe], diametre: CGFloat)
}

struct PointGraphe {
    var x: Double
    var y: Double
    var couleur: Color
}

/// Trait du curseur (plein) ou du second repère (tirets), avec son point sur la courbe
struct Marque {
    var x: Double
    var y: Double?
    var couleur: Color
    var tirets = false
}

/// Place des textes autour de la courbe, selon la taille de police de l'iPhone
struct MargesGraphe {
    var haut: CGFloat, droite: CGFloat, bas: CGFloat
    init(_ echelle: CGFloat) {
        let e = min(max(echelle, 0.9), 1.8)
        haut = 18 * e; droite = 36 * e; bas = 19 * e
    }
    func cadre(_ t: CGSize) -> CGRect { CGRect(x: 0, y: haut, width: max(t.width - droite, 0), height: max(t.height - haut - bas, 0)) }
}

/// Texte d'axe ; rétréci s'il dépasse la place prévue
private func ecrire(_ ctx: GraphicsContext, _ texte: String, _ p: CGPoint, _ ancre: UnitPoint, maxi: CGFloat = .infinity, couleur: Color = .kSub) {
    let t = ctx.resolve(Text(texte).font(.caption2.monospacedDigit()).foregroundStyle(couleur))
    let l = t.measure(in: CGSize(width: 400, height: 100)).width
    guard l > maxi, l > 0 else { ctx.draw(t, at: p, anchor: ancre); return }
    var c = ctx
    let k = max(maxi / l, 0.5)
    c.translateBy(x: p.x, y: p.y)
    c.scaleBy(x: k, y: k)
    c.draw(t, at: .zero, anchor: ancre)
}

private func trait(_ a: CGPoint, _ b: CGPoint) -> Path {
    var p = Path()
    p.move(to: a)
    p.addLine(to: b)
    return p
}

private let grille = Color.primary.opacity(0.18)

/// Courbes, axes et curseur. Animatable : le zoom au double toucher glisse au lieu de sauter.
struct DessinGraphe: View, Animatable {
    private var x0: Double, x1: Double, y0: Double, y1: Double
    private let axe: Axe
    private let unite: String
    private let marges: MargesGraphe
    private let lignesY: Int
    private let marques: [Marque]
    private let traces: (ClosedRange<Double>) -> [TraceGraphe]

    init(vue: ClosedRange<Double>, y: ClosedRange<Double>, axe: Axe, unite: String, marges: MargesGraphe, lignesY: Int,
         marques: [Marque], traces: @escaping (ClosedRange<Double>) -> [TraceGraphe]) {
        x0 = vue.lowerBound; x1 = vue.upperBound; y0 = y.lowerBound; y1 = y.upperBound
        self.axe = axe; self.unite = unite; self.marges = marges; self.lignesY = lignesY; self.marques = marques; self.traces = traces
    }

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(x0, x1), AnimatablePair(y0, y1)) }
        set {
            x0 = newValue.first.first; x1 = newValue.first.second
            y0 = newValue.second.first; y1 = newValue.second.second
        }
    }

    var body: some View {
        Canvas { ctx, taille in dessiner(ctx, taille) }
    }

    private func dessiner(_ ctx: GraphicsContext, _ taille: CGSize) {
        let c = marges.cadre(taille)
        guard c.width > 1, c.height > 1 else { return }
        let vue = plageSure(x0, x1), ry = plageSure(y0, y1)
        let px = { (x: Double) -> CGFloat in c.minX + CGFloat((x - vue.lowerBound) / vue.largeur) * c.width }
        let py = { (y: Double) -> CGFloat in c.maxY - CGFloat((y - ry.lowerBound) / ry.largeur) * c.height }

        // axes
        let g = graduationsY(ry, intervalles: lignesY)
        for v in g.valeurs {
            ctx.stroke(trait(CGPoint(x: c.minX, y: py(v)), CGPoint(x: c.maxX, y: py(v))), with: .color(grille), lineWidth: 0.5)
            ecrire(ctx, Fr.nombre(v, g.decimales), CGPoint(x: c.maxX + 6, y: py(v)), .leading, maxi: marges.droite - 6)
        }
        for v in axe.graduations(vue) {
            let t = axe.graduation(v, largeur: vue.largeur)
            ctx.stroke(trait(CGPoint(x: px(v), y: c.minY), CGPoint(x: px(v), y: c.maxY)), with: .color(grille), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
            ecrire(ctx, t, CGPoint(x: px(v), y: c.maxY + 5), .top)
        }
        ecrire(ctx, unite, CGPoint(x: taille.width, y: c.minY - 5), .bottomTrailing)

        // courbes, coupées au bord du cadre
        var d = ctx
        d.clip(to: Path(c))
        for t in traces(vue) {
            switch t {
            case .bande(let r, let couleur):
                let a = max(px(r.lowerBound), c.minX), b = min(px(r.upperBound), c.maxX)
                if b >= a { d.fill(Path(CGRect(x: a, y: c.minY, width: max(b - a, 1), height: c.height)), with: .color(couleur)) }
            case .seuil(let y, let couleur, let tirets):
                d.stroke(trait(CGPoint(x: c.minX, y: py(y)), CGPoint(x: c.maxX, y: py(y))), with: .color(couleur), style: StrokeStyle(lineWidth: 1, dash: tirets))
            case .ligne(let pts, let couleur, let epaisseur, let tirets, let lisse):
                d.stroke(courbe(pts, lisse: lisse, px, py), with: .color(couleur),
                         style: StrokeStyle(lineWidth: epaisseur, lineCap: tirets.isEmpty ? .round : .butt, lineJoin: .round, dash: tirets))
            case .barres(let pts, let largeur):
                for p in pts {
                    let a = py(0), b = py(p.y)
                    d.fill(Path(CGRect(x: px(p.x) - largeur / 2, y: min(a, b), width: largeur, height: abs(a - b))), with: .color(p.couleur))
                }
            case .points(let pts, let diametre):
                for p in pts { d.fill(rond(px(p.x), py(p.y), diametre), with: .color(p.couleur)) }
            }
        }
        for m in marques where vue.contains(m.x) {
            d.stroke(trait(CGPoint(x: px(m.x), y: c.minY), CGPoint(x: px(m.x), y: c.maxY)), with: .color(Color.primary.opacity(0.6)),
                     style: StrokeStyle(lineWidth: 1, dash: m.tirets ? [4, 3] : []))
            if let y = m.y {
                ctx.fill(rond(px(m.x), py(y), 13), with: .color(Color.kBg1))         // hors découpe : entier même au bord
                ctx.fill(rond(px(m.x), py(y), 9), with: .color(m.couleur))
            }
        }
    }

    private func rond(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)) }

    private func courbe(_ pts: [(x: Double, y: Double)], lisse: Bool, _ px: (Double) -> CGFloat, _ py: (Double) -> CGFloat) -> Path {
        var p = Path()
        guard pts.count > 1 else { return p }
        p.move(to: CGPoint(x: px(pts[0].x), y: py(pts[0].y)))
        let m = lisse ? pentesMonotones(pts.map(\.x), pts.map(\.y)) : []
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i], fin = CGPoint(x: px(b.x), y: py(b.y))
            if lisse {
                let h = (b.x - a.x) / 3
                p.addCurve(to: fin, control1: CGPoint(x: px(a.x + h), y: py(a.y + m[i - 1] * h)), control2: CGPoint(x: px(b.x - h), y: py(b.y - m[i] * h)))
            } else {
                p.addLine(to: fin)
            }
        }
        return p
    }
}

// MARK: - Barres : toucher une barre affiche sa valeur
struct Barre {
    let nom: String                                  // identifie la barre touchée
    var axe: String? = nil                           // texte sous la barre (sinon le nom)
    let valeurs: [(v: Double, couleur: Color)]       // côte à côte
    var texte = ""                                   // au-dessus de la barre
    var lu = ""                                      // VoiceOver
}

struct GraphiqueBarres: View {
    let barres: [Barre]
    let unite: String
    var uniteX = ""
    var hauteur: CGFloat = 230
    /// Barre touchée ; un second toucher la retire
    @Binding var choix: String?
    @ScaledMetric(relativeTo: .caption2) private var echelle: CGFloat = 1

    var body: some View {
        let m = MargesGraphe(echelle)
        Canvas { ctx, taille in dessiner(ctx, taille, m) }
            .frame(height: hauteur)
            .overlay {
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { p in
                            let l = m.cadre(g.size).width
                            guard l > 0, p.x >= 0, p.x < l, !barres.isEmpty else { return }
                            basculer(barres[min(Int(p.x / l * CGFloat(barres.count)), barres.count - 1)].nom)
                        }
                }
            }
            .sensoryFeedback(.selection, trigger: choix)
            .accessibilityElement(children: .ignore)
            .accessibilityChildren {
                HStack {
                    ForEach(barres.indices, id: \.self) { i in
                        Button("\(barres[i].axe ?? barres[i].nom) : \(barres[i].lu)") { basculer(barres[i].nom) }
                    }
                }
            }
    }

    private func basculer(_ nom: String) { choix = choix == nom ? nil : nom }

    private func dessiner(_ ctx: GraphicsContext, _ taille: CGSize, _ m: MargesGraphe) {
        var c = m.cadre(taille)
        if !uniteX.isEmpty { c.size.height -= m.bas * 0.8 }
        guard c.width > 1, c.height > 1, !barres.isEmpty else { return }
        let maxi = barres.flatMap { $0.valeurs.map(\.v) }.max() ?? 1
        let ry = plageSure(0, max(maxi, 0.1) * 1.15)
        let py = { (y: Double) -> CGFloat in c.maxY - CGFloat(y / ry.upperBound) * c.height }
        let g = graduationsY(ry, intervalles: 5)
        for v in g.valeurs {
            ctx.stroke(trait(CGPoint(x: c.minX, y: py(v)), CGPoint(x: c.maxX, y: py(v))), with: .color(grille), lineWidth: 0.5)
            ecrire(ctx, Fr.nombre(v, g.decimales), CGPoint(x: c.maxX + 6, y: py(v)), .leading, maxi: m.droite - 6)
        }
        ecrire(ctx, unite, CGPoint(x: taille.width, y: c.minY - 5), .bottomTrailing)
        if !uniteX.isEmpty { ecrire(ctx, uniteX, CGPoint(x: c.midX, y: taille.height), .bottom) }

        let place = c.width / CGFloat(barres.count)
        for (i, b) in barres.enumerated() where !b.valeurs.isEmpty {
            let milieu = c.minX + (CGFloat(i) + 0.5) * place, total = min(place * 0.64, 64), large = total / CGFloat(b.valeurs.count)
            let opacite = choix == nil || choix == b.nom ? 1 : 0.35
            for (j, v) in b.valeurs.enumerated() {
                let r = CGRect(x: milieu - total / 2 + CGFloat(j) * large, y: py(v.v), width: max(large - 1.5, 1), height: max(c.maxY - py(v.v), 0))
                ctx.fill(Path(roundedRect: r, cornerSize: CGSize(width: min(4, r.width / 2), height: min(4, r.height / 2))), with: .color(v.couleur.opacity(opacite)))
            }
            if !b.texte.isEmpty { ecrire(ctx, b.texte, CGPoint(x: milieu, y: py(b.valeurs.map(\.v).max() ?? 0) - 3), .bottom, maxi: place, couleur: .primary) }
            ecrire(ctx, b.axe ?? b.nom, CGPoint(x: milieu, y: c.maxY + 5), .top, maxi: place - 2)
        }
    }
}
