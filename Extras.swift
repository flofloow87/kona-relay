import Charts
import PhotosUI
import SwiftUI

private func euros(_ v: Double?) -> String { String(format: "%.2f €", v ?? 0).replacingOccurrences(of: ".", with: ",") }

// MARK: - Origine de l'énergie d'une recharge maison (HC, HP, solaire, batterie maison)
struct MixBar: View {
    let c: HomeCharge
    var body: some View {
        let parts: [(String, Double, Color)] = [("HC", c.kwh_hc ?? 0, .kBlue), ("HP", c.kwh_hp ?? 0, .kRed),
                                                ("Solaire", c.kwh_solaire ?? 0, .kGold), ("Batterie", c.kwh_zendure ?? 0, .kTeal)]
        let tot = max(parts.map(\.1).reduce(0, +), 0.01)
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { g in
                HStack(spacing: 1) {
                    ForEach(parts.indices, id: \.self) { i in
                        if parts[i].1 > 0 { Rectangle().fill(parts[i].2).frame(width: g.size.width * parts[i].1 / tot) }
                    }
                }
            }
            .frame(height: 6).clipShape(Capsule())
            Text(parts.filter { $0.1 >= 0.05 }.map { "\($0.0) \(fr($0.1))" }.joined(separator: " · ") + " kWh")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 14. Comparer les bornes : puissance selon le niveau de charge
struct BornesView: View {
    @EnvironmentObject var st: Store
    private static let couleurs: [Color] = [.kTeal, .kBlue, .kGold, .kRed, .kViolet]

    private struct Pt { let soc: Double; let kw: Double }
    private struct Borne: Identifiable {
        let lieu: String; let n: Int; let maxKw: Double; let moyKw: Double?; let kwh: Double
        var id: String { lieu }
    }

    private var groupes: [String: [Charge]] {
        Dictionary(grouping: st.charges.filter { ($0.samples?.count ?? 0) >= 3 }) { $0.lieu ?? "Lieu inconnu" }
    }
    private static func borne(_ l: String, _ cs: [Charge]) -> Borne {
        let all: [ChargeSample] = cs.flatMap { $0.samples ?? [] }
        let pts: [ChargeSample] = all.filter { s in
            let soc: Double = s.soc ?? 0
            return soc >= 10 && soc <= 80 && s.kw > 0.5
        }
        let somme: Double = pts.map(\.kw).reduce(0, +)
        let moy: Double? = pts.isEmpty ? nil : somme / Double(pts.count)
        let maxKw: Double = cs.map(\.maxKw).max() ?? 0
        let kwh: Double = cs.map(\.kwh).reduce(0, +)
        return Borne(lieu: l, n: cs.count, maxKw: maxKw, moyKw: moy, kwh: kwh)
    }
    private var bornes: [Borne] {
        let l: [Borne] = groupes.map { Self.borne($0.key, $0.value) }
        return l.sorted { ($0.moyKw ?? 0) > ($1.moyKw ?? 0) }
    }
    /// Courbe moyenne par tranche de 5 % de SOC, pour les 5 lieux les plus utilisés
    private static func courbe(_ cs: [Charge]) -> [Pt] {
        let sm: [ChargeSample] = cs.flatMap { $0.samples ?? [] }.filter { $0.soc != nil && $0.kw > 0.5 }
        let parTranche: [Int: [ChargeSample]] = Dictionary(grouping: sm) { Int(($0.soc ?? 0) / 5) * 5 }
        return parTranche.keys.sorted().map { (k: Int) -> Pt in
            let v: [ChargeSample] = parTranche[k] ?? []
            let somme: Double = v.map(\.kw).reduce(0, +)
            return Pt(soc: Double(k) + 2.5, kw: somme / Double(max(v.count, 1)))
        }
    }
    private var courbes: [(lieu: String, pts: [Pt])] {
        let top = groupes.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(5)     // à égalité, ordre des noms : couleurs stables
        return top.map { (lieu: $0.key, pts: Self.courbe($0.value)) }
    }

    private func graphique(_ cs: [(lieu: String, pts: [Pt])]) -> some View {
        let maxi = cs.flatMap { $0.pts.map(\.kw) }.max() ?? 10
        let couleur = { (i: Int) in Self.couleurs[i % Self.couleurs.count] }
        return Graphique<Double, _>("Comparer les bornes", unite: "kW", domaine: 0...100, mini: 15, hauteur: 240,
                                    legende: cs.indices.map { Legende(nom: cs[$0].lieu, couleur: couleur($0)) },
                                    echelle: { _ in 0...(maxi * 1.1) },
                                    lire: { x in
                                        // tranche de 5 % sous le doigt, puissance de chaque lieu qui a une mesure dedans
                                        let k = min(max((x / 5).rounded(.down), 0), 19) * 5
                                        let l = cs.compactMap { c in c.pts.first { $0.soc == k + 2.5 }.map { "\(c.lieu) \(fr($0.kw, 0)) kW" } }
                                        return Lecture(x: k + 2.5, y: nil, valeur: "De \(Int(k)) à \(Int(k + 5)) %", titre: l.isEmpty ? "Pas de mesure à ce niveau" : l.joined(separator: " · "), couleur: .kSub)
                                    }) { _ in
            ForEach(cs.indices, id: \.self) { i in
                ForEach(cs[i].pts.indices, id: \.self) { j in
                    LineMark(x: .value("SOC", cs[i].pts[j].soc), y: .value("kW", cs[i].pts[j].kw), series: .value("Lieu", cs[i].lieu))
                        .foregroundStyle(couleur(i))
                        .interpolationMethod(.monotone)
                }
            }
        }
    }

    var body: some View {
        List { Group {
            if bornes.isEmpty {
                Text("Pas encore de recharge sur borne enregistrée avec sa courbe. Elles apparaîtront ici après tes prochaines recharges hors de la maison.")
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    graphique(courbes)
                } header: {
                    Text("Puissance selon le niveau de charge")
                } footer: {
                    Text("Moyenne de toutes les recharges de chaque lieu (5 lieux les plus utilisés).")
                }
                Section("Classement (puissance moyenne entre 10 et 80 %)") {
                    ForEach(bornes) { b in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(b.lieu).font(.headline).lineLimit(1)
                                Spacer()
                                Text(b.moyKw.map { "\(fr($0, 0)) kW" } ?? "—").font(.headline).foregroundStyle(Color.kTeal)
                            }
                            Text("\(b.n) recharge\(b.n > 1 ? "s" : "") · maxi \(fr(b.maxKw, 0)) kW · \(fr(b.kwh, 0)) kWh au total")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.konaRows() }
        .navigationTitle("Comparer les bornes")
    }
}

// MARK: - 18. Carnet d'entretien (factures en photo, kilométrage)
struct Entretien: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var titre = ""
    var km: Int?
    var cout: Double?
    var note = ""
    var photos: [String] = []
}

final class EntretienStore: ObservableObject {
    static let shared = EntretienStore()
    @Published var items: [Entretien] = []
    private let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("entretien", isDirectory: true)
    private var file: URL { dir.appendingPathComponent("carnet.json") }

    private init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let l = try? d.decode([Entretien].self, from: data) { items = l }
    }
    func save() {
        items.sort { $0.date > $1.date }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        if let d = try? e.encode(items) { try? d.write(to: file, options: .atomic) }
    }
    func upsert(_ x: Entretien) {
        if let i = items.firstIndex(where: { $0.id == x.id }) { items[i] = x } else { items.append(x) }
        save()
    }
    func delete(_ x: Entretien) {
        x.photos.forEach { try? FileManager.default.removeItem(at: dir.appendingPathComponent($0)) }
        items.removeAll { $0.id == x.id }; save()
    }
    func photoURL(_ n: String) -> URL { dir.appendingPathComponent(n) }
    func addPhoto(_ data: Data) -> String? {
        guard let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.7) else { return nil }
        let n = UUID().uuidString + ".jpg"
        return (try? jpg.write(to: photoURL(n))) != nil ? n : nil
    }
    func image(_ n: String) -> UIImage? { UIImage(contentsOfFile: photoURL(n).path) }
}

struct EntretienView: View {
    @StateObject private var s = EntretienStore.shared
    @State private var edit: Entretien?

    var body: some View {
        List { Group {
            if s.items.isEmpty {
                Text("Aucune intervention. Ajoute tes révisions, pneus, factures… avec une photo de la facture.").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(s.items) { x in
                        NavigationLink { EntretienDetail(x: x, edit: $edit).konaPage() } label: {
                            HStack(spacing: 12) {
                                if let p = x.photos.first, let img = s.image(p) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                                } else {
                                    Image(systemName: "wrench.and.screwdriver.fill").frame(width: 44, height: 44).foregroundStyle(Color.kGold)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x.titre.isEmpty ? "Intervention" : x.titre).font(.headline)
                                    Text(x.date.formatted(date: .abbreviated, time: .omitted) + (x.km.map { " · \($0) km" } ?? ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let c = x.cout { Text(euros(c)).font(.subheadline.weight(.semibold)) }
                            }
                        }
                    }
                    .onDelete { i in i.map { s.items[$0] }.forEach(s.delete) }
                } header: {
                    Text("\(s.items.count) interventions · \(euros(s.items.compactMap(\.cout).reduce(0, +)))")
                }
            }
        }.konaRows() }
        .navigationTitle("Carnet d'entretien")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { edit = Entretien(km: BLERelay.shared.data?.odo) } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $edit) { x in EntretienForm(x: x) }
    }
}

struct EntretienDetail: View {
    let x: Entretien
    @Binding var edit: Entretien?
    @State private var plein: String?
    @ObservedObject private var s = EntretienStore.shared
    var body: some View {
        let cur = s.items.first { $0.id == x.id } ?? x
        List { Group {
            Section {
                LabeledContent("Date", value: cur.date.formatted(date: .long, time: .omitted))
                if let k = cur.km { LabeledContent("Kilométrage", value: "\(k) km") }
                if let c = cur.cout { LabeledContent("Coût", value: euros(c)) }
                if !cur.note.isEmpty { Text(cur.note) }
            }
            if !cur.photos.isEmpty {
                Section("Factures et photos") {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(cur.photos, id: \.self) { p in
                                if let img = s.image(p) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 120, height: 160)
                                        .clipShape(RoundedRectangle(cornerRadius: 10)).onTapGesture { plein = p }
                                }
                            }
                        }
                    }
                }
            }
        }.konaRows() }
        .navigationTitle(cur.titre.isEmpty ? "Intervention" : cur.titre)
        .toolbar { Button("Modifier") { edit = cur } }
        .fullScreenCover(item: Binding(get: { plein.map { PhotoID(n: $0) } }, set: { plein = $0?.n })) { p in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let img = s.image(p.n) { Image(uiImage: img).resizable().scaledToFit() }
                Button { plein = nil } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white) }.padding()
            }
        }
    }
    private struct PhotoID: Identifiable { let n: String; var id: String { n } }
}

struct EntretienForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var x: Entretien
    @State private var sel: [PhotosPickerItem] = []
    @State private var km = ""
    @State private var cout = ""
    private let modeles = ["Révision", "Pneus", "Liquide de frein", "Filtre d'habitacle", "Batterie 12 V", "Essuie-glaces", "Contrôle technique", "Carrosserie"]

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Intitulé", text: $x.titre)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(modeles, id: \.self) { m in Button(m) { x.titre = m }.buttonStyle(.bordered).font(.caption) } }
                    }
                    DatePicker("Date", selection: $x.date, displayedComponents: .date)
                    TextField("Kilométrage", text: $km).keyboardType(.numberPad)
                    TextField("Coût (€)", text: $cout).keyboardType(.decimalPad)
                }
                Section("Notes") { TextField("Garage, détails…", text: $x.note, axis: .vertical).lineLimit(3...8) }
                Section("Factures et photos") {
                    PhotosPicker(selection: $sel, maxSelectionCount: 6, matching: .images) { Label("Ajouter des photos", systemImage: "photo.on.rectangle") }
                    if !x.photos.isEmpty { Text("\(x.photos.count) photo(s)").foregroundStyle(.secondary) }
                }
            }.konaRows() }
            .navigationTitle("Intervention")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        x.km = Int(km.filter(\.isNumber)); x.cout = Double(cout.replacingOccurrences(of: ",", with: "."))
                        EntretienStore.shared.upsert(x); dismiss()
                    }
                }
            }
            .onAppear { km = x.km.map(String.init) ?? ""; cout = x.cout.map { fr($0, 2) } ?? "" }
            .onChange(of: sel) { _, items in
                Task {
                    for it in items { if let d = try? await it.loadTransferable(type: Data.self), let n = EntretienStore.shared.addPhoto(d) { x.photos.append(n) } }
                    sel = []
                }
            }
        }
        .preferredColorScheme(Theme.scheme)
    }
}

// MARK: - 30. Ma Kona : identité, batterie, logiciels, codes défaut
private struct MaKonaFile: Decodable {
    struct Ecu: Decodable, Identifiable { var id: String; var nom: String; var version: String }
    struct Dtc: Decodable, Hashable { var code: String; var ecu: String }
    var fw: String?; var vin: String?; var ecus: [Ecu]; var invDate: String?; var dtc: [Dtc]; var dtcDate: String?
    var dtcLus: Int?; var dtcTotal: Int?; var dtcNonLus: [String]?      // calculateurs qui ont répondu au dernier contrôle
    var partiel: Bool { if let l = dtcLus, let t = dtcTotal { return l < t }; return false }
}
private struct SOHPts: Decodable { struct P: Decodable { var d: String; var soh: Double }; var hist: [P] }

struct MaKonaView: View {
    @EnvironmentObject var r: BLERelay
    @EnvironmentObject var st: Store
    @AppStorage("achat") private var achat = 0.0
    @AppStorage("achatKm") private var achatKm = 0
    @State private var f: MaKonaFile?
    @State private var soh: Double?

    private func date(_ s: String?) -> String {
        guard let s, let d = DateISO.lire(s) else { return "—" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        let odo = r.data?.odo
        List { Group {
            Section("Véhicule") {
                LabeledContent("Modèle", value: "Kona Electric 64 kWh")
                LabeledContent("VIN", value: (f?.vin).flatMap { $0.isEmpty ? nil : $0 } ?? "non lu par l'ESP32")
                LabeledContent("Kilométrage", value: odo.map { "\($0) km" } ?? "—")
                DatePicker("Date d'achat", selection: Binding(get: { achat > 0 ? Date(timeIntervalSince1970: achat) : Date() },
                                                              set: { achat = $0.timeIntervalSince1970 }), displayedComponents: .date)
                Stepper(value: $achatKm, in: 0...300_000, step: 500) { LabeledContent("Km à l'achat", value: "\(achatKm)") }
                if achat > 0, let o = odo, o > achatKm {
                    let ans = max(Date().timeIntervalSince1970 - achat, 86400 * 30) / (365.25 * 86400)
                    LabeledContent("Depuis l'achat", value: "\(o - achatKm) km · \(fr(Double(o - achatKm) / ans, 0)) km/an")
                }
            }
            Section("Batterie") {
                LabeledContent("État de santé (SOH)", value: soh.map { "\(fr($0)) %" } ?? "—")
                if let s = soh { LabeledContent("Capacité estimée", value: "\(fr(64 * s / 100)) kWh") }
                LabeledContent("12 V", value: (r.data?.v12d ?? r.data?.v12).map { "\(fr($0, 2)) V" } ?? "—")
                LabeledContent("Trajets enregistrés", value: "\(st.trips.count) · \(fr(st.conso)) kWh/100 km")
            }
            Section {
                LabeledContent("Firmware ESP32", value: f?.fw ?? "—")
                ForEach(f?.ecus ?? []) { e in LabeledContent(e.nom.prefix(1).uppercased() + e.nom.dropFirst(), value: e.version) }
            } header: { Text("Logiciels") } footer: {
                if let d = f?.invDate { Text("Inventaire du \(date(d)). Une mise à jour en concession est signalée par notification.") }
            }
            Section {
                if let l = f?.dtc, !l.isEmpty {
                    ForEach(l, id: \.self) { d in LabeledContent(d.code, value: d.ecu) }
                } else {
                    Label(f == nil ? "Chargement…" : f?.partiel == true ? "Aucun code sur les calculateurs lus" : "Aucun code défaut",
                          systemImage: f == nil ? "hourglass" : "checkmark.circle.fill")
                        .foregroundStyle(f == nil ? Color.secondary : Color.kTeal)
                }
                if let l = f?.dtcLus, let t = f?.dtcTotal { LabeledContent("Calculateurs lus", value: "\(l) sur \(t)") }
            } header: { Text("Codes défaut") } footer: {
                if let d = f?.dtcDate {
                    Text("Dernier contrôle le \(date(d))." + ((f?.dtcNonLus).flatMap { $0.isEmpty ? nil : " Pas de réponse : \($0.joined(separator: ", "))." } ?? ""))
                }
            }
        }.konaRows() }
        .navigationTitle("Ma Kona")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        f = await r.haJSON("ma_kona.json")
        if let s: SOHPts = await r.haJSON("soh.json") { soh = s.hist.last?.soh }
    }
}
