import Charts
import CoreLocation
import MapKit
import SwiftUI

private func euros(_ v: Double?) -> String { String(format: "%.2f €", v ?? 0).replacingOccurrences(of: ".", with: ",") }

// MARK: - Météo du jour → conso et autonomie attendues
struct ConsoTemp: Decodable { struct B: Decodable { var km: Double; var kwh: Double }; var tranches: [String: B] }

@MainActor
final class Meteo: ObservableObject {
    static let shared = Meteo()
    @Published var temp: Double?
    @Published var consoJour: Double?
    private var last = Date.distantPast

    private struct OM: Decodable { struct H: Decodable { var time: [String]; var temperature_2m: [Double?] }; var hourly: H }

    func refresh(force: Bool = false) async {
        guard force || Date().timeIntervalSince(last) > 3 * 3600 else { return }
        let l = BLERelay.shared.lastLocation ?? Store.shared.parking.map { CLLocation(latitude: $0.lat, longitude: $0.lon) }
        guard let c = l?.coordinate,
              let u = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(c.latitude)&longitude=\(c.longitude)&hourly=temperature_2m&forecast_days=1&timezone=Europe%2FParis"),
              let res = try? await URLSession.shared.data(from: u),
              let r = try? JSONDecoder().decode(OM.self, from: res.0) else { return }
        var vals: [Double] = []
        for (i, t) in r.hourly.time.enumerated() where i < r.hourly.temperature_2m.count {
            let h = Int(t.suffix(5).prefix(2)) ?? 0
            if h >= 7 && h <= 20, let v = r.hourly.temperature_2m[i] { vals.append(v) }
        }
        guard !vals.isEmpty else { return }
        last = Date()
        let T = vals.reduce(0, +) / Double(vals.count)
        temp = T
        consoJour = await consoPour(T)
    }

    /// Conso attendue à la température T : tes propres tranches de température (Home Assistant), sinon un modèle simple
    private func consoPour(_ T: Double) async -> Double {
        if let f: ConsoTemp = await BLERelay.shared.haJSON("conso_temp.json") {
            let pts = f.tranches.compactMap { (k, v) -> (t: Double, c: Double)? in
                guard let lo = Double(k), v.km >= 50 else { return nil }
                return (lo + 2.5, v.kwh / v.km * 100)
            }.sorted { $0.t < $1.t }
            if let a = pts.first, T <= a.t { return a.c }
            if let z = pts.last, T >= z.t { return z.c }
            for i in 1..<max(pts.count, 1) where pts.count >= 2 {
                let a = pts[i - 1], b = pts[i]
                if T >= a.t && T <= b.t { return a.c + (b.c - a.c) * (T - a.t) / (b.t - a.t) }
            }
        }
        return Store.shared.conso * (1 + 0.015 * max(0, 15 - T))
    }

    func range(_ soc: Double?) -> Int? {
        guard let s = soc, let c = consoJour, c > 0 else { return nil }
        return Int(s / 100 * 64 / c * 100)
    }
}

// MARK: - Bilans mensuels (rapports.json)
struct Bilan: Decodable {
    struct R: Decodable { var n: Int; var kwh: Double; var cout: Double }
    var mois: String
    var km: Double
    var trajets: Int
    var conso_kwh_100km: Double?
    var recharges_maison: R
    var recharges_borne: R
    var cout_electricite: Double
    var cout_thermique: Double
    var economie: Double
}

struct BilansView: View {
    @EnvironmentObject var r: BLERelay
    @State private var bilans: [Bilan] = []
    @State private var charge = true
    @State private var recu: Date?
    @State private var choix: String?                // mois touché

    var body: some View {
        List { Group {
            if let recu { SansReseau(date: recu) }
            if bilans.isEmpty {
                Text(charge ? "Chargement…" : "Aucun bilan pour l'instant : le premier arrive le 1er du mois.").foregroundStyle(.secondary)
            } else {
                Section("Coût par mois") {
                    Chart {
                        ForEach(bilans, id: \.mois) { b in
                            BarMark(x: .value("Mois", b.mois), y: .value("€", b.cout_electricite))
                                .foregroundStyle(by: .value("Type", "Électricité")).position(by: .value("Type", "Électricité"))
                                .opacity(choix == nil || choix == b.mois ? 1 : 0.35)
                            BarMark(x: .value("Mois", b.mois), y: .value("€", b.cout_thermique))
                                .foregroundStyle(by: .value("Type", "Thermique")).position(by: .value("Type", "Thermique"))
                                .opacity(choix == nil || choix == b.mois ? 1 : 0.35)
                        }
                    }
                    .chartForegroundStyleScale(["Électricité": Color.kTeal, "Thermique": Color.kRed.opacity(0.7)])
                    .chartXAxis {
                        AxisMarks { v in
                            AxisValueLabel { if let m = v.as(String.self) { Text(court(m)) } }
                        }
                    }
                    .chartYAxisLabel("€")
                    .toucherBarre($choix)
                    .frame(height: 200)
                    if let b = bilans.first(where: { $0.mois == choix }) {
                        LabeledContent(long(b.mois), value: "\(euros(b.cout_electricite)) contre \(euros(b.cout_thermique))")
                    } else {
                        Text("Touche un mois pour lire ses montants.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ForEach(bilans.reversed(), id: \.mois) { b in
                    Section(long(b.mois)) {
                        LabeledContent("Distance", value: "\(Int(b.km)) km · \(b.trajets) trajets")
                        if let c = b.conso_kwh_100km { LabeledContent("Consommation", value: "\(fr(c)) kWh/100 km") }
                        LabeledContent("Recharges maison", value: "\(b.recharges_maison.n) · \(fr(b.recharges_maison.kwh, 0)) kWh · \(euros(b.recharges_maison.cout))")
                        LabeledContent("Recharges borne", value: "\(b.recharges_borne.n) · \(fr(b.recharges_borne.kwh, 0)) kWh · \(euros(b.recharges_borne.cout))")
                        LabeledContent("Électricité / thermique", value: "\(euros(b.cout_electricite)) / \(euros(b.cout_thermique))")
                        LabeledContent(b.economie >= 0 ? "Économie" : "Surcoût", value: euros(abs(b.economie)))
                            .foregroundStyle(b.economie >= 0 ? Color.kTeal : Color.kRed)
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Bilans mensuels")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if bilans.isEmpty, let c: FichierHA<[String: Bilan]> = r.haCopie("rapports.json") { bilans = c.v.values.sorted { $0.mois < $1.mois } }
        let d: FichierHA<[String: Bilan]>? = await r.haGraphique("rapports.json")
        bilans = (d?.v ?? [:]).values.sorted { $0.mois < $1.mois }
        recu = d?.recu
        charge = false
    }
    private static let mois: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; return f }()
    private func date(_ m: String) -> Date? { Self.mois.date(from: m) }
    private func court(_ m: String) -> String { date(m)?.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR"))) ?? m }
    private func long(_ m: String) -> String { date(m)?.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "fr_FR"))).capitalized ?? m }
}

// MARK: - Santé de la batterie haute tension (soh.json)
private struct SOHFile: Decodable { struct P: Decodable { var d: String; var soh: Double; var km: Double? }; var hist: [P] }

struct SOHView: View {
    @EnvironmentObject var r: BLERelay
    @State private var f: SOHFile?
    @State private var err: String?
    @State private var recu: Date?
    private static let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    var body: some View {
        List { Group {
            if let recu { SansReseau(date: recu) }
            Section {
                if let f, !f.hist.isEmpty {
                    courbe(f.hist)
                } else {
                    Text(err ?? "Chargement…").foregroundStyle(.secondary)
                }
            } header: {
                Text("État de santé (SOH), un point par mois")
            } footer: {
                Text("Mesuré par le BMS. Une batterie de Kona perd en général quelques points sur les premiers 100 000 km.")
            }
            if let f, let a = f.hist.first, let z = f.hist.last {
                Section {
                    LabeledContent("Actuel", value: "\(fr(z.soh)) %")
                    LabeledContent("Capacité estimée", value: "\(fr(64 * z.soh / 100)) kWh")
                    if let ka = a.km, let kz = z.km, kz - ka >= 2000 {
                        LabeledContent("Évolution", value: "\(fr((z.soh - a.soh) / (kz - ka) * 10000, 2)) pt / 10 000 km")
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Batterie haute tension")
        .task { await load() }
        .refreshable { await load() }
    }

    private func courbe(_ h: [SOHFile.P]) -> some View {
        let mesures = h.compactMap { p in Self.jour.date(from: p.d).map { (x: $0.timeIntervalSince1970, v: p.soh, km: p.km) } }.sorted { $0.x < $1.x }
        let s = Serie(mesures.map { (x: $0.x, v: $0.v) })
        // un mois au moins, avec une marge de chaque côté pour les premiers points
        let a = s.xs.first ?? 0, b = max(s.xs.last ?? 0, a + 30 * 86400), marge = (b - a) * 0.06
        let y = max(70, (s.vs.min() ?? 90) - 3)...100
        return Graphique<Date, _>("État de santé", unite: "%", domaine: Date(nombre: a - marge)...Date(nombre: b + marge), mini: 30 * 86400,
                                  echelle: { _ in y },
                                  lire: { x in
                                      plusProche(s.xs, x).map { i in
                                          Lecture(x: s.xs[i], y: s.vs[i], valeur: "\(fr(s.vs[i])) %",
                                                  titre: Date(nombre: s.xs[i]).formatted(.dateTime.day().month(.wide).year().locale(Fr.locale)),
                                                  detail: mesures[i].km.map { "à \(Int($0).formatted(.number.locale(Fr.locale))) km" } ?? "")
                                      }
                                  },
                                  ecart: { a, b in "\(Fr.signe((b.y ?? 0) - (a.y ?? 0), 1)) point en \(Fr.duree(b.x - a.x))" }) { _ in
            ForEach(s.xs.indices, id: \.self) { i in
                LineMark(x: .value("Mois", Date(nombre: s.xs[i])), y: .value("SOH", s.vs[i])).foregroundStyle(Color.kTeal)
                PointMark(x: .value("Mois", Date(nombre: s.xs[i])), y: .value("SOH", s.vs[i])).foregroundStyle(Color.kTeal)
            }
        }
    }

    private func load() async {
        if f == nil, let c: FichierHA<SOHFile> = r.haCopie("soh.json") { f = c.v }
        let d: FichierHA<SOHFile>? = await r.haGraphique("soh.json")
        if let d { f = d.v }
        recu = d?.recu
        err = f == nil ? r.haAbsent : nil
    }
}

// MARK: - Trajets répétés (même départ et même arrivée)
struct RecurringView: View {
    @EnvironmentObject var st: Store
    @AppStorage("prixMaison") private var prix = 0.21
    @State private var noms: [Int: String] = [:]

    struct Groupe { var s: CLLocation; var e: CLLocation; var trips: [Trip] }

    private var groupes: [Groupe] {
        var g: [Groupe] = []
        for t in st.trips {
            guard let a = t.pts.first, let b = t.pts.last, (t.km ?? 0) >= 1, t.conso != nil else { continue }
            let s = CLLocation(latitude: a.lat, longitude: a.lon), e = CLLocation(latitude: b.lat, longitude: b.lon)
            if let i = g.firstIndex(where: { $0.s.distance(from: s) < 500 && $0.e.distance(from: e) < 500 }) { g[i].trips.append(t) }
            else { g.append(Groupe(s: s, e: e, trips: [t])) }
        }
        return g.filter { $0.trips.count >= 2 }.sorted { $0.trips.count > $1.trips.count }
    }

    var body: some View {
        let gs = groupes
        List { Group {
            if gs.isEmpty {
                Text("Pas encore de trajet répété : il faut au moins deux trajets avec le même départ et la même arrivée (à 500 m près).").foregroundStyle(.secondary)
            }
            ForEach(gs.indices, id: \.self) { i in
                let g = gs[i]
                let cs = g.trips.compactMap(\.conso)
                let best = g.trips.min { ($0.conso ?? 99) < ($1.conso ?? 99) }
                Section(noms[i] ?? "Trajet \(i + 1)") {
                    LabeledContent("Trajets", value: "\(g.trips.count) · \(fr(g.trips.compactMap(\.km).reduce(0, +) / Double(g.trips.count), 0)) km")
                    LabeledContent("Conso moyenne", value: "\(fr(cs.reduce(0, +) / Double(cs.count))) kWh/100")
                    LabeledContent("Meilleure / pire", value: "\(fr(cs.min())) / \(fr(cs.max())) kWh/100")
                    LabeledContent("Durée moyenne", value: "\(g.trips.map(\.minutes).reduce(0, +) / g.trips.count) min")
                    if let b = best {
                        NavigationLink { TripDetail(t: b, prix: prix).konaPage() } label: {
                            Label("Meilleur : \(b.start.formatted(date: .abbreviated, time: .shortened))", systemImage: "trophy.fill").foregroundStyle(Color.kGold)
                        }
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Trajets répétés")
        .task {
            for (i, g) in gs.enumerated() where noms[i] == nil && i < 12 {
                let a = try? await CLGeocoder().reverseGeocodeLocation(g.s).first
                let b = try? await CLGeocoder().reverseGeocodeLocation(g.e).first
                noms[i] = "\(a?.locality ?? a?.name ?? "?") → \(b?.locality ?? b?.name ?? "?")"
            }
        }
    }
}

// MARK: - Calendrier mensuel
struct CalendarView: View {
    @EnvironmentObject var st: Store
    @AppStorage("prixMaison") private var prix = 0.21
    @State private var mois = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
    @State private var choix: Date?

    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; c.locale = Locale(identifier: "fr_FR"); return c }

    var body: some View {
        let jours = cal.range(of: .day, in: .month, for: mois)?.count ?? 30
        let decal = (cal.component(.weekday, from: mois) + 5) % 7
        let tripsMois = st.trips.filter { cal.isDate($0.start, equalTo: mois, toGranularity: .month) }
        let kmJour: [Int: Double] = Dictionary(grouping: tripsMois) { cal.component(.day, from: $0.start) }.mapValues { $0.compactMap(\.km).reduce(0, +) }
        let maxKm = max(kmJour.values.max() ?? 1, 1)
        List { Group {
            Section {
                HStack {
                    Button { mois = cal.date(byAdding: .month, value: -1, to: mois)!; choix = nil } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(mois.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "fr_FR"))).capitalized).font(.headline)
                    Spacer()
                    Button { mois = cal.date(byAdding: .month, value: 1, to: mois)!; choix = nil } label: { Image(systemName: "chevron.right") }
                }
                .buttonStyle(.borderless)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(["L", "M", "M", "J", "V", "S", "D"].indices, id: \.self) { i in
                        Text(["L", "M", "M", "J", "V", "S", "D"][i]).font(.caption2).foregroundStyle(.secondary)
                    }
                    ForEach(0..<(decal + jours), id: \.self) { i in
                        if i < decal { Color.clear.frame(height: 44) } else {
                            let j = i - decal + 1
                            let km = kmJour[j] ?? 0
                            let d = cal.date(byAdding: .day, value: j - 1, to: mois)!
                            Button { choix = d } label: {
                                VStack(spacing: 1) {
                                    Text("\(j)").font(.caption.weight(.semibold))
                                    Text(km > 0 ? "\(Int(km))" : " ").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.kTeal)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.kTeal.opacity(km > 0 ? 0.12 + 0.5 * km / maxKm : 0.03), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(choix.map { cal.isDate($0, inSameDayAs: d) } == true ? Color.kTeal : .clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } footer: {
                Text("Kilomètres parcourus chaque jour (trajets enregistrés par l'app).")
            }
            Section("Total du mois") {
                let km = tripsMois.compactMap(\.km).reduce(0, +), kwh = tripsMois.map(\.kwh).reduce(0, +)
                LabeledContent("Distance", value: "\(Int(km)) km · \(tripsMois.count) trajets")
                LabeledContent("Énergie", value: "\(fr(kwh, 0)) kWh · \(euros(kwh * prix))")
            }
            if let c = choix {
                let ts = tripsMois.filter { cal.isDate($0.start, inSameDayAs: c) }
                Section(c.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR"))).capitalized) {
                    if ts.isEmpty { Text("Aucun trajet").foregroundStyle(.secondary) }
                    ForEach(ts) { t in NavigationLink { TripDetail(t: t, prix: prix).konaPage() } label: { TripRow(t: t, prix: prix) } }
                }
            }
        }.konaRows() }
        .navigationTitle("Calendrier")
    }
}

// MARK: - Lecture des dates ISO 8601 de Home Assistant
/// Formateurs créés une seule fois : en créer un à chaque date coûte cher (listes de recharges, tris, statistiques).
enum DateISO {
    private static let simple = ISO8601DateFormatter()
    private static let fraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func lire(_ s: String) -> Date? { simple.date(from: s) ?? fraction.date(from: s) }
}

// MARK: - Recharges maison (recharges_maison.json)
struct HomeCharge: Codable, Identifiable {
    var debut: String
    var duree_min: Int?
    var kwh_borne: Double?
    var cout: Double?
    var soc_debut: Double?
    var soc_fin: Double?
    var part_solaire: Double?
    var kwh_hp: Double?
    var kwh_hc: Double?
    var kwh_solaire: Double?
    var kwh_zendure: Double?
    var courbe: String?              // fichier des mesures de la recharge (recharges enregistrées depuis le 24/12/2026)
    var id: String { debut }
    /// Date de début, lue une seule fois au décodage (relire la chaîne à chaque affichage ralentissait l'app)
    private(set) var date: Date?

    private enum CodingKeys: String, CodingKey {
        case debut, duree_min, kwh_borne, cout, soc_debut, soc_fin, part_solaire, kwh_hp, kwh_hc, kwh_solaire, kwh_zendure, courbe
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        debut = try c.decode(String.self, forKey: .debut)
        duree_min = try c.decodeIfPresent(Int.self, forKey: .duree_min)
        kwh_borne = try c.decodeIfPresent(Double.self, forKey: .kwh_borne)
        cout = try c.decodeIfPresent(Double.self, forKey: .cout)
        soc_debut = try c.decodeIfPresent(Double.self, forKey: .soc_debut)
        soc_fin = try c.decodeIfPresent(Double.self, forKey: .soc_fin)
        part_solaire = try c.decodeIfPresent(Double.self, forKey: .part_solaire)
        kwh_hp = try c.decodeIfPresent(Double.self, forKey: .kwh_hp)
        kwh_hc = try c.decodeIfPresent(Double.self, forKey: .kwh_hc)
        kwh_solaire = try c.decodeIfPresent(Double.self, forKey: .kwh_solaire)
        kwh_zendure = try c.decodeIfPresent(Double.self, forKey: .kwh_zendure)
        courbe = try c.decodeIfPresent(String.self, forKey: .courbe)
        date = DateISO.lire(debut)
    }

    private static let cleCache = "cacheRechargesMaison"
    private static var memoire: [HomeCharge]?

    /// Dernière liste reçue de Home Assistant (affichée tout de suite, et hors connexion) ; décodée une seule fois
    static var enCache: [HomeCharge] {
        if let m = memoire { return m }
        let l = UserDefaults.standard.data(forKey: cleCache).flatMap { try? JSONDecoder().decode([HomeCharge].self, from: $0) } ?? []
        memoire = l
        return l
    }

    /// Recharges maison de Home Assistant, la plus récente d'abord ; garde la liste en cache
    static func charger(_ r: BLERelay) async -> [HomeCharge] {
        let f: FichierHA<[HomeCharge]>? = await r.haGraphique("recharges_maison.json")
        guard let l = f?.v else { return enCache }
        let triee = l.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        memoire = triee
        if let d = try? JSONEncoder().encode(triee) { UserDefaults.standard.set(d, forKey: cleCache) }
        return triee
    }
}

struct HomeChargesList: View {
    @EnvironmentObject var r: BLERelay
    @State private var list: [HomeCharge] = []
    @State private var charge = true

    var body: some View {
        Section {
            if list.isEmpty { Text(charge ? "Chargement…" : "Aucune recharge maison reçue pour l'instant (la liste se remplit à chaque nouvelle recharge).").foregroundStyle(.secondary) }
            ForEach(list) { c in
                NavigationLink { HomeChargeDetail(c: c).environmentObject(r).konaPage() } label: { VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(c.date?.formatted(date: .abbreviated, time: .shortened) ?? c.debut).font(.headline)
                        Spacer()
                        Text(euros(c.cout)).font(.subheadline.weight(.semibold))
                    }
                    Text("\(fr(c.soc_debut, 0)) → \(fr(c.soc_fin, 0)) % · \(fr(c.kwh_borne)) kWh · \(c.duree_min.map(heures) ?? "—")" + (c.kwh_hp == nil ? (c.part_solaire.map { " · \(Int($0)) % solaire" } ?? "") : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if c.kwh_hp != nil { MixBar(c: c) }
                } }
            }
        } header: {
            Text("\(list.count) recharges · \(fr(list.compactMap(\.kwh_borne).reduce(0, +), 0)) kWh · \(euros(list.compactMap(\.cout).reduce(0, +)))")
        } footer: {
            let d = list.filter { $0.kwh_hp != nil }
            if !d.isEmpty {
                let t = { (k: KeyPath<HomeCharge, Double?>) in fr(d.compactMap { $0[keyPath: k] }.reduce(0, +), 0) }
                Text("Origine (\(d.count) recharges détaillées) : HC \(t(\.kwh_hc)) kWh · HP \(t(\.kwh_hp)) kWh · solaire \(t(\.kwh_solaire)) kWh · batterie maison \(t(\.kwh_zendure)) kWh. La batterie maison est comptée au prix HC, le solaire gratuit.")
            }
        }
        .task {
            list = HomeCharge.enCache
            list = await HomeCharge.charger(r)
            charge = false
        }
    }
}

/// Mesures d'une recharge maison : [secondes depuis le début, kW, % ou null], une toutes les 2 min environ
private struct CourbeRecharge: Decodable { var debut: String; var pts: [[Double?]] }

struct HomeChargeDetail: View {
    @EnvironmentObject var r: BLERelay
    let c: HomeCharge
    @State private var puissance: Serie?
    @State private var niveau: Serie?
    @State private var lu = false
    @State private var etat = EtatGraphe()

    var body: some View {
        List { Group {
            if let p = puissance, let a = p.xs.first, let b = p.xs.last {
                Section("Puissance prise") {
                    CourbeMesures(genre: .puissance, serie: p, domaine: a...b, etat: $etat) { x in autre(niveau, x, "%") }
                }
                if let n = niveau, n.xs.count >= 3 {
                    Section("Niveau de charge") {
                        CourbeMesures(genre: .niveau, serie: n, domaine: a...b, hauteur: 130, etat: $etat) { x in autre(p, x, "kW") }
                    }
                }
            } else if c.courbe == nil {
                Text("Pas de courbe pour cette recharge : elles sont enregistrées depuis le 24 décembre 2026.").foregroundStyle(.secondary)
            } else if lu {
                Text(r.haAbsent).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            Section {
                LabeledContent("Début", value: c.date?.formatted(date: .abbreviated, time: .shortened) ?? c.debut)
                LabeledContent("Durée", value: c.duree_min.map(heures) ?? "—")
                LabeledContent("Énergie", value: "\(fr(c.kwh_borne)) kWh")
                LabeledContent("Niveau", value: "\(fr(c.soc_debut, 0)) → \(fr(c.soc_fin, 0)) %")
                LabeledContent("Coût", value: euros(c.cout))
                if c.kwh_hp != nil { MixBar(c: c) }
            }
        }.konaRows() }
        .navigationTitle("Recharge maison")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let n = c.courbe, let f: FichierHA<CourbeRecharge> = await r.haGraphique(n) else { lu = true; return }
            let t0 = (c.date ?? .now).timeIntervalSince1970
            let kw = f.v.pts.compactMap { p -> (x: Double, v: Double)? in p.count > 1 ? p[0].flatMap { s in p[1].map { (t0 + s, $0) } } : nil }
            let soc = f.v.pts.compactMap { p -> (x: Double, v: Double)? in p.count > 2 ? p[0].flatMap { s in p[2].map { (t0 + s, $0) } } : nil }
            if kw.count >= 3 { puissance = Serie(kw); niveau = Serie(soc) }
            lu = true
        }
    }

    private func autre(_ s: Serie?, _ x: Double, _ u: String) -> String {
        guard let s, let i = plusProche(s.xs, x) else { return "" }
        return "\(fr(s.vs[i], u == "%" ? 0 : 1)) \(u)"
    }
}

// MARK: - Conso selon la vitesse (échantillons des trajets de l'app)
struct SpeedConsoView: View {
    @EnvironmentObject var st: Store
    @AppStorage("prixMaison") private var prix = 0.21
    private let bornes = [10, 30, 50, 70, 90, 110, 130, 200]
    @State private var choix: String?

    private var tranches: [(nom: String, c: Double, n: Int)] {
        var kw = Array(repeating: 0.0, count: bornes.count - 1), v = kw, n = Array(repeating: 0, count: bornes.count - 1)
        for t in st.trips { for x in t.samples ?? [] {
            guard let k = x.kmh, k >= 10, let i = bornes.indices.dropLast().last(where: { bornes[$0] <= k }) else { continue }
            kw[i] += x.kw; v[i] += Double(k); n[i] += 1
        } }
        return (0..<(bornes.count - 1)).compactMap { i in
            guard n[i] >= 5, v[i] > 0 else { return nil }
            let nom = i == bornes.count - 2 ? "\(bornes[i])+" : "\(bornes[i])–\(bornes[i + 1])"
            return (nom, kw[i] / v[i] * 100, n[i])
        }
    }

    var body: some View {
        let tr = tranches
        List { Group {
            if tr.isEmpty {
                Text("Pas encore assez de mesures : il faut quelques trajets enregistrés par l'app à différentes vitesses.").foregroundStyle(.secondary)
            } else {
                Section {
                    Chart {
                        ForEach(tr.indices, id: \.self) { i in
                            BarMark(x: .value("Vitesse", tr[i].nom), y: .value("kWh/100", tr[i].c))
                                .foregroundStyle(tr[i].c > 20 ? Color.kRed : tr[i].c > 15 ? Color.kGold : Color.kTeal)
                                .opacity(choix == nil || choix == tr[i].nom ? 1 : 0.35)
                                .annotation(position: .top) { Text(fr(tr[i].c)).font(.caption2) }
                        }
                    }
                    .chartXAxisLabel("km/h").chartYAxisLabel("kWh/100 km")
                    .toucherBarre($choix)
                    .frame(height: 230)
                    if let t = tr.first(where: { $0.nom == choix }) {
                        LabeledContent("\(t.nom) km/h", value: "\(fr(t.c)) kWh/100 km")
                        LabeledContent("Autonomie à 100 %", value: "\(Int(6400 / t.c)) km")
                        LabeledContent("Mesures", value: "\(t.n)")
                    }
                } header: {
                    Text("Consommation par tranche de vitesse")
                } footer: {
                    Text("Touche une barre pour le détail. Calculée sur les mesures de tes trajets (une par lecture). Le froid, le relief et la clim jouent aussi.")
                }
                if let a = tr.first(where: { $0.nom == "70–90" }), let b = tr.first(where: { $0.nom == "110–130" }) {
                    Section("110 plutôt que 90") {
                        LabeledContent("Écart", value: "\(b.c >= a.c ? "+" : "")\(fr(b.c - a.c)) kWh/100 km (\(Int(((b.c / a.c) - 1) * 100)) %)")
                        LabeledContent("Pour 100 km", value: String(format: "%+.2f €", (b.c - a.c) * prix).replacingOccurrences(of: ".", with: ","))
                        LabeledContent("Autonomie à 100 %", value: "\(Int(6400 / a.c)) km contre \(Int(6400 / b.c)) km")
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Conso et vitesse")
    }
}

// MARK: - Conso selon la température (conso_temp.json, tranches de 5 °C)
struct TempConsoView: View {
    @EnvironmentObject var r: BLERelay
    @State private var f: ConsoTemp?
    @State private var recu: Date?
    @State private var err: String?
    @State private var choix: String?

    private struct Tranche: Identifiable { let bas: Int; let c: Double; let km: Double; var id: Int { bas }; var nom: String { "\(bas) à \(bas + 5)" } }
    /// Tranches d'au moins 50 km : en dessous, un seul trajet fausse la moyenne
    private var tranches: [Tranche] {
        (f?.tranches ?? [:]).compactMap { k, v in
            guard let b = Double(k), v.km >= 50, v.kwh > 0 else { return nil }
            return Tranche(bas: Int(b), c: v.kwh / v.km * 100, km: v.km)
        }.sorted { $0.bas < $1.bas }
    }

    var body: some View {
        let tr = tranches
        List { Group {
            if let recu { SansReseau(date: recu) }
            if tr.isEmpty {
                Text(err ?? (f == nil ? "Chargement…" : "Pas encore assez de trajets : il faut 50 km dans une même tranche de température.")).foregroundStyle(.secondary)
            } else {
                Section {
                    Chart(tr) { t in
                        BarMark(x: .value("Température", t.nom), y: .value("kWh/100", t.c), width: .ratio(0.6))
                            .foregroundStyle(Color.kBlue)
                            .cornerRadius(4)
                            .opacity(choix == nil || choix == t.nom ? 1 : 0.35)
                            .annotation(position: .top) { Text(fr(t.c)).font(.caption2) }
                    }
                    .chartXAxisLabel("°C dehors").chartYAxisLabel("kWh/100 km")
                    .toucherBarre($choix)
                    .frame(height: 230)
                    if let t = tr.first(where: { $0.nom == choix }) {
                        LabeledContent("\(t.nom) °C", value: "\(fr(t.c)) kWh/100 km")
                        LabeledContent("Autonomie à 100 %", value: "\(Int(6400 / t.c)) km")
                        LabeledContent("Distance mesurée", value: "\(fr(t.km, 0)) km")
                    }
                } header: {
                    Text("Consommation par température")
                } footer: {
                    Text("Touche une barre pour le détail. Calculée par Home Assistant sur tes trajets ; la vitesse et le relief jouent aussi.")
                }
                if tr.count >= 2, let froid = tr.first, let doux = tr.min(by: { $0.c < $1.c }), doux.bas > froid.bas {
                    Section("Effet du froid") {
                        LabeledContent("\(froid.nom) °C plutôt que \(doux.nom) °C", value: "\(Fr.signe(froid.c - doux.c, 1)) kWh/100 km")
                        LabeledContent("Autonomie à 100 %", value: "\(Int(6400 / froid.c)) km contre \(Int(6400 / doux.c)) km")
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Conso et température")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if f == nil, let c: FichierHA<ConsoTemp> = r.haCopie("conso_temp.json") { f = c.v }
        let d: FichierHA<ConsoTemp>? = await r.haGraphique("conso_temp.json")
        if let d { f = d.v }
        recu = d?.recu
        err = f == nil ? r.haAbsent : nil
    }
}

// MARK: - Pression des pneus (pneus.json, un relevé par nuit)
private struct PneusFile: Decodable {
    struct P: Decodable { var avg: Double; var avd: Double; var arg: Double; var ard: Double }
    struct J: Decodable { var d: String; var p: P }
    var hist: [J]
    var alertes: [String]?
}

struct PneusView: View {
    @EnvironmentObject var r: BLERelay
    @State private var f: PneusFile?
    @State private var recu: Date?
    @State private var err: String?
    private static let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "Europe/Paris"); return f }()

    private struct Roue { let nom: String; let court: String; let couleur: Color; let arriere: Bool; let v: KeyPath<PneusFile.P, Double> }
    private static var roues: [Roue] {
        [Roue(nom: "Avant gauche", court: "AV G", couleur: .kTeal, arriere: false, v: \.avg),
         Roue(nom: "Avant droit", court: "AV D", couleur: .kBlue, arriere: false, v: \.avd),
         Roue(nom: "Arrière gauche", court: "AR G", couleur: .kGold, arriere: true, v: \.arg),
         Roue(nom: "Arrière droit", court: "AR D", couleur: .kRed, arriere: true, v: \.ard)]
    }

    var body: some View {
        List { Group {
            if let recu { SansReseau(date: recu) }
            if let f, !f.hist.isEmpty {
                Section {
                    courbe(f.hist)
                } header: {
                    Text("Pression, chaque nuit")
                } footer: {
                    Text("Relevée à froid vers 4 h. Le froid fait baisser les quatre pneus ensemble, d'environ 0,1 bar pour 10 °C ; un pneu qui s'écarte des autres perd de l'air.")
                }
                if let l = f.hist.last {
                    Section("Dernier relevé") {
                        ForEach(Self.roues, id: \.nom) { x in LabeledContent(x.nom, value: "\(fr(l.p[keyPath: x.v], 2)) bar") }
                        ForEach(f.alertes ?? [], id: \.self) { a in Label(a, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.kRed) }
                    }
                }
            } else {
                Text(err ?? (f == nil ? "Chargement…" : "Pas encore de relevé.")).foregroundStyle(.secondary)
            }
        }.konaRows() }
        .navigationTitle("Pneus")
        .task { await load() }
        .refreshable { await load() }
    }

    private func courbe(_ h: [PneusFile.J]) -> some View {
        let l = h.compactMap { j in Self.jour.date(from: j.d).map { (x: $0.timeIntervalSince1970 + 4 * 3600, p: j.p) } }.sorted { $0.x < $1.x }
        let xs = l.map(\.x), roues = Self.roues
        let tous = l.flatMap { m in roues.map { m.p[keyPath: $0.v] } }
        let y = ((tous.min() ?? 2.4) - 0.05)...((tous.max() ?? 2.6) + 0.05)
        return Graphique<Date, _>("Pression des pneus", unite: "bar", domaine: Date(nombre: (xs.first ?? 0) - 43200)...Date(nombre: (xs.last ?? 0) + 43200), mini: 5 * 86400,
                                  legende: roues.map { Legende(nom: $0.nom, couleur: $0.couleur, genre: $0.arriere ? .tirets : .ligne) },
                                  echelle: { _ in y },
                                  lire: { x in
                                      plusProche(xs, x).map { i in
                                          let t = roues.map { "\($0.court) \(fr(l[i].p[keyPath: $0.v], 2))" }
                                          return Lecture(x: xs[i], y: nil, valeur: "Nuit du \(Fr.jour(xs[i]))", titre: t[0] + " · " + t[1], detail: t[2] + " · " + t[3] + " bar", couleur: .kSub)
                                      }
                                  }) { _ in
            ForEach(roues, id: \.nom) { w in
                ForEach(l.indices, id: \.self) { i in
                    LineMark(x: .value("Nuit", Date(nombre: l[i].x)), y: .value("Pression", l[i].p[keyPath: w.v]), series: .value("Roue", w.nom))
                        .foregroundStyle(w.couleur)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: w.arriere ? [5, 3] : []))
                }
            }
        }
    }

    private func load() async {
        if f == nil, let c: FichierHA<PneusFile> = r.haCopie("pneus.json") { f = c.v }
        let d: FichierHA<PneusFile>? = await r.haGraphique("pneus.json")
        if let d { f = d.v }
        recu = d?.recu
        err = f == nil ? r.haAbsent : nil
    }
}
