import Charts
import SwiftUI

private struct V12Point: Decodable { var d: String; var v: Double }
private struct V12Prev: Decodable { var pente_v_mois: Double; var jours: Int?; var date: String?; var nuits: Int }
private struct V12File: Decodable { var v: Double?; var moy30: Double?; var hist: [V12Point]; var prevision: V12Prev? }
/// Toutes les mesures 12 V (fichier v12_serie.json de Node-RED, 30 jours) : en direct + relevés gardés hors ligne par l'ESP32
/// pts : [secondes UNIX, volts, drapeaux] (1 = relevé hors ligne, 2 = en route, 4 = en charge) ; ep : recharges auto du 12 V [début, fin]
private struct V12Serie: Decodable { var maj: String?; var pts: [[Double]]; var ep: [[Double]]? }

/// Mesures d'une période, prêtes à tracer et à lire au curseur
private struct V12Donnees {
    enum Etat { case route, charge, auto
        var nom: String { switch self { case .route: "Roulage"; case .charge: "Charge"; case .auto: "Recharge auto du 12 V" } }
        var couleur: Color { switch self { case .route: .kViolet; case .charge: .kTeal; case .auto: .kGold } }
    }
    struct Bande: Identifiable { let id: String; let r: ClosedRange<Double>; let etat: Etat }
    let domaine: ClosedRange<Double>
    private(set) var xs: [Double] = [], vs: [Double] = []
    private(set) var troncon: [Int] = []             // coupé quand il manque plus de 6 h de mesures
    private(set) var bandes: [Bande] = []
    private(set) var hl: [Bool] = []                 // relevé gardé hors ligne par l'ESP32
    var horsLigne: Int { hl.filter { $0 }.count }
    var auto: Int { bandes.filter { $0.etat == .auto }.count }

    init(_ s: V12Serie, jours: Int) {
        let fin = Date().timeIntervalSince1970, debut = fin - Double(jours) * 86400
        domaine = debut...fin
        let brut = s.pts.filter { $0.count >= 2 && $0[0] >= debut && $0[0] <= fin }.sorted { $0[0] < $1[0] }
        xs = brut.map { $0[0] }; vs = brut.map { $0[1] }
        let drapeaux = brut.map { $0.count > 2 ? Int($0[2]) : 0 }
        hl = drapeaux.map { $0 & 1 != 0 }
        var n = 0
        for i in xs.indices { if i > 0 && xs[i] - xs[i - 1] > 6 * 3600 { n += 1 }; troncon.append(n) }
        let marque = { (e: Etat, l: [ClosedRange<Double>]) in l.map { Bande(id: "\(e)\($0.lowerBound)", r: $0, etat: e) } }
        bandes = marque(.route, periodes(xs, trou: 900) { drapeaux[$0] & 2 != 0 })
            + marque(.charge, periodes(xs, trou: 1800) { drapeaux[$0] & 4 != 0 })
            + marque(.auto, (s.ep ?? []).filter { $0.count >= 2 && $0[1] >= debut && $0[1] >= $0[0] }.map { max($0[0], debut)...$0[1] })
    }

    /// Échelle calée sur les mesures affichées ; vue entière : au moins 11,8 à 13,2 V
    func echelle(_ r: ClosedRange<Double>) -> ClosedRange<Double> {
        guard let (lo, hi) = extremes(xs, vs, r) else { return 11.8...13.2 }
        if r.largeur >= domaine.largeur * 0.999 { return min(11.8, ((lo - 0.05) * 10).rounded(.down) / 10)...max(13.2, ((hi + 0.05) * 10).rounded(.up) / 10) }
        let marge = max(0.03, (hi - lo) * 0.08, (0.2 - (hi - lo)) / 2)
        return (lo - marge)...(hi + marge)
    }

    func lire(_ x: Double) -> Lecture? {
        plusProche(xs, x).map { i in
            let e = bandes.last { $0.r.contains(xs[i]) }?.etat
            let d = [e?.nom, hl[i] ? "relevé hors ligne" : nil, e == nil && vs[i] > 13.2 ? "voiture réveillée" : nil].compactMap { $0 }
            return Lecture(x: xs[i], y: vs[i], valeur: "\(fr(vs[i], 2)) V", titre: Fr.instant(xs[i], secondes: true),
                           detail: d.joined(separator: " · "), couleur: hl[i] ? .kBlue : .kTeal)
        }
    }

    var legende: [Legende] {
        [Etat.auto, .route, .charge].filter { e in bandes.contains { $0.etat == e } }.map { Legende(nom: $0.nom, couleur: $0.couleur, genre: .bande) }
            + (horsLigne > 0 ? [Legende(nom: "Relevé hors ligne", couleur: .kBlue, genre: .point)] : [])
    }
}

/// Écart de tension entre deux mesures
private func ecartVolts(_ a: Lecture, _ b: Lecture) -> String { "\(Fr.signe((b.y ?? 0) - (a.y ?? 0), 2)) V en \(Fr.duree(b.x - a.x))" }

struct Batterie12View: View {
    @EnvironmentObject var r: BLERelay
    @State private var f: V12File?
    @State private var recu: Date?                   // date de la copie affichée quand Home Assistant ne répond pas
    @State private var err: String?
    @State private var serie: V12Serie?
    @State private var courbe: V12Donnees?
    @State private var serieLue = false
    @AppStorage("v12Jours") private var jours = 3

    private static let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "Europe/Paris"); return f }()

    var body: some View {
        List { Group {
            if let recu { SansReseau(date: recu) }
            Section {
                if let f, !f.hist.isEmpty {
                    nuits(f.hist)
                } else if let err {
                    Text(err).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } header: {
                Text("Tension de repos, chaque nuit")
            } footer: {
                Text("Mesurée par l'ESP32, voiture endormie au garage. Une batterie en bonne santé reste à 12,5 V ou plus ; sous 12,4 V plusieurs nuits de suite, fais-la tester.")
            }
            Section {
                Picker("Période", selection: $jours) {
                    Text("24 h").tag(1); Text("3 jours").tag(3); Text("10 jours").tag(10); Text("30 jours").tag(30)
                }
                .pickerStyle(.segmented)
                if let c = courbe, !c.xs.isEmpty {
                    toutesMesures(c).id(jours)       // autre période : zoom et curseur remis à zéro
                    LabeledContent("Mesures", value: "\(c.xs.count)")
                    LabeledContent("Relevés hors ligne", value: "\(c.horsLigne)")
                    LabeledContent("Recharges auto du 12 V", value: "\(c.auto)")
                    if let x = c.xs.last, let v = c.vs.last {
                        LabeledContent("Dernière mesure", value: "\(fr(v, 2)) V · \(Fr.jour(x)) \(Fr.heure(x))")
                    }
                } else if serie != nil {
                    Text("Aucune mesure sur cette période.").foregroundStyle(.secondary)
                } else if serieLue {
                    Text("Pas encore de mesures : le fichier arrive avec la prochaine mesure reçue par Home Assistant.").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } header: {
                Text("Toutes les mesures")
            } footer: {
                Text("En direct, et relevés gardés par l'ESP32 hors du WiFi maison (points bleus), remontés à la connexion suivante : Bluetooth avec l'app, WiFi maison ou partage de connexion. Au-dessus de 13,2 V, la voiture est réveillée : roulage, charge ou recharge automatique du 12 V (bandes de couleur). Vue entière : seuls les minimums et maximums sont tracés ; zoome pour voir toutes les mesures.")
            }
            if let f {
                Section {
                    if let p = f.prevision {
                        LabeledContent("Tendance", value: "\(p.pente_v_mois > 0 ? "+" : "")\(fr(p.pente_v_mois, 2)) V/mois")
                        if let j = p.jours, let d = p.date.flatMap({ Self.jour.date(from: $0) }) {
                            LabeledContent("Sous 12,3 V", value: j == 0 ? "déjà atteint" : d.formatted(date: .long, time: .omitted))
                                .foregroundStyle(j <= 60 ? Color.kRed : .primary)
                        } else {
                            LabeledContent("Sous 12,3 V", value: "pas en vue")
                        }
                    } else {
                        Text("Prévision disponible après 7 nuits de mesure.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Prévision de remplacement")
                } footer: {
                    Text("Tendance calculée sur les dernières nuits. Le froid fait baisser la tension de repos : en hiver, la prévision est pessimiste.")
                }
                Section {
                    LabeledContent("Dernière nuit", value: f.v.map { "\(fr($0, 2)) V" } ?? "—")
                    LabeledContent("Moyenne", value: f.moy30.map { "\(fr($0, 2)) V" } ?? "—")
                    LabeledContent("Nuits mesurées", value: "\(f.hist.count)")
                    if let v = r.data?.v12d { LabeledContent("Dernière mesure directe", value: "\(fr(v, 2)) V") }
                }
            }
        }.konaRows() }
        .navigationTitle("Batterie 12 V")
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: jours) { _, _ in calcul() }
    }

    private func nuits(_ h: [V12Point]) -> some View {
        // mesure de 03:00 ; jamais recalée en zoomant : la hauteur se compare d'une nuit à l'autre
        let s = Serie(h.compactMap { p in Self.jour.date(from: p.d).map { (x: $0.timeIntervalSince1970 + 3 * 3600, v: p.v) } })
        let a = (s.xs.first ?? 0) - 43200, b = (s.xs.last ?? 0) + 43200
        let y = min(11.8, (s.vs.min() ?? 12) - 0.1)...max(13.2, (s.vs.max() ?? 13) + 0.1)
        return Graphique<Date, _>("Tension de repos", unite: "V", domaine: Date(nombre: a)...Date(nombre: b), mini: 5 * 86400,
                                  echelle: { _ in y },
                                  lire: { x in
                                      plusProche(s.xs, x).map { i in
                                          Lecture(x: s.xs[i], y: s.vs[i], valeur: "\(fr(s.vs[i], 2)) V", titre: "Nuit du \(Fr.jour(s.xs[i]))",
                                                  detail: s.vs[i] < 12.4 ? "sous le seuil de 12,4 V" : "", couleur: s.vs[i] < 12.4 ? .kRed : .kTeal)
                                      }
                                  },
                                  ecart: ecartVolts) { _ in
            ForEach(s.xs.indices, id: \.self) { i in
                LineMark(x: .value("Nuit", Date(nombre: s.xs[i])), y: .value("Tension", s.vs[i]))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.kTeal)
                PointMark(x: .value("Nuit", Date(nombre: s.xs[i])), y: .value("Tension", s.vs[i]))
                    .foregroundStyle(s.vs[i] < 12.4 ? Color.kRed : Color.kTeal)
            }
            seuil
        }
    }

    @ChartContentBuilder private var seuil: some ChartContent {
        RuleMark(y: .value("Seuil", 12.4))
            .foregroundStyle(Color.kRed.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }

    private func toutesMesures(_ c: V12Donnees) -> some View {
        Graphique<Date, _>("Batterie 12 V", unite: "V", domaine: Date(nombre: c.domaine.lowerBound)...Date(nombre: c.domaine.upperBound), mini: 600,
                           hauteur: 240, legende: c.legende, echelle: c.echelle, lire: c.lire, ecart: ecartVolts) { vue in
            let l = mesuresVisibles(c.xs, c.vs, vue, tranches: 240)
            ForEach(c.bandes.filter { $0.r.overlaps(vue) }) { b in
                RectangleMark(xStart: .value("Début", Date(nombre: b.r.lowerBound)), xEnd: .value("Fin", Date(nombre: b.r.upperBound)))
                    .foregroundStyle(b.etat.couleur.opacity(0.28))
            }
            ForEach(l, id: \.self) { i in
                LineMark(x: .value("Heure", Date(nombre: c.xs[i])), y: .value("Tension", c.vs[i]), series: .value("Tronçon", c.troncon[i]))
                    .foregroundStyle(Color.kTeal)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(l.filter { c.hl[$0] }, id: \.self) { i in
                PointMark(x: .value("Heure", Date(nombre: c.xs[i])), y: .value("Tension", c.vs[i]))
                    .symbolSize(12)
                    .foregroundStyle(Color.kBlue)
            }
            seuil
        }
    }

    private func calcul() {
        courbe = serie.map { V12Donnees($0, jours: jours) }
    }

    private func load() async {
        // copie gardée tout de suite, puis la version à jour
        if f == nil, let c: FichierHA<V12File> = r.haCopie("v12.json") { f = c.v }
        if serie == nil, let c: FichierHA<V12Serie> = r.haCopie("v12_serie.json") { serie = c.v; calcul() }
        let a: FichierHA<V12File>? = await r.haGraphique("v12.json")
        let b: FichierHA<V12Serie>? = await r.haGraphique("v12_serie.json")
        if let a { f = a.v }
        if let b { serie = b.v }
        recu = a?.recu ?? b?.recu
        err = f == nil ? r.haAbsent : nil
        serieLue = true
        calcul()
    }
}
