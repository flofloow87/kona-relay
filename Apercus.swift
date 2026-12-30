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
        if nom == "app" { ApercuKona(.garee) { AppAvecTrajet() } } else { ecran }
    }

    private var ecran: some View {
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
                    case "widget": WidgetVoitures()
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
        var mesures: [TripSample] = []
        for i in 0..<266 {
            let x = Double(i)
            let arret: Double = i % 60 < 4 ? 60 : 0
            let v: Double = max(0, 62 + 48 * sin(x / 28) - arret)
            let traction: Double = 6 + v * 0.16 + 6 * sin(x / 5)
            let kw: Double = i % 60 < 6 ? -18 : traction
            let soc: Double = 78 - x * 0.036
            mesures.append(TripSample(s: i * 9, kw: kw, soc: soc, kmh: Int(v)))
        }
        t.samples = mesures
        var points: [GeoPt] = []
        for i in 0..<200 {
            let x = Double(i)
            let lat: Double = 48.84 + 0.03 * sin(x / 45)
            let lon: Double = 2.27 + 0.0011 * x
            let kw: Double = i % 45 < 5 ? -10 : 8 + Double(i % 40)
            points.append(GeoPt(lat: lat, lon: lon, kw: kw, s: i * 12))
        }
        t.pts = points
        return t
    }

    /// Fichiers de Home Assistant, avec les mêmes formats
    private static func poser() {
        let jour = DateFormatter(); jour.dateFormat = "yyyy-MM-dd"; jour.timeZone = TimeZone(identifier: "Europe/Paris")
        let iso = ISO8601DateFormatter(), now = Date()
        func ecrire(_ f: String, _ o: Any) { try? JSONSerialization.data(withJSONObject: o).write(to: BLERelay.copie(f)) }
        func j(_ n: Int) -> String { jour.string(from: now.addingTimeInterval(-Double(n) * 86400)) }

        var nuits: [[String: Any]] = []
        for n in stride(from: 26, through: 0, by: -1) {
            let creux: Double = n == 20 ? 0.45 : 0
            let v: Double = 12.72 + 0.18 * sin(Double(n) / 3) - creux
            nuits.append(["d": j(n), "v": v])
        }
        let prevision: [String: Any] = ["pente_v_mois": -0.11, "jours": 95, "date": j(-95), "nuits": 27]
        let v12: [String: Any] = ["v": 12.63, "moy30": 12.71, "hist": nuits, "prevision": prevision]
        ecrire("v12.json", v12)

        // 30 jours de 12 V : une mesure toutes les 2 min, recharges auto toutes les 4 h 19, deux trajets par jour
        var pts: [[Double]] = [], ep: [[Double]] = []
        let fin = now.timeIntervalSince1970
        for i in 0..<21600 {
            let s: Double = fin - Double(21600 - i) * 120
            let c: Double = s.truncatingRemainder(dividingBy: 15540)
            let h: Double = s.truncatingRemainder(dividingBy: 86400) / 3600
            let matin = h > 7 && h < 7.6, soir = h > 16.5 && h < 17.2
            let route = matin || soir, loin = h > 9 && h < 12
            var v: Double = 12.85 - (c - 1200) / 30000 + 0.02 * sin(s / 400)
            if c < 1200 { v = 14.6 - c / 8000 }
            if route { v = 14.4 + 0.2 * sin(s / 300) }
            var drapeaux: Double = 0
            if loin { drapeaux += 1 }
            if route { drapeaux += 2 }
            if c < 120 { ep.append([s, s + 1200]) }
            pts.append([s, v, drapeaux])
        }
        let serie: [String: Any] = ["maj": iso.string(from: now), "pts": pts, "ep": ep]
        ecrire("v12_serie.json", serie)

        var soh: [[String: Any]] = []
        for k in 0..<9 { soh.append(["d": j((8 - k) * 30), "soh": 96.1 - Double(k) * 0.12, "km": 80_000 + Double(k) * 1100]) }
        ecrire("soh.json", ["hist": soh])

        var pneus: [[String: Any]] = []
        for n in stride(from: 22, through: 0, by: -1) {
            let b: Double = 2.5 + 0.03 * sin(Double(n) / 4)
            let fuite: Double = 0.004 * Double(22 - n)
            let p: [String: Double] = ["avg": b + 0.01, "avd": b + 0.02, "arg": b - 0.02, "ard": b - 0.01 - fuite]
            pneus.append(["d": j(n), "p": p])
        }
        let fichierPneus: [String: Any] = ["alertes": [String](), "hist": pneus]
        ecrire("pneus.json", fichierPneus)

        let tranches: [String: [String: Double]] = ["0": ["km": 286, "kwh": 49.7], "5": ["km": 1176, "kwh": 183.7], "10": ["km": 997, "kwh": 135],
                                                    "15": ["km": 177, "kwh": 22.3], "20": ["km": 12, "kwh": 3]]
        ecrire("conso_temp.json", ["tranches": tranches])

        var bilans: [String: Any] = [:]
        for (i, m) in ["2026-08", "2026-09", "2026-10", "2026-11"].enumerated() {
            let x = Double(i)
            let maison: [String: Any] = ["n": 9, "kwh": 180.0, "cout": 28.0]
            let borne: [String: Any] = ["n": 1, "kwh": 22.0, "cout": 9.9]
            var b: [String: Any] = ["mois": m, "trajets": 60, "conso_kwh_100km": 14.9]
            b["km"] = 1200 + x * 90
            b["recharges_maison"] = maison
            b["recharges_borne"] = borne
            b["cout_electricite"] = 34 + x * 4
            b["cout_thermique"] = 141 + x * 8
            b["economie"] = 107 + x * 4
            bilans[m] = b
        }
        ecrire("rapports.json", bilans)

        let debut = iso.string(from: now.addingTimeInterval(-20 * 3600))
        let avant = iso.string(from: now.addingTimeInterval(-70 * 3600))
        let r1: [String: Any] = ["debut": debut, "duree_min": 220, "kwh_borne": 22.4, "cout": 3.61, "soc_debut": 48, "soc_fin": 80,
                                 "kwh_hp": 1.2, "kwh_hc": 18.0, "kwh_solaire": 0, "kwh_zendure": 3.2, "courbe": "recharge_essai.json"]
        let r2: [String: Any] = ["debut": avant, "duree_min": 95, "kwh_borne": 9.1, "cout": 1.5, "soc_debut": 61, "soc_fin": 75]
        ecrire("recharges_maison.json", [r1, r2])
        var courbe: [[Any]] = []
        for i in 0..<110 {
            let x = Double(i)
            let baisse: Double = i > 60 ? 1.4 : 0
            let kw: Double = i < 3 ? 1.8 : 6.9 - baisse + 0.1 * sin(x)
            let soc: Any = i % 9 == 4 ? NSNull() : 48 + x * 0.29
            courbe.append([i * 120, kw, soc])
        }
        let fichierCourbe: [String: Any] = ["debut": debut, "pts": courbe]
        ecrire("recharge_essai.json", fichierCourbe)
    }

    /// Widget « Voitures » aux tailles de l'iPhone 15 Pro Max : garées, en charge, niveaux bas, sans données
    private struct WidgetVoitures: View {
        private let hier = Date().addingTimeInterval(-86400)
        var body: some View {
            let garees = Voitures(kona: Voiture(soc: 73.5, km: 298, date: .now), c3: Voiture(soc: 96, km: 386, date: hier))
            let bas = Voitures(kona: Voiture(soc: 100, km: 402, charge: true, date: .now), c3: Voiture(soc: 12, date: .now))
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 14) { carre(garees); carre(bas) }
                    HStack(spacing: 14) { carre(.fictif); carre(Voitures()) }
                    cadre(VoituresVue(v: garees, famille: .systemMedium), 364, 170)
                    cadre(VoituresVue(v: bas, famille: .systemMedium), 364, 170)
                    VoituresVue(v: .fictif, famille: .accessoryRectangular).frame(width: 172, height: 76).foregroundStyle(.white)
                    VoituresVue(v: garees, famille: .accessoryInline).foregroundStyle(.white)
                }
                .padding(.vertical)
            }
            .konaPage()
        }
        private func carre(_ v: Voitures) -> some View { cadre(VoituresVue(v: v, famille: .systemSmall), 170, 170) }
        private func cadre(_ v: VoituresVue, _ l: CGFloat, _ h: CGFloat) -> some View {
            v.padding(16).frame(width: l, height: h)
                .background(LinearGradient(colors: [.kBg2, .kBg1], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.15)))
        }
    }

    /// Conso selon la vitesse : il faut des trajets avec leurs mesures
    /// L'app entière, avec un trajet complet en tête : mêmes chemins que sur le téléphone
    private struct AppAvecTrajet: View {
        @EnvironmentObject var st: Store
        var body: some View { ContentView().onAppear { st.trips.insert(EcranEssai.trajet(), at: 0) } }
    }

    private struct SpeedConsoAvecTrajets: View {
        @EnvironmentObject var st: Store
        var body: some View { SpeedConsoView().onAppear { st.trips = [EcranEssai.trajet()] } }
    }
}
#endif
