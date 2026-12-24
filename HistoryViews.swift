import MapKit
import SwiftUI

private func euros(_ v: Double) -> String { String(format: "%.2f €", v).replacingOccurrences(of: ".", with: ",") }

struct TripsView: View {
    @EnvironmentObject var st: Store
    @AppStorage("prixMaison") private var prix = 0.21

    var body: some View {
        List { Group {
            if let t = st.curTrip { Section("En cours") { TripRow(t: t, prix: prix) } }
            Section {
                ForEach(st.trips) { t in
                    NavigationLink { TripDetail(t: t, prix: prix).konaPage() } label: { TripRow(t: t, prix: prix) }
                }
                .onDelete { st.trips.remove(atOffsets: $0); st.save() }
            } header: {
                Text("\(st.trips.count) trajets · conso moyenne \(fr(st.conso)) kWh/100 km")
            } footer: {
                Text("Enregistrés par l'app pendant la connexion Bluetooth (hors WiFi maison). Coût calculé au prix du kWh maison.")
            }
        }.konaRows() }
        .navigationTitle("Trajets")
    }
}

struct TripRow: View {
    let t: Trip
    let prix: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.start.formatted(date: .abbreviated, time: .shortened)).font(.headline)
            Text([t.km.map { "\(fr($0, 0)) km" }, "\(t.minutes) min", t.conso.map { "\(fr($0)) kWh/100" },
                  t.kwh > 0 ? euros(t.kwh * prix) : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TripDetail: View {
    let t: Trip
    let prix: Double
    @State private var etat = EtatGraphe()           // curseur et zoom communs aux trois courbes

    /// Point du tracé à l'instant du curseur (trajets enregistrés avec l'heure de chaque point)
    private var position: CLLocationCoordinate2D? {
        guard let c = etat.curseur else { return nil }
        let s = c - t.start.timeIntervalSince1970
        let p = t.pts.filter { $0.s != nil }.min { abs(Double($0.s ?? 0) - s) < abs(Double($1.s ?? 0) - s) }
        return p.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }

    /// Autres mesures au même instant
    private func detail(_ x: Double, _ sauf: CourbeMesures.Genre) -> String {
        let sm = t.samples ?? [], t0 = t.start.timeIntervalSince1970
        guard let i = plusProche(sm.map { t0 + Double($0.s) }, x) else { return "" }
        return [sauf == .puissance ? nil : "\(fr(sm[i].kw)) kW", sauf == .vitesse ? nil : sm[i].kmh.map { "\($0) km/h" },
                sauf == .niveau ? nil : sm[i].soc.map { "\(fr($0, 0)) %" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// Courbes du trajet, sur la même période
    @ViewBuilder private func courbes(_ sm: [TripSample]) -> some View {
        let t0 = t.start.timeIntervalSince1970
        let d = (t0 + Double(sm.first?.s ?? 0))...(t0 + Double(max(sm.last?.s ?? 1, (sm.first?.s ?? 0) + 1)))
        let v = sm.compactMap { x in x.kmh.map { (x: t0 + Double(x.s), v: Double($0)) } }
        let n = sm.compactMap { x in x.soc.map { (x: t0 + Double(x.s), v: $0) } }
        Section {
            CourbeMesures(genre: .puissance, serie: Serie(sm.map { (x: t0 + Double($0.s), v: $0.kw) }), domaine: d, etat: $etat) { detail($0, .puissance) }
        } header: { Text("Puissance") } footer: {
            if t.pts.count > 1 {
                Text(t.pts.contains { $0.s != nil } ? "Le point blanc de la carte suit le curseur." : "Trajet enregistré avant la mise à jour : la carte ne peut pas suivre le curseur.")
            }
        }
        if v.count >= 3 {
            Section("Vitesse") { CourbeMesures(genre: .vitesse, serie: Serie(v), domaine: d, hauteur: 140, etat: $etat) { detail($0, .vitesse) } }
        }
        if n.count >= 3 {
            Section("Niveau de charge") { CourbeMesures(genre: .niveau, serie: Serie(n), domaine: d, hauteur: 130, etat: $etat) { detail($0, .niveau) } }
        }
    }

    private static let couleurs: [Color] = [.kTeal, .kBlue, .kGold, .kRed]
    private func classe(_ kw: Double?) -> Int { guard let k = kw else { return 1 }; return k < -1 ? 0 : k < 12 ? 1 : k < 30 ? 2 : 3 }

    /// Tracé découpé en tronçons de même couleur (récupération, faible, moyenne, forte puissance)
    private var troncons: [(c: Int, pts: [CLLocationCoordinate2D])] {
        var out: [(c: Int, pts: [CLLocationCoordinate2D])] = []
        for g in t.pts {
            let co = CLLocationCoordinate2D(latitude: g.lat, longitude: g.lon), c = classe(g.kw)
            if var last = out.last, last.c == c { last.pts.append(co); out[out.count - 1] = last }
            else { out.append((c, (out.last?.pts.last.map { [$0] } ?? []) + [co])) }
        }
        return out.filter { $0.pts.count >= 2 }
    }

    var body: some View {
        let cs = t.pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        let tr = troncons
        let sm = t.samples ?? []
        List { Group {
            Section {
                if cs.count > 1 {
                    Map {
                        ForEach(tr.indices, id: \.self) { i in
                            MapPolyline(coordinates: tr[i].pts).stroke(Self.couleurs[tr[i].c], lineWidth: 5)
                        }
                        Marker("Départ", systemImage: "flag.fill", coordinate: cs[0]).tint(.green)
                        Marker("Arrivée", systemImage: "flag.checkered", coordinate: cs[cs.count - 1]).tint(Color.kRed)
                        if let p = position {
                            Annotation("Curseur", coordinate: p) {
                                Circle().fill(.white).frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.black.opacity(0.7), lineWidth: 3))
                                    .shadow(radius: 3)
                                    .accessibilityElement()
                                    .accessibilityLabel("Position du curseur")
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                    HStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { i in
                            HStack(spacing: 5) {
                                Circle().fill(Self.couleurs[i]).frame(width: 8, height: 8)
                                Text(["Récupération", "Faible", "Moyenne", "Forte"][i]).font(.caption2).foregroundStyle(Color.kSub)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                } else {
                    Text("Pas de tracé GPS pour ce trajet").foregroundStyle(.secondary)
                }
            } footer: {
                if cs.count > 1 { Text("Couleur du tracé selon la puissance demandée à la batterie.") }
            }
            if sm.count >= 3 { courbes(sm) }
            Section {
                LabeledContent("Départ", value: t.start.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Arrivée", value: t.end.formatted(date: .omitted, time: .shortened))
                LabeledContent("Distance", value: t.km.map { "\(fr($0, 0)) km" } ?? "—")
                LabeledContent("Durée", value: "\(t.minutes) min")
                LabeledContent("Énergie", value: "\(fr(t.kwh)) kWh")
                LabeledContent("Consommation", value: t.conso.map { "\(fr($0)) kWh/100 km" } ?? "—")
                if sm.count >= 3 {
                    let regen = sm.filter { $0.kw < 0 }.count, tot = sm.count
                    LabeledContent("Récupération", value: "\(regen * 100 / max(tot, 1)) % du temps")
                    LabeledContent("Puissance maxi", value: "\(fr(sm.map(\.kw).max(), 0)) kW")
                }
                LabeledContent("SOC", value: "\(fr(t.socStart, 0)) → \(fr(t.socEnd, 0)) %")
                LabeledContent("Vitesse maxi", value: "\(t.maxKmh) km/h")
                LabeledContent("Coût estimé", value: euros(t.kwh * prix))
            }
        }.konaRows() }
        .navigationTitle(t.start.formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChargesView: View {
    @EnvironmentObject var st: Store
    @AppStorage("prixBorne") private var prix = 0.45
    @State var lieu = 1          // 1 = maison (par défaut : la plupart des recharges), 0 = bornes

    var body: some View {
        List { Group {
            Picker("Lieu", selection: $lieu) { Text("Maison").tag(1); Text("Bornes").tag(0) }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            if lieu == 1 {
                HomeChargesList()
            } else {
                if let c = st.curCharge { Section("En cours") { NavigationLink { ChargeDetail(c: c, prix: prix).konaPage() } label: { ChargeRow(c: c, prix: prix) } } }
                Section {
                    ForEach(st.charges) { c in
                        NavigationLink { ChargeDetail(c: c, prix: prix).konaPage() } label: { ChargeRow(c: c, prix: prix) }
                    }
                    .onDelete { st.charges.remove(atOffsets: $0); st.save() }
                } header: {
                    Text("\(st.charges.count) recharges · \(fr(st.charges.reduce(0.0) { $0 + $1.kwh }, 0)) kWh")
                } footer: {
                    Text("Détectées pendant la connexion Bluetooth, donc hors WiFi maison. Coût au prix du kWh borne (Réglages).")
                }
            }
        }.konaRows() }
        .navigationTitle("Recharges")
    }
}

/// Courbes d'une recharge sur borne : puissance et niveau, même curseur et même zoom
struct CourbesRecharge: View {
    let c: Charge
    var enCarte = false              // carte « Recharge en cours » : plus petites, sans titres de section
    @State private var etat = EtatGraphe()

    private func autre(_ s: Serie, _ x: Double, _ u: String, _ d: Int) -> String { plusProche(s.xs, x).map { "\(fr(s.vs[$0], d)) \(u)" } ?? "" }

    var body: some View {
        let sm = c.samples ?? [], t0 = c.start.timeIntervalSince1970
        let p = Serie(sm.map { (x: t0 + Double($0.s), v: $0.kw) })
        let n = Serie(sm.compactMap { x in x.soc.map { (x: t0 + Double(x.s), v: $0) } })
        let a = p.xs.first ?? t0, d = a...max(p.xs.last ?? a, a + 1)
        let kw = CourbeMesures(genre: .puissance, serie: p, domaine: d, hauteur: enCarte ? 110 : 160, etat: $etat) { autre(n, $0, "%", 0) }
        let soc = CourbeMesures(genre: .niveau, serie: n, domaine: d, hauteur: enCarte ? 90 : 130, etat: $etat) { autre(p, $0, "kW", 1) }
        if enCarte {
            kw
            if n.xs.count >= 2 { soc }
        } else {
            Section("Puissance") { kw }
            if n.xs.count >= 3 { Section("Niveau de charge") { soc } }
        }
    }
}

struct ChargeDetail: View {
    let c: Charge
    let prix: Double
    var body: some View {
        let sm = c.samples ?? []
        List { Group {
            if sm.count >= 3 { CourbesRecharge(c: c) }
            Section {
                if let l = c.lieu { LabeledContent("Lieu", value: l) }
                LabeledContent("Début", value: c.start.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Durée", value: "\(Int(c.end.timeIntervalSince(c.start) / 60)) min")
                LabeledContent("Énergie", value: "\(fr(c.kwh)) kWh")
                LabeledContent("SOC", value: "\(fr(c.socStart, 0)) → \(fr(c.socEnd, 0)) %")
                LabeledContent("Puissance maxi", value: "\(fr(c.maxKw, 0)) kW")
                LabeledContent("Coût estimé", value: euros(c.kwh * prix))
                if let la = c.lat, let lo = c.lon {
                    Button {
                        let it = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: la, longitude: lo)))
                        it.name = c.lieu ?? "Recharge"; it.openInMaps()
                    } label: { Label("Ouvrir dans Plans", systemImage: "map") }
                }
            }
        }.konaRows() }
        .navigationTitle("Recharge")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChargeRow: View {
    let c: Charge
    let prix: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(c.start.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                Spacer()
                Text(euros(c.kwh * prix)).font(.subheadline.weight(.semibold))
            }
            if let l = c.lieu { Text(l).font(.subheadline) }
            Text("\(fr(c.socStart, 0)) → \(fr(c.socEnd, 0)) % · \(fr(c.kwh)) kWh · maxi \(fr(c.maxKw, 0)) kW · \(Int(c.end.timeIntervalSince(c.start) / 60)) min")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct LogView: View {
    @EnvironmentObject var st: Store
    @State private var confirmer = false

    var body: some View {
        List(st.log.reversed()) { e in
            VStack(alignment: .leading, spacing: 2) {
                Text(e.text).font(.subheadline)
                Text(e.date.formatted(date: .abbreviated, time: .standard)).font(.caption2).foregroundStyle(.secondary)
            }
            .konaRows()
        }
        .overlay {
            if st.log.isEmpty {
                ContentUnavailableView("Journal vide", systemImage: "list.bullet.rectangle.portrait",
                                       description: Text("Les prochains événements du relais s'afficheront ici."))
            }
        }
        .navigationTitle("Journal")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: st.log.map { "\($0.date.formatted(date: .numeric, time: .standard))  \($0.text)" }.joined(separator: "\n")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(st.log.isEmpty)
                Button(role: .destructive) { confirmer = true } label: { Image(systemName: "trash") }
                    .disabled(st.log.isEmpty)
                    .accessibilityLabel("Vider le journal")
            }
        }
        .confirmationDialog("Vider le journal ?", isPresented: $confirmer, titleVisibility: .visible) {
            Button("Effacer les \(st.log.count) événements", role: .destructive) {
                withAnimation { st.log.removeAll() }
                st.save()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les trajets, recharges et l'emplacement enregistrés ne sont pas touchés.")
        }
    }
}
