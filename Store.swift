import CoreLocation
import Foundation

struct GeoPt: Codable { var lat: Double; var lon: Double; var kw: Double?; var s: Int? }      // s : secondes depuis le départ (absent avant décembre 2026)
struct TripSample: Codable { var s: Int; var kw: Double; var soc: Double?; var kmh: Int? }      // s : secondes depuis le départ
struct ChargeSample: Codable { var s: Int; var kw: Double; var soc: Double? }

struct Trip: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var odoStart: Int?
    var odoEnd: Int?
    var kwh = 0.0                 // énergie nette : déchargée - récupérée
    var socStart: Double?
    var socEnd: Double?
    var maxKmh = 0
    var pts: [GeoPt] = []
    var samples: [TripSample]?
    var km: Double? { if let a = odoStart, let b = odoEnd, b >= a { return Double(b - a) }; return nil }
    var conso: Double? { guard let k = km, k >= 1, kwh > 0 else { return nil }; return kwh / k * 100 }
    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

struct Charge: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var socStart: Double?
    var socEnd: Double?
    var kwh = 0.0
    var maxKw = 0.0
    var lat: Double?
    var lon: Double?
    var lieu: String?
    var samples: [ChargeSample]?
}

struct Parking: Codable { var lat: Double; var lon: Double; var date: Date }
struct LogEntry: Codable, Identifiable { var id = UUID(); var date = Date(); var text: String }

/// Historique local de l'app : trajets (tracé GPS), recharges hors maison, stationnement, journal
final class Store: ObservableObject {
    static let shared = Store()
    @Published var trips: [Trip] = []
    @Published var charges: [Charge] = []
    @Published var parking: Parking?
    @Published var log: [LogEntry] = []
    @Published var curTrip: Trip?
    @Published var curCharge: Charge?
    @Published private(set) var autonomieHA: Autonomie?      // dernier calcul de Home Assistant, gardé pour la route

    private struct Saved: Codable { var trips: [Trip]; var charges: [Charge]; var parking: Parking?; var log: [LogEntry] }
    private var cedStart: Double?, cecStart: Double?, cecCharge: Double?
    private var lastPt: CLLocation?
    private var pSince: Date?
    private var kwhBase = 0.0
    private var notChg = 0
    private var lastKw: Double?
    private var unsaved = 0
    private let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kona.json")

    // Trajet et recharge en cours, avec les compteurs de départ : relus si iOS ferme l'app en route
    private struct EnCours: Codable { var trip: Trip?; var charge: Charge?; var ced: Double?; var cec: Double?; var cecCharge: Double?; var kwhBase: Double; var date: Date }
    private let urlCours = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("encours.json")
    private var lastCours = Date.distantPast
    private var recu = false                       // une lecture de la voiture est arrivée depuis le lancement

    init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            trips = s.trips; charges = s.charges; parking = s.parking; log = s.log
        }
        autonomieHA = UserDefaults.standard.data(forKey: "autonomieHA").flatMap { try? JSONDecoder().decode(Autonomie.self, from: $0) }
    }

    func save() {
        unsaved = 0
        let s = Saved(trips: trips, charges: charges, parking: parking, log: log)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
    }

    /// Écrit le trajet / la recharge en cours, toutes les 30 s au plus ; efface le fichier quand il n'y a plus rien en cours
    private func saveCours(force: Bool = false) {
        guard curTrip != nil || curCharge != nil else {
            if force { try? FileManager.default.removeItem(at: urlCours); lastCours = .distantPast }
            return
        }
        guard force || Date().timeIntervalSince(lastCours) > 30 else { return }
        lastCours = Date()
        let e = EnCours(trip: curTrip, charge: curCharge, ced: cedStart, cec: cecStart, cecCharge: cecCharge, kwhBase: kwhBase, date: Date())
        if let d = try? JSONEncoder().encode(e) { try? d.write(to: urlCours, options: .atomic) }
    }

    /// Au lancement (AppDelegate). Moins de 15 min : le trajet continue, terminé 3 min plus tard si la voiture ne répond pas.
    /// Plus ancien : rangé dans l'historique tel qu'il était.
    func reprendre() {
        guard curTrip == nil, curCharge == nil, let d = try? Data(contentsOf: urlCours) else { return }
        guard let e = try? JSONDecoder().decode(EnCours.self, from: d) else { try? FileManager.default.removeItem(at: urlCours); return }
        curTrip = e.trip; curCharge = e.charge
        // trajet repris après une coupure Bluetooth : l'ancienne version peut encore être dans l'historique
        trips.removeAll { $0.id == e.trip?.id }; charges.removeAll { $0.id == e.charge?.id }
        cedStart = e.ced; cecStart = e.cec; cecCharge = e.cecCharge; kwhBase = e.kwhBase
        if Date().timeIntervalSince(e.date) > 900 { terminerReprise(); return }
        note("Reprise après fermeture de l'app par iOS")
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            if let self, !self.recu { self.terminerReprise() }
        }
    }
    private func terminerReprise() {
        if curTrip != nil { finishTrip(nil, date: curTrip?.end) }
        if curCharge != nil { finishCharge(prevenir: false) }
        saveCours(force: true)
    }

    func note(_ t: String) {
        log.append(LogEntry(text: t))
        if log.count > 400 { log.removeFirst(log.count - 400) }
        unsaved += 1
        if unsaved >= 5 { save() }
    }

    // MARK: Conso et autonomie : conso des ~300 derniers km parcourus
    var conso: Double {
        var km = 0.0, kwh = 0.0
        for t in trips {
            guard let k = t.km, k >= 2, t.kwh > 0 else { continue }
            km += k; kwh += t.kwh
            if km >= 300 { break }
        }
        if km >= 20 { return kwh / km * 100 }
        let d = UserDefaults.standard.double(forKey: "consoDefaut")
        return d > 0 ? d : 15.5
    }

    /// Kilomètres restants, partout dans l'app et les widgets : le calcul de Home Assistant.
    /// Celui de l'app ne sert que si Home Assistant n'a encore jamais répondu.
    func range(_ soc: Double?) -> Int? {
        if let a = autonomieHA { return a.km(a: soc) }
        return soc.flatMap { s in autonomiePleine(conso).map { Int(s / 100 * Double($0)) } }
    }

    /// Kilomètres d'une batterie pleine à cette conso (kWh/100 km), usure comprise
    func autonomiePleine(_ c: Double) -> Int? { c > 0 ? Int(Autonomie.pleine(autonomieHA?.soh) / c * 100) : nil }

    func recevoir(_ a: Autonomie?) {
        guard let a, a != autonomieHA else { return }
        autonomieHA = a
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: "autonomieHA") }
    }

    // MARK: Détection des trajets et recharges
    func feed(_ k: KonaData, loc: CLLocation?) {
        lastKw = k.kw; recu = true
        defer { saveCours() }
        let moving = ["D", "R", "N"].contains(k.gear ?? "")
        let soc = k.soc ?? k.socBms
        if moving {
            if curTrip == nil {
                if let last = trips.first, Date().timeIntervalSince(last.end) < 300 {   // coupure Bluetooth : on reprend
                    trips.removeFirst(); curTrip = last; kwhBase = last.kwh
                    note("Reprise du trajet")
                } else {
                    curTrip = Trip(start: Date(), end: Date(), odoStart: k.odo, socStart: soc); kwhBase = 0
                    note("Début de trajet")
                }
                cedStart = k.ced; cecStart = k.cec; lastPt = nil
            }
            pSince = nil
        } else if curTrip != nil {
            if pSince == nil { pSince = Date() }
            if let p = pSince, Date().timeIntervalSince(p) > 120 { finishTrip(loc) }
        }
        if var t = curTrip {
            t.end = Date()
            if let o = k.odo { t.odoEnd = o; if t.odoStart == nil { t.odoStart = o } }
            if let s = soc { t.socEnd = s }
            if let d = k.ced, let c = k.cec, let d0 = cedStart, let c0 = cecStart { t.kwh = kwhBase + max(0, (d - d0) - (c - c0)) }
            if let v = k.speed { t.maxKmh = max(t.maxKmh, v) }
            var sm = t.samples ?? []
            let s = Int(Date().timeIntervalSince(t.start))
            if sm.last.map({ s - $0.s >= 9 }) ?? true {          // cadence rapide en roulant : un point toutes les 9 s au plus
                sm.append(TripSample(s: s, kw: k.kw ?? 0, soc: soc, kmh: k.speed))
                if sm.count > 2000 { sm.removeFirst() }
                t.samples = sm
            }
            curTrip = t
        }
        if k.charging {
            notChg = 0
            if curCharge == nil {
                curCharge = Charge(start: Date(), end: Date(), socStart: soc, lat: loc?.coordinate.latitude, lon: loc?.coordinate.longitude)
                cecCharge = k.cec
                note("Début de recharge")
            }
            if var c = curCharge {
                c.end = Date(); c.socEnd = soc
                if let e = k.cec, let e0 = cecCharge { c.kwh = max(0, e - e0) }
                c.maxKw = max(c.maxKw, abs(k.kw ?? 0))
                if c.lat == nil, let l = loc { c.lat = l.coordinate.latitude; c.lon = l.coordinate.longitude }
                var sm = c.samples ?? []
                sm.append(ChargeSample(s: Int(Date().timeIntervalSince(c.start)), kw: abs(k.kw ?? 0), soc: soc))
                if sm.count > 1500 { sm.removeFirst() }
                c.samples = sm
                curCharge = c
            }
        } else if curCharge != nil {
            notChg += 1
            if notChg >= 2 { finishCharge() }
        }
    }

    /// Fusionne une sauvegarde (par identifiant), renvoie le nombre d'éléments ajoutés
    func merge(trips t: [Trip], charges c: [Charge]) -> Int {
        let ti = Set(trips.map(\.id)), ci = Set(charges.map(\.id))
        let nt = t.filter { !ti.contains($0.id) }, nc = c.filter { !ci.contains($0.id) }
        trips += nt; charges += nc
        trips.sort { $0.start > $1.start }; charges.sort { $0.start > $1.start }
        save()
        return nt.count + nc.count
    }

    func addPoint(_ l: CLLocation) {
        guard var t = curTrip, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 50 else { return }
        if let p = lastPt, l.distance(from: p) < 40 { return }
        lastPt = l
        t.pts.append(GeoPt(lat: l.coordinate.latitude, lon: l.coordinate.longitude, kw: lastKw, s: Int(l.timestamp.timeIntervalSince(t.start))))
        if t.pts.count > 3000 { t.pts.removeFirst() }
        curTrip = t
        saveCours()
    }

    func disconnected(_ loc: CLLocation?) {
        if curTrip != nil { finishTrip(loc) }
        if curCharge != nil { finishCharge() }
    }

    private func finishTrip(_ loc: CLLocation?, date: Date? = nil) {
        guard let t = curTrip else { return }
        curTrip = nil; pSince = nil
        saveCours(force: true)
        if (t.km ?? 0) >= 0.5 || t.minutes >= 2 {
            trips.insert(t, at: 0)
            if trips.count > 300 { trips.removeLast() }
            note("Fin de trajet : \(Int(t.km ?? 0)) km, \(String(format: "%.1f", t.kwh)) kWh")
            BLERelay.shared.backup(trip: t)
        }
        let p = loc ?? lastPt
        if let p { parking = Parking(lat: p.coordinate.latitude, lon: p.coordinate.longitude, date: date ?? Date()) }
        else if let g = t.pts.last { parking = Parking(lat: g.lat, lon: g.lon, date: date ?? Date()) }
        save()
    }

    private func finishCharge(prevenir: Bool = true) {
        guard let c = curCharge else { return }
        curCharge = nil; notChg = 0
        saveCours(force: true)
        guard c.kwh >= 0.3 || c.end.timeIntervalSince(c.start) > 300 else { return }
        charges.insert(c, at: 0)
        if charges.count > 200 { charges.removeLast() }
        note("Fin de recharge : \(String(format: "%.1f", c.kwh)) kWh")
        save()
        BLERelay.shared.backup(charge: c)
        if prevenir { BLERelay.shared.notify("+\(fr(c.kwh)) kWh en \(Int(c.end.timeIntervalSince(c.start) / 60)) min, SOC \(fr(c.socStart, 0)) → \(fr(c.socEnd, 0)) %",
                               title: "🔌 Recharge terminée", id: "charge") }
        if let la = c.lat, let lo = c.lon {
            let id = c.id
            CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: la, longitude: lo)) { pm, _ in
                guard let p = pm?.first else { return }
                let lieu = [p.name, p.locality].compactMap { $0 }.joined(separator: ", ")
                DispatchQueue.main.async {
                    if let i = self.charges.firstIndex(where: { $0.id == id }) {
                        self.charges[i].lieu = lieu; self.save()
                        BLERelay.shared.backup(charge: self.charges[i])
                    }
                }
            }
        }
    }
}
