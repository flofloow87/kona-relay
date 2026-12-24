import Foundation

// Calculs des graphiques (sans interface) : zoom, déplacement, tri des mesures à tracer, textes du curseur.
// Fichier sans SwiftUI : testé hors iPhone par Essais/calculs.swift.

extension ClosedRange where Bound == Double {
    var largeur: Double { upperBound - lowerBound }
}

/// Intervalle toujours valable : une borne absente ou inversée ne ferme pas l'app
func plageSure(_ a: Double, _ b: Double) -> ClosedRange<Double> {
    guard a.isFinite, b.isFinite else { return 0...1 }
    return a < b ? a...b : a...(a + 1)
}

/// État d'un graphique : partie affichée, curseur et repère de comparaison. Partageable entre plusieurs courbes.
struct EtatGraphe: Equatable {
    var vue: ClosedRange<Double>?        // partie affichée (nil : toute la période)
    var vueY: ClosedRange<Double>?       // partie qui règle l'échelle verticale : change à la fin du geste, sinon la courbe saute
    var curseur: Double?
    var repere: Double?                  // second trait, pour mesurer un écart

    mutating func toutVoir() { vue = nil; vueY = nil }

    /// Écart : pose deux traits autour du curseur, ou retire le second
    mutating func basculerEcart(_ total: ClosedRange<Double>) {
        if repere != nil { repere = nil; return }
        let v = vue ?? total
        let a = curseur.flatMap { v.contains($0) ? $0 : nil } ?? v.lowerBound + 0.3 * v.largeur
        let pas = 0.35 * v.largeur
        repere = a
        curseur = a + pas <= v.upperBound ? a + pas : a - pas
    }

    /// Toucher : pose ou déplace le trait le plus proche ; toucher le trait seul le retire
    mutating func toucher(_ x: Double, _ total: ClosedRange<Double>) {
        let v = vue ?? total
        if let r = repere, let c = curseur {
            if abs(r - x) < abs(c - x) { repere = x } else { curseur = x }
        } else if let c = curseur, abs(c - x) < 0.05 * v.largeur {
            curseur = nil
        } else {
            curseur = x
        }
    }
}

/// Partie affichée de `largeur` à partir de `debut`, gardée dans la période ; nil si elle couvre toute la période
func borner(_ debut: Double, _ largeur: Double, _ total: ClosedRange<Double>) -> ClosedRange<Double>? {
    guard largeur > 0, largeur < total.largeur * 0.999 else { return nil }
    let d = min(max(debut, total.lowerBound), total.upperBound - largeur)
    return d...(d + largeur)
}

/// Rang de la première valeur ≥ v (liste triée), ou `xs.count`
func rang(_ xs: [Double], _ v: Double) -> Int {
    var a = 0, b = xs.count
    while a < b {
        let m = (a + b) / 2
        if xs[m] < v { a = m + 1 } else { b = m }
    }
    return a
}

/// Indice de la mesure la plus proche de v (liste triée)
func plusProche(_ xs: [Double], _ v: Double) -> Int? {
    guard !xs.isEmpty else { return nil }
    let i = rang(xs, v)
    if i == 0 { return 0 }
    if i == xs.count { return i - 1 }
    return v - xs[i - 1] <= xs[i] - v ? i - 1 : i
}

/// Indices des mesures à tracer : toutes si elles tiennent, sinon le minimum et le maximum de chaque tranche (les pics
/// restent visibles). Une mesure de plus de chaque côté : la courbe continue jusqu'au bord.
func mesuresVisibles(_ xs: [Double], _ vs: [Double], _ vue: ClosedRange<Double>, tranches: Int) -> [Int] {
    guard !xs.isEmpty, vue.largeur > 0 else { return [] }
    let i0 = max(0, rang(xs, vue.lowerBound) - 1), i1 = min(xs.count - 1, rang(xs, vue.upperBound))
    guard i0 <= i1 else { return [] }
    if i1 - i0 + 1 <= tranches * 2 { return Array(i0...i1) }
    let pas = vue.largeur / Double(tranches)
    var l: [Int] = []
    var i = i0
    while i <= i1 {
        let t = (xs[i] / pas).rounded(.down)
        var lo = i, hi = i, j = i
        while j <= i1, (xs[j] / pas).rounded(.down) == t {
            if vs[j] < vs[lo] { lo = j }
            if vs[j] > vs[hi] { hi = j }
            j += 1
        }
        l.append(min(lo, hi))
        if lo != hi { l.append(max(lo, hi)) }
        i = j
    }
    return l
}

/// Minimum et maximum des mesures affichées
func extremes(_ xs: [Double], _ vs: [Double], _ vue: ClosedRange<Double>) -> (min: Double, max: Double)? {
    let i0 = max(0, rang(xs, vue.lowerBound) - 1), i1 = min(xs.count - 1, rang(xs, vue.upperBound))
    guard !xs.isEmpty, i0 <= i1 else { return nil }
    let s = vs[i0...i1]
    guard let a = s.min(), let b = s.max() else { return nil }
    return (a, b)
}

/// Regroupe des mesures marquées en périodes : deux mesures à moins de `trou` secondes sont dans la même
func periodes(_ xs: [Double], trou: Double, _ marquee: (Int) -> Bool) -> [ClosedRange<Double>] {
    var l: [ClosedRange<Double>] = []
    for i in xs.indices where marquee(i) {
        if let d = l.last, xs[i] - d.upperBound <= trou { l[l.count - 1] = d.lowerBound...xs[i] }
        else { l.append(xs[i]...xs[i]) }
    }
    return l
}

// MARK: - Textes et graduations en français
enum Fr {
    static let locale = Locale(identifier: "fr_FR")
    private static func texte(_ x: Double, _ f: Date.FormatStyle) -> String { Date(timeIntervalSince1970: x).formatted(f.locale(locale)) }
    private static let base = Date.FormatStyle.dateTime

    /// « jeu. 24 déc. à 04:12:33 »
    static func instant(_ x: Double, secondes: Bool = false) -> String {
        let f = base.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
        return texte(x, secondes ? f.second() : f)
    }
    static func heure(_ x: Double) -> String { texte(x, base.hour().minute()) }
    static func jour(_ x: Double) -> String { texte(x, base.day().month(.abbreviated)) }
    static func mois(_ x: Double) -> String { texte(x, base.month(.abbreviated).year(.twoDigits)) }

    /// Partie affichée : « jeu. 24 déc. · 04:00 → 10:00 », « 23 déc. 17:52 → 24 déc. 17:52 » ou « 25 nov. → 24 déc. »
    static func plage(_ r: ClosedRange<Double>) -> String {
        let a = r.lowerBound, b = r.upperBound, j = 86400.0
        if r.largeur > 300 * j { return "\(mois(a)) → \(mois(b))" }
        if r.largeur > 6 * j { return "\(jour(a)) → \(jour(b))" }
        if Calendar.current.isDate(Date(timeIntervalSince1970: a), inSameDayAs: Date(timeIntervalSince1970: b)) {
            return "\(texte(a, base.weekday(.abbreviated).day().month(.abbreviated))) · \(heure(a)) → \(heure(b))"
        }
        return "\(jour(a)) \(heure(a)) → \(jour(b)) \(heure(b))"
    }

    /// Durée entre deux repères : « 45 s », « 12 min », « 4 h 10 », « 3 j 4 h »
    static func duree(_ s: Double) -> String {
        let t = Int(abs(s).rounded())
        if t < 60 { return "\(t) s" }
        if t < 3600 { return "\(t / 60) min" }
        if t < 48 * 3600 { return "\(t / 3600) h \(String(format: "%02d", t % 3600 / 60))" }
        let h = t % 86400 / 3600
        return h == 0 ? "\(t / 86400) j" : "\(t / 86400) j \(h) h"
    }

    /// « 12,5 »
    static func nombre(_ v: Double, _ d: Int) -> String {
        String(format: "%.\(d)f", v == 0 ? 0 : v).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
    }

    /// Écart signé : « +0,12 » ou « −0,18 »
    static func signe(_ v: Double, _ d: Int) -> String {
        let t = String(format: "%.\(d)f", abs(v)).replacingOccurrences(of: ".", with: ",")
        let nul = !t.contains { "123456789".contains($0) }
        return (nul ? "" : v < 0 ? "−" : "+") + t
    }

    /// Graduations de temps : au plus 5, calées sur les heures rondes et les jours, jamais collées aux bords (texte coupé)
    static func graduations(_ r: ClosedRange<Double>) -> [Double] {
        guard r.largeur > 0 else { return [] }
        let m = 60.0, h = 3600.0, j = 86400.0
        let pas = [m, 2 * m, 5 * m, 10 * m, 15 * m, 30 * m, h, 2 * h, 3 * h, 6 * h, 12 * h,
                   j, 2 * j, 5 * j, 7 * j, 14 * j, 30 * j, 60 * j, 90 * j, 180 * j].first { r.largeur / $0 <= 5 } ?? 365 * j
        let marge = 0.05 * r.largeur, a = r.lowerBound + marge, b = r.upperBound - marge
        let cal = Calendar.current
        let jour0 = cal.startOfDay(for: Date(timeIntervalSince1970: r.lowerBound))
        var l: [Double] = []
        if pas < j {
            var t = jour0.timeIntervalSince1970
            t += ((a - t) / pas).rounded(.down) * pas
            while t <= b { if t >= a { l.append(t) }; t += pas }
        } else {
            // jours comptés depuis une date fixe : les graduations ne glissent pas quand on déplace la courbe
            let ref = cal.startOfDay(for: Date(timeIntervalSince1970: 0)), n = Int(pas / j)
            var k = (cal.dateComponents([.day], from: ref, to: jour0).day ?? 0) / n * n
            while let d = cal.date(byAdding: .day, value: k, to: ref), d.timeIntervalSince1970 <= b {
                if d.timeIntervalSince1970 >= a { l.append(d.timeIntervalSince1970) }
                k += n
            }
        }
        return l
    }

    /// Texte d'une graduation : l'heure, ou le jour à minuit et sur les longues périodes
    static func graduation(_ x: Double, largeur: Double) -> String {
        if largeur > 300 * 86400 { return mois(x) }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: x))
        return largeur > 5 * 86400 || (c.hour == 0 && c.minute == 0) ? jour(x) : heure(x)
    }
}

/// Graduations rondes d'un axe de nombres (au plus 5)
func graduationsNombre(_ r: ClosedRange<Double>) -> [Double] {
    guard r.largeur > 0 else { return [] }
    let pas = [1.0, 2, 5, 10, 20, 25, 50].first { r.largeur / $0 <= 5 } ?? 100
    let marge = 0.03 * r.largeur
    return stride(from: (r.lowerBound / pas).rounded(.up) * pas, through: r.upperBound, by: pas)
        .filter { $0 >= r.lowerBound + marge && $0 <= r.upperBound - marge }
}

/// Graduations rondes de l'axe vertical (pas de 1, 2, 2,5 ou 5), et leur nombre de décimales
func graduationsY(_ r: ClosedRange<Double>, intervalles: Int) -> (valeurs: [Double], decimales: Int) {
    guard r.largeur > 0, r.largeur.isFinite, intervalles > 0 else { return ([], 0) }
    let brut = r.largeur / Double(intervalles), e = log10(brut).rounded(.down), p = pow(10, e)
    let k = [1.0, 2, 2.5, 5].first { $0 * p >= brut * 0.999 } ?? 10
    let pas = k * p, rang = Int(e) + (k == 10 ? 1 : 0)
    let a = Int((r.lowerBound / pas - 1e-6).rounded(.up)), b = Int((r.upperBound / pas + 1e-6).rounded(.down))
    guard a <= b else { return ([], 0) }
    return ((a...b).map { Double($0) * pas }, max(0, k == 2.5 ? 1 - rang : -rang))
}

/// Pentes d'une courbe lissée qui ne dépasse jamais les mesures (Fritsch-Carlson)
func pentesMonotones(_ x: [Double], _ y: [Double]) -> [Double] {
    let n = x.count
    guard n > 1 else { return Array(repeating: 0, count: n) }
    var h: [Double] = [], d: [Double] = []           // largeur et pente de chaque intervalle
    for i in 1..<n {
        let l: Double = x[i] - x[i - 1], e: Double = y[i] - y[i - 1]
        h.append(l)
        d.append(l > 0 ? e / l : 0)
    }
    var m = [Double](repeating: 0, count: n)
    m[0] = d[0]; m[n - 1] = d[n - 2]
    for i in 1..<(n - 1) where d[i - 1] * d[i] > 0 {
        let a: Double = 2 * h[i] + h[i - 1], b: Double = h[i] + 2 * h[i - 1]
        let q: Double = a / d[i - 1] + b / d[i]
        m[i] = (a + b) / q
    }
    return m
}

/// Axe horizontal : dates (secondes UNIX) ou niveau de charge en %
enum Axe {
    case temps, pourcent
    func graduations(_ r: ClosedRange<Double>) -> [Double] { self == .temps ? Fr.graduations(r) : graduationsNombre(r) }
    func graduation(_ x: Double, largeur: Double) -> String { self == .temps ? Fr.graduation(x, largeur: largeur) : "\(Int(x.rounded())) %" }
    /// Période affichée ; la marge à droite des derniers points n'annonce pas une date à venir
    func plage(_ r: ClosedRange<Double>, maintenant: Double = Date().timeIntervalSince1970) -> String {
        guard self == .temps else { return "\(Int(r.lowerBound.rounded())) → \(Int(r.upperBound.rounded())) %" }
        return Fr.plage(r.lowerBound...max(r.lowerBound, min(r.upperBound, maintenant)))
    }
}
