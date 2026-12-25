import SwiftUI
import UIKit

// Graphiques de l'app : curseur, zoom, écart entre deux points et plein écran, communs à toutes les courbes.
// Un doigt : curseur (ou déplacement une fois zoomé). Appui long : curseur dans tous les cas. Deux doigts : zoom.
// Double toucher : zoom, puis retour à la vue entière.

/// Ce que le curseur lit : la mesure la plus proche du doigt
struct Lecture {
    var x: Double
    var y: Double?                 // point posé sur la courbe (nil : plusieurs courbes)
    var valeur: String             // « 12,41 V »
    var titre: String              // « jeu. 24 déc. à 04:12:33 »
    var detail = ""                // « relevé hors ligne »
    var couleur = Color.kTeal
}

struct Legende: Identifiable {
    enum Genre { case ligne, tirets, bande, point }
    let nom: String
    let couleur: Color
    var genre = Genre.ligne
    var id: String { nom }
}

// MARK: - Graphique
struct Graphique: View {
    private let nom: String, unite: String
    private let axe: Axe
    private let domaine: ClosedRange<Double>
    private let mini: Double
    private let hauteur: CGFloat
    private let legende: [Legende]
    private let partage: Binding<EtatGraphe>?
    private let echelle: (ClosedRange<Double>) -> ClosedRange<Double>
    private let lire: (Double) -> Lecture?
    private let ecart: ((Lecture, Lecture) -> String)?
    private let traces: (ClosedRange<Double>) -> [TraceGraphe]
    @State private var propre = EtatGraphe()
    @State private var plein = false

    /// - Parameters:
    ///   - mini: plus petite largeur affichable (secondes, ou points de %)
    ///   - etat: à fournir pour que plusieurs courbes partagent curseur et zoom
    ///   - echelle: échelle verticale pour la partie affichée
    ///   - lire: mesure la plus proche d'une abscisse
    ///   - ecart: texte de l'écart entre deux mesures, de la plus ancienne à la plus récente
    ///   - traces: courbes à tracer pour la partie affichée
    init(_ nom: String, unite: String, axe: Axe = .temps, domaine: ClosedRange<Double>, mini: Double, hauteur: CGFloat = 220, legende: [Legende] = [],
         etat: Binding<EtatGraphe>? = nil,
         echelle: @escaping (ClosedRange<Double>) -> ClosedRange<Double>,
         lire: @escaping (Double) -> Lecture?,
         ecart: ((Lecture, Lecture) -> String)? = nil,
         traces: @escaping (ClosedRange<Double>) -> [TraceGraphe]) {
        self.nom = nom; self.unite = unite; self.axe = axe; self.mini = mini; self.hauteur = hauteur; self.legende = legende
        self.domaine = plageSure(domaine.lowerBound, max(domaine.upperBound, domaine.lowerBound + mini))
        self.partage = etat; self.echelle = echelle; self.lire = lire; self.ecart = ecart; self.traces = traces
    }

    var body: some View {
        surface(nil)
            .fullScreenCover(isPresented: $plein) {
                PleinEcran(nom: nom) { surface { plein = false } }
            }
    }

    private func surface(_ fermer: (() -> Void)?) -> some View {
        SurfaceGraphe(nom: nom, unite: unite, axe: axe, domaine: domaine, mini: mini, hauteur: fermer == nil ? hauteur : nil, legende: legende,
                            etat: partage ?? $propre, echelle: echelle, lire: lire, ecart: ecart, traces: traces,
                            pleinEcran: { if let fermer { fermer() } else { plein = true } }, reduit: fermer != nil)
    }
}

private struct SurfaceGraphe: View {
    let nom: String, unite: String
    let axe: Axe
    let domaine: ClosedRange<Double>
    let mini: Double
    let hauteur: CGFloat?
    let legende: [Legende]
    @Binding var etat: EtatGraphe
    let echelle: (ClosedRange<Double>) -> ClosedRange<Double>
    let lire: (Double) -> Lecture?
    let ecart: ((Lecture, Lecture) -> String)?
    let traces: (ClosedRange<Double>) -> [TraceGraphe]
    let pleinEcran: () -> Void
    let reduit: Bool                                 // déjà en plein écran : le bouton referme

    @State private var depart: ClosedRange<Double>?  // partie affichée au début du geste
    @State private var ancre = 0.0                   // abscisse sous les doigts au début du zoom
    @State private var surRepere = false             // le doigt déplace le second trait
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ScaledMetric(relativeTo: .caption2) private var police: CGFloat = 1

    var body: some View {
        let vue = partie(etat.vue)
        let y = echelle(partie(etat.vueY))
        let a = etat.curseur.flatMap(lire), b = etat.repere.flatMap(lire)
        let m = MargesGraphe(police)
        VStack(alignment: .leading, spacing: 8) {
            entete(vue, a, b)
            DessinGraphe(vue: vue, y: y, axe: axe, unite: unite, marges: m, lignesY: (hauteur ?? 200) < 130 ? 3 : 5,
                         marques: [b.map { Marque(x: $0.x, y: $0.y, couleur: $0.couleur, tirets: true) },
                                   a.map { Marque(x: $0.x, y: $0.y, couleur: $0.couleur) }].compactMap { $0 },
                         traces: traces)
            .accessibilityHidden(true)               // lu par la zone de gestes
            .overlay {
                GestesGraphe(nom: nom, lu: textes(vue, a, b).haut, zoome: etat.vue != nil, action: geste)
                    .padding(EdgeInsets(top: m.haut, leading: 0, bottom: m.bas, trailing: m.droite))
            }
            .frame(height: hauteur)
            .frame(maxHeight: hauteur == nil ? .infinity : nil)
            if !legende.isEmpty { LegendeGraphe(items: legende) }
        }
    }

    /// Partie affichée, ramenée dans la période si les données ont changé
    private func partie(_ v: ClosedRange<Double>?) -> ClosedRange<Double> {
        v.flatMap { borner($0.lowerBound, max($0.largeur, mini), domaine) } ?? domaine
    }

    // MARK: Lecture et boutons, au-dessus de la courbe : le doigt ne les cache pas
    private func textes(_ vue: ClosedRange<Double>, _ a: Lecture?, _ b: Lecture?) -> (haut: String, bas: String, couleur: Color?) {
        if let a, let b, let ecart {
            let (d, f) = a.x <= b.x ? (a, b) : (b, a)
            return (ecart(d, f), "\(d.valeur), \(d.titre)\n\(f.valeur), \(f.titre)", nil)
        }
        // curseur sorti de la partie affichée : la période, pas une valeur qu'on ne voit plus
        if let a, let c = etat.curseur, vue.contains(c) || vue.contains(a.x) { return (a.valeur, [a.titre, a.detail].filter { !$0.isEmpty }.joined(separator: "\n"), a.couleur) }
        return (axe.plage(vue), etat.vue == nil ? "Glisse ou touche pour lire, pince pour zoomer" : "Glisse pour te déplacer, appui long pour lire", nil)
    }

    private func entete(_ vue: ClosedRange<Double>, _ a: Lecture?, _ b: Lecture?) -> some View {
        let t = textes(vue, a, b)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let c = t.couleur { Circle().fill(c).frame(width: 8, height: 8) }
                    Text(t.haut).font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                }
                // deux lignes toujours réservées : la courbe ne bouge pas quand le curseur apparaît
                Text(t.bas).font(.caption.monospacedDigit()).foregroundStyle(Color.kSub)
                    .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lecture")
            if etat.vue != nil {
                bouton("minus.magnifyingglass", "Tout voir") { anime { etat.toutVoir() } }
            }
            if ecart != nil {
                bouton("ruler", "Écart entre deux points", actif: etat.repere != nil) { etat.basculerEcart(domaine) }
            }
            bouton(reduit ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                   reduit ? "Quitter le plein écran" : "Plein écran", action: pleinEcran)
        }
    }

    private func bouton(_ icone: String, _ texte: String, actif: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icone).font(.footnote.weight(.semibold))
                .foregroundStyle(actif ? Color.kBg1 : Color.primary)
                .frame(width: 32, height: 32)
                .background(actif ? AnyShapeStyle(Color.kTeal) : AnyShapeStyle(Color.primary.opacity(0.1)), in: Circle())
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(texte)
        .accessibilityAddTraits(actif ? .isSelected : [])
    }

    // MARK: Gestes (positions en fraction de la largeur de la courbe)
    private func geste(_ g: GestesGraphe.Geste) {
        let vue = partie(etat.vue)
        let x = { (f: Double) in vue.lowerBound + min(max(f, 0), 1) * vue.largeur }
        switch g {
        case .lire(let f, let debut):
            let v = x(f)
            if debut {
                if let r = etat.repere, let c = etat.curseur { surRepere = abs(r - v) < abs(c - v) } else { surRepere = false }
            }
            if surRepere { etat.repere = v } else { etat.curseur = v }
        case .deplacer(let d, let debut):
            if debut { depart = vue }
            guard let s = depart, etat.vue != nil else { return }
            etat.vue = borner(s.lowerBound - d * s.largeur, s.largeur, domaine)
        case .zoomer(let k, let f, let debut):
            if debut { depart = vue; ancre = x(f) }
            guard let s = depart, k > 0 else { return }
            let l = min(max(s.largeur / k, mini), domaine.largeur)
            etat.vue = borner(ancre - min(max(f, 0), 1) * l, l, domaine)
        case .fin:
            depart = nil
            anime { etat.vueY = etat.vue }
        case .toucher(let f):
            etat.toucher(x(f), domaine)
        case .decaler(let d):
            etat.curseur = min(max((etat.curseur ?? x(0.5)) + d * vue.largeur, vue.lowerBound), vue.upperBound)
        case .doubleToucher(let f):
            anime {
                if etat.vue != nil { etat.toutVoir() } else {
                    let l = max(domaine.largeur / 4, mini)
                    etat.vue = borner(x(f) - f * l, l, domaine)
                    etat.vueY = etat.vue
                }
            }
        }
    }

    private func anime(_ f: () -> Void) { withAnimation(reduce ? nil : .snappy(duration: 0.3), f) }
}

struct LegendeGraphe: View {
    let items: [Legende]
    var body: some View {
        // passe à la ligne quand la place manque (grande police, noms de bornes)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(items) { i in
                HStack(spacing: 6) {
                    Group {
                        switch i.genre {
                        case .ligne: Capsule().fill(i.couleur).frame(width: 14, height: 2.5)
                        case .tirets: HStack(spacing: 2) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(i.couleur).frame(width: 4, height: 2.5) } }
                        case .bande: RoundedRectangle(cornerRadius: 2).fill(i.couleur.opacity(0.45)).frame(width: 14, height: 10)
                        case .point: Circle().fill(i.couleur).frame(width: 6, height: 6)
                        }
                    }
                    .frame(width: 16)
                    Text(i.nom).font(.caption2).foregroundStyle(Color.kSub).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Plein écran, en paysage
private struct PleinEcran<Contenu: View>: View {
    let nom: String
    @ViewBuilder let contenu: () -> Contenu

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(nom.uppercased()).font(.caption.weight(.semibold)).tracking(1.1).foregroundStyle(Color.kSub)
            contenu()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(KonaBackdrop().ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)      // en paysage, la hauteur manque vite
        .preferredColorScheme(Theme.scheme)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { Ecran.tourner(paysage: true) }
        .onDisappear { Ecran.tourner(paysage: false) }
    }
}

/// Orientation : l'app reste en portrait, sauf un graphique en plein écran
@MainActor
enum Ecran {
    private(set) static var paysage = false

    static func tourner(paysage p: Bool) {
        paysage = p
        guard let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState != .unattached }) else { return }
        var vc = s.keyWindow?.rootViewController
        while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
        s.requestGeometryUpdate(.iOS(interfaceOrientations: p ? .landscape : .portrait)) { _ in }
    }
}

// MARK: - Gestes
/// Gestes UIKit : le défilement vertical de la page reste libre (un DragGesture SwiftUI le bloque dans une liste)
private struct GestesGraphe: UIViewRepresentable {
    enum Geste {
        case lire(Double, debut: Bool), deplacer(Double, debut: Bool), zoomer(Double, vers: Double, debut: Bool), fin
        case toucher(Double), doubleToucher(Double)
        case decaler(Double)
    }

    /// VoiceOver : une courbe est un seul élément ; balayer vers le haut ou le bas déplace le curseur
    final class Zone: UIView {
        var decaler: (Double) -> Void = { _ in }
        override func accessibilityIncrement() { decaler(0.05) }
        override func accessibilityDecrement() { decaler(-0.05) }
    }
    let nom: String
    let lu: String
    let zoome: Bool
    let action: (Geste) -> Void

    func makeCoordinator() -> Coordinateur { Coordinateur() }

    func makeUIView(context: Context) -> Zone {
        let v = Zone(), c = context.coordinator
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.accessibilityIdentifier = "gestes " + nom
        v.isAccessibilityElement = true
        v.accessibilityLabel = nom
        v.accessibilityTraits = .adjustable
        let glisser = UIPanGestureRecognizer(target: c, action: #selector(Coordinateur.glisser(_:)))
        glisser.maximumNumberOfTouches = 1
        let pincer = UIPinchGestureRecognizer(target: c, action: #selector(Coordinateur.pincer(_:)))
        let long = UILongPressGestureRecognizer(target: c, action: #selector(Coordinateur.appuyer(_:)))
        long.minimumPressDuration = 0.25
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinateur.doubleToucher(_:)))
        double.numberOfTapsRequired = 2
        let simple = UITapGestureRecognizer(target: c, action: #selector(Coordinateur.toucher(_:)))
        simple.require(toFail: double)
        let tous: [UIGestureRecognizer] = [glisser, pincer, long, double, simple]
        tous.forEach { $0.delegate = c; v.addGestureRecognizer($0) }
        return v
    }

    func updateUIView(_ v: Zone, context: Context) {
        v.accessibilityValue = lu
        v.decaler = { action(.decaler($0)) }
        context.coordinator.zoome = zoome
        context.coordinator.action = action
    }

    final class Coordinateur: NSObject, UIGestureRecognizerDelegate {
        var zoome = false
        var action: (Geste) -> Void = { _ in }
        private var deplace = false                  // le geste en cours déplace la courbe (sinon il lit)

        private func f(_ g: UIGestureRecognizer) -> Double { Double(g.location(in: g.view).x / max(g.view?.bounds.width ?? 1, 1)) }

        @objc func glisser(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                deplace = zoome
                g.setTranslation(.zero, in: g.view)
                action(deplace ? .deplacer(0, debut: true) : .lire(f(g), debut: true))
            case .changed:
                action(deplace ? .deplacer(Double(g.translation(in: g.view).x / max(g.view?.bounds.width ?? 1, 1)), debut: false) : .lire(f(g), debut: false))
            case .ended, .cancelled, .failed:
                if deplace { action(.fin) }
            default: break
            }
        }

        @objc func pincer(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began: action(.zoomer(Double(g.scale), vers: f(g), debut: true))
            case .changed where g.numberOfTouches >= 2: action(.zoomer(Double(g.scale), vers: f(g), debut: false))   // un doigt levé : le centre sauterait
            case .ended, .cancelled, .failed: action(.fin)
            default: break
            }
        }

        @objc func appuyer(_ g: UILongPressGestureRecognizer) {
            if g.state == .began { action(.lire(f(g), debut: true)) } else if g.state == .changed { action(.lire(f(g), debut: false)) }
        }
        @objc func toucher(_ g: UITapGestureRecognizer) { if g.state == .ended { action(.toucher(f(g))) } }
        @objc func doubleToucher(_ g: UITapGestureRecognizer) { if g.state == .ended { action(.doubleToucher(f(g))) } }

        /// Un geste surtout vertical reste pour le défilement de la page
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let t = p.translation(in: p.view), v = p.velocity(in: p.view)
            return abs(t.x) + abs(v.x) * 0.02 > abs(t.y) + abs(v.y) * 0.02
        }

        /// Retour par glissement (hors bord de l'écran) : la courbe passe avant
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool {
            g is UIPanGestureRecognizer && o is UIPanGestureRecognizer && !(o is UIScreenEdgePanGestureRecognizer)
                && !(o.view is UIScrollView) && o.view !== g.view
        }
    }
}

/// Ligne affichée quand le graphique vient de la copie gardée sur l'iPhone
struct SansReseau: View {
    let date: Date
    var body: some View {
        Label("Sans réseau : données reçues le \(Fr.instant(date.timeIntervalSince1970))", systemImage: "wifi.slash")
            .font(.footnote).foregroundStyle(Color.kGold)
    }
}

// MARK: - Courbes d'un trajet ou d'une recharge
/// Mesures d'une grandeur, triées par date
struct Serie {
    let xs: [Double], vs: [Double]
    init(_ m: [(x: Double, v: Double)]) {
        let t = m.sorted { $0.x < $1.x }
        xs = t.map(\.x); vs = t.map(\.v)
    }
    func bornes(_ r: ClosedRange<Double>) -> (min: Double, max: Double) { extremes(xs, vs, r) ?? (0, 1) }
}

struct CourbeMesures: View {
    enum Genre { case puissance, vitesse, niveau }
    let genre: Genre
    let serie: Serie
    var domaine: ClosedRange<Double>? = nil          // même période pour toutes les courbes d'un trajet
    var hauteur: CGFloat = 160
    var etat: Binding<EtatGraphe>? = nil
    /// Autres grandeurs au même instant (« 87 km/h · 64 % »)
    var detail: (Double) -> String = { _ in "" }

    var body: some View {
        let s = serie, g = genre
        let d = domaine ?? (s.xs.first ?? 0)...(s.xs.last ?? 1)
        Graphique(g.nom, unite: g.unite, domaine: d, mini: min(300, max(d.largeur / 2, 1)),
                           hauteur: hauteur, etat: etat,
                           echelle: { g.echelle(s.bornes($0)) },
                           lire: { x in
                               plusProche(s.xs, x).map { i in
                                   Lecture(x: s.xs[i], y: s.vs[i], valeur: g.texte(s.vs[i]), titre: Fr.instant(s.xs[i]), detail: detail(s.xs[i]), couleur: g.couleur(s.vs[i]))
                               }
                           },
                           ecart: { a, b in "\(g.ecart((b.y ?? 0) - (a.y ?? 0))) en \(Fr.duree(b.x - a.x))" }) { vue in
            let l = mesuresVisibles(s.xs, s.vs, vue, tranches: g == .puissance ? 60 : 200)
            if g == .puissance {
                let large = max(2, min(12, 220 / CGFloat(max(l.count, 1))))
                return [.barres(l.map { PointGraphe(x: s.xs[$0], y: s.vs[$0], couleur: g.couleur(s.vs[$0])) }, largeur: large),
                        .seuil(0, Color.primary.opacity(0.2))]
            }
            return [.ligne(l.map { (x: s.xs[$0], y: s.vs[$0]) }, g.couleur(0), lisse: true)]
        }
    }
}

private extension CourbeMesures.Genre {
    var nom: String { switch self { case .puissance: "Puissance"; case .vitesse: "Vitesse"; case .niveau: "Niveau de charge" } }
    var unite: String { switch self { case .puissance: "kW"; case .vitesse: "km/h"; case .niveau: "%" } }
    func texte(_ v: Double) -> String {
        switch self {
        case .puissance: "\(fr(v)) kW" + (v < -0.5 ? " · récupération" : "")
        case .vitesse: "\(fr(v, 0)) km/h"
        case .niveau: "\(fr(v)) %"
        }
    }
    func ecart(_ d: Double) -> String {
        switch self {
        case .puissance: "\(Fr.signe(d, 1)) kW"
        case .vitesse: "\(Fr.signe(d, 0)) km/h"
        case .niveau: "\(Fr.signe(d, 1)) %"
        }
    }
    func couleur(_ v: Double) -> Color {
        switch self {
        case .puissance: v < 0 ? .kTeal : v > 30 ? .kRed : .kGold
        case .vitesse: .kBlue
        case .niveau: .kTeal
        }
    }
    func echelle(_ b: (min: Double, max: Double)) -> ClosedRange<Double> {
        switch self {
        case .puissance: min(0, b.min * 1.1)...max(1, b.max * 1.1)
        case .vitesse: 0...max(20, (b.max / 10).rounded(.up) * 10)
        case .niveau: max(0, b.min - 3)...max(min(100, b.max + 3), max(0, b.min - 3) + 1)
        }
    }
}
