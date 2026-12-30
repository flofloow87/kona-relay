import SwiftUI
import WidgetKit

// Widget « Voitures » : dessin et lecture de Home Assistant. Partagé avec l'app pour l'écran d'essai « widget ».

extension Voitures {
    static func load() -> Voitures {
        AppGroup.defaults.data(forKey: "voitures").flatMap { try? JSONDecoder().decode(Voitures.self, from: $0) } ?? Voitures()
    }
    private func save() { if let d = try? JSONEncoder().encode(self) { AppGroup.defaults.set(d, forKey: "voitures") } }

    /// Dossier de l'app sur Home Assistant, recopié par l'app pour que le widget lise etat.json tout seul
    static func partager(_ dossier: String?) {
        guard AppGroup.defaults.string(forKey: "haFolder") != dossier else { return }
        AppGroup.defaults.set(dossier, forKey: "haFolder")
        WidgetCenter.shared.reloadTimelines(ofKind: genre)
    }
    static let genre = "Voitures"

    static func actualiser() async -> Voitures {
        var v = load()
        if let base = AppGroup.defaults.string(forKey: "haFolder"),
           let u = URL(string: base + "etat.json?t=\(Int(Date().timeIntervalSince1970))"),
           let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)),
           (r as? HTTPURLResponse)?.statusCode == 200, v.lire(d, a: Date()) { v.save() }
        if let k = WidgetState.load() { v.bluetooth(soc: k.soc, km: k.range, charge: k.charging, date: k.date) }
        v.perimer(a: Date())
        return v
    }

    static var fictif: Voitures {
        Voitures(kona: Voiture(soc: 74, km: 305, charge: true, date: .now), c3: Voiture(soc: 96, km: 386, charge: false, date: .now), recu: .now)
    }

    /// Rien n'a jamais été lu : le widget dit pourquoi au lieu de rester vide
    var souci: String? {
        guard kona.soc == nil, c3.soc == nil else { return nil }
        if !AppGroup.permis(AppGroup.id) { return "Partage avec l'app refusé par iOS" }
        return AppGroup.defaults.string(forKey: "haFolder") == nil ? "Ouvre l'app Kona une fois" : "Home Assistant injoignable"
    }
}

struct VoituresVue: View {
    let v: Voitures
    let famille: WidgetFamily
    var now = Date()

    var body: some View {
        if let s = v.souci {
            Text(s).font(famille == .accessoryRectangular ? .caption : .footnote).foregroundStyle(Color.kSub).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            voitures
        }
    }

    @ViewBuilder private var voitures: some View {
        switch famille {
        case .accessoryInline:
            Text("Kona \(pct(v.kona)) · C3 \(pct(v.c3))")
        case .accessoryRectangular:
            VStack(spacing: 8) { ligne("Kona", v.kona); ligne("C3", v.c3) }
        case .systemMedium:
            HStack(spacing: 22) { bloc("Kona", v.kona, taille: 50); bloc("C3", v.c3, taille: 50) }
        default:
            VStack(spacing: 0) {
                bloc("Kona", v.kona, taille: 30)
                Spacer(minLength: 6)
                bloc("C3", v.c3, taille: 30)
            }
        }
    }

    private func pct(_ x: Voiture) -> String { x.soc.map { "\(Int($0.rounded())) %" } ?? "—" }
    private func dit(_ nom: String, _ x: Voiture) -> String {
        var l = [nom, x.soc == nil ? "niveau inconnu" : pct(x)]
        if let km = x.km { l.append("\(km) kilomètres restants") }
        if x.charge { l.append("en charge") }
        return l.joined(separator: ", ")
    }

    /// Écran d'accueil : nom et heure du relevé (éclair en charge), niveau, kilomètres restants, barre
    private func bloc(_ nom: String, _ x: Voiture, taille: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(nom.uppercased()).font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Color.kSub)
                Spacer(minLength: 4)
                if x.charge {
                    Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(Color.kTeal)
                } else {
                    Text(Voitures.quand(x.date, a: now)).font(.caption2).monospacedDigit().foregroundStyle(Color.kSub)
                }
            }
            if famille == .systemMedium { Spacer(minLength: 0) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(x.soc.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(.system(size: taille, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                Text("%").font(.system(size: taille * 0.45, weight: .medium, design: .rounded)).foregroundStyle(Color.kSub)
                if famille != .systemMedium, let km = x.km {
                    Spacer(minLength: 4)
                    Text("\(km) km").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            if famille == .systemMedium {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(x.km.map { "\($0) km" } ?? " ").fontWeight(.semibold).foregroundStyle(.white)
                    if x.km != nil { Text("restants").foregroundStyle(Color.kSub) }
                }
                .font(.system(size: 15, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            }
            barre(x).frame(height: famille == .systemMedium ? 8 : 6).padding(.top, famille == .systemMedium ? 6 : 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dit(nom, x))
    }

    /// Écran verrouillé : nom, kilomètres restants et niveau sur une ligne, barre dessous
    private func ligne(_ nom: String, _ x: Voiture) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(nom).fontWeight(.semibold)
                if x.charge { Image(systemName: "bolt.fill").font(.system(size: 9)) }
                Spacer(minLength: 2)
                if let km = x.km { Text("\(km) km") }
                Text(pct(x)).fontWeight(.semibold)
            }
            .font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            barre(x).frame(height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dit(nom, x))
    }

    private func barre(_ x: Voiture) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                if let s = x.soc {
                    Capsule().fill(Color.soc(s)).frame(width: max(g.size.height, g.size.width * CGFloat(max(0, min(1, s / 100)))))
                }
            }
        }
    }
}
