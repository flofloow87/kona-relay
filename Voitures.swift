import Foundation

// Widget « Voitures » : niveau de batterie et kilomètres restants de la Kona et de la C3. Calculs seuls (essayés par Essais/main.swift), sans SwiftUI.

/// Une voiture vue par le widget
struct Voiture: Codable, Equatable {
    var soc: Double?
    var km: Int?             // kilomètres restants
    var charge = false
    var date: Date?          // heure du relevé
}

/// Autonomie de la Kona : une seule source, Home Assistant (etat.json). L'app garde ses kilomètres par % pour suivre
/// le niveau lu en Bluetooth, et affiche donc les mêmes kilomètres que Home Assistant au même niveau.
struct Autonomie: Codable, Equatable {
    var soc: Double          // niveau et kilomètres d'un même relevé
    var km: Double
    var soh: Double?         // état de santé de la batterie (%)

    init?(soc: Double?, km: Double?, soh: Double? = nil) {
        guard let soc, let km, soc >= 1, soc <= 100, km > 0, km < 1000 else { return nil }   // trame vide : 0 %, 0 km
        self.soc = soc; self.km = km
        self.soh = soh.flatMap { $0 > 50 && $0 <= 100 ? $0 : nil }
    }

    func km(a niveau: Double?) -> Int? { niveau.map { Int(($0 * km / soc).rounded()) } }

    /// Énergie d'une batterie pleine (kWh) : 64 neuve, moins l'usure
    static func pleine(_ soh: Double?) -> Double { 64 * (soh ?? 100) / 100 }
}

/// Les deux voitures, gardées dans le groupe d'apps : sans réseau, le widget montre le dernier relevé et son heure
struct Voitures: Codable, Equatable {
    var kona = Voiture()
    var c3 = Voiture()
    var recu: Date?          // dernière lecture réussie de Home Assistant

    /// Partie utile d'etat.json (Node-RED, onglet Voiture)
    private struct Etat: Decodable {
        struct C3: Decodable { var soc: Double?; var km: Double?; var charge: Bool?; var date: String? }
        var lecture: String?
        var soc: Double?; var socBms: Double?; var autonomie: Double?; var charging: Bool?
        var c3: C3?
    }

    /// Lit etat.json. Une voiture sans niveau garde son dernier relevé. Renvoie faux si le fichier est illisible.
    mutating func lire(_ d: Data, a now: Date) -> Bool {
        guard let e = try? JSONDecoder().decode(Etat.self, from: d) else { return false }
        if let s = e.soc ?? e.socBms { kona = Voiture(soc: s, km: Self.km(e.autonomie), charge: e.charging ?? false, date: Self.date(e.lecture)) } else { kona.charge = false }
        if let s = e.c3?.soc { c3 = Voiture(soc: s, km: Self.km(e.c3?.km), charge: e.c3?.charge ?? false, date: Self.date(e.c3?.date)) } else { c3.charge = false }
        recu = now
        return true
    }

    /// Lecture Bluetooth de la Kona (en roulant) : retenue si elle est plus récente que celle de Home Assistant
    mutating func bluetooth(soc: Double?, km: Int?, charge: Bool, date: Date) {
        guard let soc, date > kona.date ?? .distantPast else { return }
        kona = Voiture(soc: soc, km: km, charge: charge, date: date)
    }

    /// Sans nouvelles de Home Assistant depuis une heure, on ne dit plus qu'une voiture charge
    mutating func perimer(a now: Date) {
        if now.timeIntervalSince(recu ?? .distantPast) > 3600 { c3.charge = false }
        if now.timeIntervalSince(max(recu ?? .distantPast, kona.date ?? .distantPast)) > 3600 { kona.charge = false }
    }

    private static func km(_ x: Double?) -> Int? { x.flatMap { $0 >= 0 && $0 < 2000 ? Int($0.rounded()) : nil } }

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// Heure du relevé : « 21:01 » aujourd'hui, « hier », puis « 27 déc. »
    static func quand(_ d: Date?, a now: Date) -> String {
        guard let d else { return "" }
        let c = Calendar.current, f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        if c.isDate(d, inSameDayAs: now) { f.dateFormat = "HH:mm"; return f.string(from: d) }
        if let h = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: h) { return "hier" }
        f.dateFormat = "d MMM"
        return f.string(from: d)
    }
}
