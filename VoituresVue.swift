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
        if let k = WidgetState.load() { v.bluetooth(soc: k.soc, charge: k.charging, date: k.date) }
        v.perimer(a: Date())
        return v
    }

    static var fictif: Voitures {
        Voitures(kona: Voiture(soc: 74, charge: true, date: .now), c3: Voiture(soc: 96, charge: false, date: .now), recu: .now)
    }
}

struct VoituresVue: View {
    let v: Voitures
    let famille: WidgetFamily
    var now = Date()

    var body: some View {
        switch famille {
        case .accessoryInline:
            Text("Kona \(pct(v.kona)) · C3 \(pct(v.c3))")
        case .accessoryRectangular:
            VStack(spacing: 6) { ligne("Kona", v.kona); ligne("C3", v.c3) }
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
        "\(nom), " + (x.soc == nil ? "niveau inconnu" : pct(x)) + (x.charge ? ", en charge" : "")
    }

    /// Écran d'accueil : nom et heure du relevé (éclair en charge), niveau, barre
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
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            barre(x).frame(height: famille == .systemMedium ? 8 : 6).padding(.top, famille == .systemMedium ? 6 : 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dit(nom, x))
    }

    /// Écran verrouillé : une ligne par voiture
    private func ligne(_ nom: String, _ x: Voiture) -> some View {
        HStack(spacing: 6) {
            Text(nom).font(.caption.weight(.semibold)).frame(width: 34, alignment: .leading)
            barre(x).frame(height: 6)
            HStack(spacing: 1) {
                if x.charge { Image(systemName: "bolt.fill").font(.system(size: 9)) }
                Text(pct(x)).font(.caption.weight(.semibold)).monospacedDigit()
            }
            .fixedSize()
            .frame(width: 52, alignment: .trailing)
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
