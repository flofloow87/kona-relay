import Charts
import SwiftUI

private struct V12Point: Decodable { var d: String; var v: Double }
private struct V12Prev: Decodable { var pente_v_mois: Double; var jours: Int?; var date: String?; var nuits: Int }
private struct V12File: Decodable { var v: Double?; var moy30: Double?; var hist: [V12Point]; var prevision: V12Prev? }
/// Toutes les mesures 12 V (fichier v12_serie.json de Node-RED, 30 jours) : en direct + relevés gardés hors ligne par l'ESP32
/// pts : [secondes UNIX, volts, drapeaux] (1 = relevé hors ligne, 2 = en route, 4 = en charge) ; ep : recharges auto du 12 V [début, fin]
private struct V12Serie: Decodable { var maj: String?; var pts: [[Double]]; var ep: [[Double]]? }

/// Courbe d'une période, prête à tracer : minimum et maximum de chaque tranche (les pics restent visibles), tronçons coupés aux trous
private struct V12Courbe {
    struct P: Identifiable { let id: Int; let d: Date; let v: Double; let horsLigne: Bool; let seg: String }
    var pts: [P] = []
    var ep: [(a: Date, b: Date)] = []
    var debut: Date, fin: Date
    var mesures = 0, horsLigne = 0
    var dern: (d: Date, v: Double)?
    var yMin = 11.8, yMax = 13.2

    init(_ s: V12Serie, jours: Int) {
        fin = Date()
        debut = fin.addingTimeInterval(-Double(jours) * 86400)
        let t0 = debut.timeIntervalSince1970, t1 = fin.timeIntervalSince1970
        let hl: ([Double]) -> Bool = { $0.count > 2 && (Int($0[2]) & 1) == 1 }
        let brut = s.pts.filter { $0.count >= 2 && $0[0] >= t0 }.sorted { $0[0] < $1[0] }
        mesures = brut.count
        horsLigne = brut.filter(hl).count
        if let l = brut.last { dern = (Date(timeIntervalSince1970: l[0]), l[1]) }
        ep = (s.ep ?? []).filter { $0.count >= 2 && $0[1] >= t0 }
            .map { (a: Date(timeIntervalSince1970: max($0[0], t0)), b: Date(timeIntervalSince1970: $0[1])) }
        let pas = max(60, (t1 - t0) / 240), trou = max(6 * 3600, 3 * pas)
        var i = 0, seg = 0
        var prec: Double?
        while i < brut.count {
            let b = Int((brut[i][0] - t0) / pas)
            var j = i, lo = i, hi = i
            while j < brut.count, Int((brut[j][0] - t0) / pas) == b {
                if brut[j][1] < brut[lo][1] { lo = j }
                if brut[j][1] > brut[hi][1] { hi = j }
                j += 1
            }
            for k in (lo == hi ? [lo] : [min(lo, hi), max(lo, hi)]) {
                let x = brut[k]
                if let p = prec, x[0] - p > trou { seg += 1 }
                prec = x[0]
                pts.append(P(id: pts.count, d: Date(timeIntervalSince1970: x[0]), v: x[1], horsLigne: hl(x), seg: "t\(seg)"))
            }
            i = j
        }
        if let lo = pts.map(\.v).min(), let hi = pts.map(\.v).max() {
            yMin = min(11.8, ((lo - 0.05) * 10).rounded(.down) / 10)
            yMax = max(13.2, ((hi + 0.05) * 10).rounded(.up) / 10)
        }
    }
}

struct Batterie12View: View {
    @EnvironmentObject var r: BLERelay
    @State private var f: V12File?
    @State private var err: String?
    @State private var serie: V12Serie?
    @State private var courbe: V12Courbe?
    @State private var serieLue = false
    @AppStorage("v12Jours") private var jours = 3

    private static let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "Europe/Paris"); return f }()

    var body: some View {
        List { Group {
            Section {
                if let f, !f.hist.isEmpty {
                    let pts: [(d: Date, v: Double)] = f.hist.compactMap { p in Self.jour.date(from: p.d).map { (d: $0, v: p.v) } }
                    Chart {
                        ForEach(pts.indices, id: \.self) { i in
                            LineMark(x: .value("Nuit", pts[i].d, unit: .day), y: .value("Tension", pts[i].v))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(Color.kTeal)
                            PointMark(x: .value("Nuit", pts[i].d, unit: .day), y: .value("Tension", pts[i].v))
                                .foregroundStyle(pts[i].v < 12.4 ? Color.kRed : Color.kTeal)
                        }
                        RuleMark(y: .value("Seuil", 12.4))
                            .foregroundStyle(Color.kRed.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    .chartYScale(domain: 11.8...13.2)
                    .frame(height: 220)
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
                if let c = courbe, !c.pts.isEmpty {
                    toutesMesures(c)
                    LabeledContent("Mesures", value: "\(c.mesures)")
                    LabeledContent("Relevés hors ligne", value: "\(c.horsLigne)")
                    LabeledContent("Recharges auto du 12 V", value: "\(c.ep.count)")
                    if let d = c.dern {
                        LabeledContent("Dernière mesure", value: "\(fr(d.v, 2)) V · \(d.d.formatted(.dateTime.day().month().hour().minute()))")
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
                Text("En direct, et relevés gardés par l'ESP32 hors du WiFi maison (points bleus), remontés à la connexion suivante : Bluetooth avec l'app, WiFi maison ou partage de connexion. Bandes dorées : recharges automatiques du 12 V par la voiture. Au-dessus de 13,2 V, la voiture est réveillée (roulage, charge ou recharge du 12 V).")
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

    private func toutesMesures(_ c: V12Courbe) -> some View {
        Chart {
            ForEach(c.ep.indices, id: \.self) { i in
                RectangleMark(xStart: .value("Début", c.ep[i].a), xEnd: .value("Fin", c.ep[i].b))
                    .foregroundStyle(Color.kGold.opacity(0.25))
            }
            ForEach(c.pts) { p in
                LineMark(x: .value("Heure", p.d), y: .value("Tension", p.v), series: .value("Tronçon", p.seg))
                    .foregroundStyle(Color.kTeal)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(c.pts.filter(\.horsLigne)) { p in
                PointMark(x: .value("Heure", p.d), y: .value("Tension", p.v))
                    .symbolSize(12)
                    .foregroundStyle(Color.kBlue)
            }
            RuleMark(y: .value("Seuil", 12.4))
                .foregroundStyle(Color.kRed.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .chartXScale(domain: c.debut...c.fin)
        .chartYScale(domain: c.yMin...c.yMax)
        .frame(height: 240)
    }

    private func calcul() {
        courbe = serie.map { V12Courbe($0, jours: jours) }
    }

    private func load() async {
        guard let base = r.haFolder(), let u = URL(string: base + "v12.json?t=\(Int(Date().timeIntervalSince1970))") else {
            err = "Renseigne le dossier de l'app sur Home Assistant dans Réglages"; serieLue = true; return
        }
        do {
            let (d, _) = try await URLSession.shared.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData))
            f = try JSONDecoder().decode(V12File.self, from: d); err = nil
        } catch {
            err = "Lecture impossible : \(error.localizedDescription)"
        }
        serie = await r.haJSON("v12_serie.json")
        serieLue = true
        calcul()
    }
}
