import SwiftUI

// Aperçus Xcode (iPhone 15 Pro Max) avec des données fictives. Rien ici n'est utilisé par l'app elle-même :
// chaque aperçu a son propre relais (sans Bluetooth ni GPS) et son propre historique.

/// Situations montrées dans les aperçus
enum Scenario {
    case garee, enCharge, enRoute, vide, douzeVoltsBas

    /// Relais et historique fictifs de la situation
    func monter() -> (BLERelay, Store) {
        let st = Store()
        st.trips = []; st.charges = []; st.parking = nil; st.log = []; st.curTrip = nil; st.curCharge = nil
        switch self {
        case .garee:
            remplir(st)
            return (BLERelay(apercu: Fictif.kona(soc: 78, kw: 0, charging: false, gear: "P"), connecte: false), st)
        case .enCharge:
            remplir(st)
            st.curCharge = Fictif.recharge(debut: Date().addingTimeInterval(-50 * 60), minutes: 50, socDepart: 34)
            return (BLERelay(apercu: Fictif.kona(soc: 64, kw: -7.2, charging: true, gear: "P"), connecte: true), st)
        case .enRoute:
            remplir(st)
            st.parking = nil
            var t = Trip(start: Date().addingTimeInterval(-18 * 60), end: Date())
            t.odoStart = 45_200; t.kwh = 2.4; t.socStart = 81; t.pts = Fictif.trace(40)
            st.curTrip = t
            return (BLERelay(apercu: Fictif.kona(soc: 77, kw: 14.5, charging: false, gear: "D", speed: 87), connecte: true), st)
        case .vide:
            return (BLERelay(apercu: Fictif.kona(soc: 52, kw: 0, charging: false, gear: "P"), connecte: false), st)
        case .douzeVoltsBas:
            remplir(st)
            return (BLERelay(apercu: Fictif.kona(soc: 71, kw: 0, charging: false, gear: "P", v12: 11.9), connecte: false), st)
        }
    }

    private func remplir(_ st: Store) {
        st.trips = Fictif.trajets
        st.charges = Fictif.recharges
        st.parking = Parking(lat: 48.8584, lon: 2.2945, date: Date().addingTimeInterval(-2 * 3600))
        st.log = [LogEntry(date: Date().addingTimeInterval(-600), text: "Trajet enregistré synchronisé avec Home Assistant"),
                  LogEntry(date: Date().addingTimeInterval(-60), text: "Commande Fermer (Bluetooth)")]
    }
}

/// Données fictives (lieu générique, pas celui de la voiture)
private enum Fictif {
    static func kona(soc: Double, kw: Double, charging: Bool, gear: String, speed: Int? = nil, v12: Double = 12.62) -> KonaData {
        var k = KonaData()
        k.soc = soc; k.socBms = soc + 2; k.kw = kw; k.volts = 360 + soc * 0.4; k.amps = kw * 1000 / 380
        k.tMin = 14; k.tMax = 17; k.v12 = v12; k.v12d = v12; k.odo = 45_232
        k.charging = charging; k.gear = gear; k.speed = speed
        k.date = Date().addingTimeInterval(-90)
        return k
    }

    static func trace(_ n: Int) -> [GeoPt] {
        (0..<n).map { i in
            let x = Double(i)
            return GeoPt(lat: 48.84 + 0.012 * sin(x / 9), lon: 2.27 + 0.0012 * x, kw: 12)
        }
    }

    static var trajets: [Trip] {
        (0..<12).map { i in
            let debut = Date().addingTimeInterval(-Double(i + 1) * 86_400 * 1.6)
            var t = Trip(start: debut, end: debut.addingTimeInterval(Double(20 + i * 3) * 60))
            t.odoStart = 45_000 - i * 40; t.odoEnd = 45_000 - i * 40 + 18 + i * 2
            t.kwh = Double(18 + i * 2) * (0.14 + Double(i % 3) * 0.01)
            t.socStart = 82; t.socEnd = 74; t.maxKmh = 90 + i
            t.pts = trace(30 + i)
            return t
        }
    }

    static func recharge(debut: Date, minutes: Int, socDepart: Double) -> Charge {
        var c = Charge(start: debut, end: debut.addingTimeInterval(Double(minutes) * 60))
        c.socStart = socDepart; c.socEnd = socDepart + Double(minutes) * 0.6
        c.kwh = Double(minutes) * 0.12; c.maxKw = 7.4; c.lieu = "Borne du centre commercial"
        c.samples = (0..<minutes).map { m in
            ChargeSample(s: m * 60, kw: m < 2 ? 3.5 : 7.2 - Double(m % 5) * 0.05, soc: socDepart + Double(m) * 0.6)
        }
        return c
    }

    static var recharges: [Charge] {
        (0..<4).map { i in recharge(debut: Date().addingTimeInterval(-Double(i + 1) * 5 * 86_400), minutes: 40 + i * 10, socDepart: 30) }
    }
}

/// Injecte le relais et l'historique fictifs, thème sombre de l'app, taille de texte choisie
struct ApercuKona<Content: View>: View {
    @StateObject private var r: BLERelay
    @StateObject private var st: Store
    let taille: DynamicTypeSize
    let content: Content

    init(_ s: Scenario, taille: DynamicTypeSize = .large, @ViewBuilder content: () -> Content) {
        let (r, st) = s.monter()
        _r = StateObject(wrappedValue: r)
        _st = StateObject(wrappedValue: st)
        self.taille = taille
        self.content = content()
    }

    var body: some View {
        content
            .environmentObject(r)
            .environmentObject(st)
            .environment(\.dynamicTypeSize, taille)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }
}

struct KonaApercus_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            ApercuKona(.garee) { ContentView() }
                .previewDisplayName("App · garée")
            ApercuKona(.enCharge) { ContentView() }
                .previewDisplayName("App · en charge")
            ApercuKona(.enRoute) { ContentView() }
                .previewDisplayName("App · en route")
            ApercuKona(.garee, taille: .accessibility5) { ContentView() }
                .previewDisplayName("App · très grande police")
            ApercuKona(.enCharge) { RechargePage(now: .now) }
                .previewDisplayName("Recharge · en charge")
            ApercuKona(.vide) { RechargePage(now: .now) }
                .previewDisplayName("Recharge · vide")
            ApercuKona(.garee) { TrajetsPage() }
                .previewDisplayName("Trajets")
            ApercuKona(.enRoute) { TrajetsPage() }
                .previewDisplayName("Trajets · en cours")
            ApercuKona(.vide) { TrajetsPage() }
                .previewDisplayName("Trajets · vide")
            ApercuKona(.douzeVoltsBas) { SantePage() }
                .previewDisplayName("Santé · 12 V faible")
            ApercuKona(.garee, taille: .accessibility5) { SantePage() }
                .previewDisplayName("Santé · très grande police")
            ApercuKona(.garee) { PlusPage {} }
                .previewDisplayName("Plus")
        }
        .previewDevice(PreviewDevice(rawValue: "iPhone 15 Pro Max"))
    }
}

#if DEBUG
/// Écran ouvert directement par les essais sur simulateur (Essais/KonaEssais.swift) : `-essai 12v`, données fictives.
/// Les fichiers de Home Assistant sont posés comme copies gardées sur l'iPhone. Absent de l'app installée (Release).
struct EcranEssai: View {
    static var nom: String? {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "-essai").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }
    let nom: String

    init(_ n: String) { nom = n; Self.poser() }

    var body: some View {
        ApercuKona(.garee) {
            NavigationStack {
                Group {
                    switch nom {
                    case "12v": Batterie12View().konaPage()
                    case "soh": SOHView().konaPage()
                    case "pneus": PneusView().konaPage()
                    case "temperature": TempConsoView().konaPage()
                    case "bilans": BilansView().konaPage()
                    case "vitesse": SpeedConsoAvecTrajets().konaPage()
                    case "bornes": BornesView().konaPage()
                    case "trajet": TripDetail(t: Self.trajet(), prix: 0.2).konaPage()
                    case "recharge": ChargeDetail(c: Fictif.recharge(debut: Date().addingTimeInterval(-9000), minutes: 55, socDepart: 22), prix: 0.45).konaPage()
                    case "maison": List { HomeChargesList() }.konaPage()
                    case "encours": ScrollView { ChargeCurveCard(c: Fictif.recharge(debut: Date().addingTimeInterval(-3000), minutes: 50, socDepart: 34)).padding() }.konaPage()
                    case "sante": SantePage()
                    default: Text("Essai inconnu : \(nom)")
                    }
                }
            }
        }
    }

    /// Trajet de 40 min : une mesure toutes les 9 s, points GPS datés
    static func trajet() -> Trip {
        var t = Trip(start: Date().addingTimeInterval(-3 * 3600), end: Date().addingTimeInterval(-3 * 3600 + 2400))
        t.odoStart = 45_000; t.odoEnd = 45_038; t.kwh = 6.1; t.socStart = 78; t.socEnd = 68.5; t.maxKmh = 112
        t.samples = (0..<266).map { i in
            let x = Double(i), v = max(0, 62 + 48 * sin(x / 28) - (i % 60 < 4 ? 60 : 0))
            return TripSample(s: i * 9, kw: i % 60 < 6 ? -18 : 6 + v * 0.16 + 6 * sin(x / 5), soc: 78 - x * 0.036, kmh: Int(v))
        }
        t.pts = (0..<200).map { i in
            GeoPt(lat: 48.84 + 0.03 * sin(Double(i) / 45), lon: 2.27 + 0.0011 * Double(i), kw: i % 45 < 5 ? -10 : 8 + Double(i % 40), s: i * 12)
        }
        return t
    }

    /// Fichiers de Home Assistant, avec les mêmes formats
    private static func poser() {
        let jour = DateFormatter(); jour.dateFormat = "yyyy-MM-dd"; jour.timeZone = TimeZone(identifier: "Europe/Paris")
        let iso = ISO8601DateFormatter(), now = Date()
        func ecrire(_ f: String, _ o: Any) { try? JSONSerialization.data(withJSONObject: o).write(to: BLERelay.copie(f)) }
        func j(_ n: Int) -> String { jour.string(from: now.addingTimeInterval(-Double(n) * 86400)) }

        ecrire("v12.json", ["v": 12.63, "moy30": 12.71, "hist": (0..<27).reversed().map { ["d": j($0), "v": 12.72 + 0.18 * sin(Double($0) / 3) - ($0 == 20 ? 0.45 : 0)] },
                            "prevision": ["pente_v_mois": -0.11, "jours": 95, "date": j(-95), "nuits": 27]])
        // 30 jours de 12 V : une mesure toutes les 2 min, recharges auto toutes les 4 h 19, deux trajets par jour
        var pts: [[Double]] = [], ep: [[Double]] = []
        let fin = now.timeIntervalSince1970
        for i in 0..<21600 {
            let s = fin - Double(21600 - i) * 120, c = s.truncatingRemainder(dividingBy: 15540), h = s.truncatingRemainder(dividingBy: 86400) / 3600
            let auto = c < 1200, route = (h > 7 && h < 7.6) || (h > 16.5 && h < 17.2), loin = h > 9 && h < 12
            if c < 120 { ep.append([s, s + 1200]) }
            pts.append([s, route ? 14.4 + 0.2 * sin(s / 300) : auto ? 14.6 - c / 8000 : 12.85 - (c - 1200) / 30000 + 0.02 * sin(s / 400), (route ? 2 : 0) + (loin ? 1 : 0)])
        }
        ecrire("v12_serie.json", ["maj": iso.string(from: now), "pts": pts, "ep": ep])
        ecrire("soh.json", ["hist": (0..<9).reversed().map { ["d": j($0 * 30), "soh": 96.1 - Double(8 - $0) * 0.12, "km": 80_000 + Double(8 - $0) * 1100] }])
        ecrire("pneus.json", ["alertes": [], "hist": (0..<23).reversed().map { n -> [String: Any] in
            let b = 2.5 + 0.03 * sin(Double(n) / 4)
            return ["d": j(n), "p": ["avg": b + 0.01, "avd": b + 0.02, "arg": b - 0.02, "ard": b - 0.01 - 0.004 * Double(22 - n)]]
        }])
        ecrire("conso_temp.json", ["tranches": ["0": ["km": 286, "kwh": 49.7], "5": ["km": 1176, "kwh": 183.7], "10": ["km": 997, "kwh": 135], "15": ["km": 177, "kwh": 22.3], "20": ["km": 12, "kwh": 3]]])
        var bilans: [String: Any] = [:]
        for (i, m) in ["2026-08", "2026-09", "2026-10", "2026-11"].enumerated() {
            let r: [String: Any] = ["n": 9, "kwh": 180.0, "cout": 28.0]
            bilans[m] = ["mois": m, "km": 1200.0 + Double(i) * 90, "trajets": 60, "conso_kwh_100km": 14.9, "recharges_maison": r, "recharges_borne": ["n": 1, "kwh": 22.0, "cout": 9.9],
                         "cout_electricite": 34.0 + Double(i) * 4, "cout_thermique": 141.0 + Double(i) * 8, "economie": 107.0 + Double(i) * 4] as [String: Any]
        }
        ecrire("rapports.json", bilans)
        let debut = iso.string(from: now.addingTimeInterval(-20 * 3600))
        ecrire("recharges_maison.json", [["debut": debut, "duree_min": 220, "kwh_borne": 22.4, "cout": 3.61, "soc_debut": 48, "soc_fin": 80, "kwh_hp": 1.2, "kwh_hc": 18.0, "kwh_solaire": 0, "kwh_zendure": 3.2, "courbe": "recharge_essai.json"],
                                         ["debut": iso.string(from: now.addingTimeInterval(-70 * 3600)), "duree_min": 95, "kwh_borne": 9.1, "cout": 1.5, "soc_debut": 61, "soc_fin": 75]])
        ecrire("recharge_essai.json", ["debut": debut, "pts": (0..<110).map { i -> [Any] in [i * 120, i < 3 ? 1.8 : 6.9 - (i > 60 ? 1.4 : 0) + 0.1 * sin(Double(i)), i % 9 == 4 ? NSNull() : 48 + Double(i) * 0.29 as Any] }])
    }

    /// Conso selon la vitesse : il faut des trajets avec leurs mesures
    private struct SpeedConsoAvecTrajets: View {
        @EnvironmentObject var st: Store
        var body: some View { SpeedConsoView().onAppear { st.trips = [EcranEssai.trajet()] } }
    }
}
#endif
