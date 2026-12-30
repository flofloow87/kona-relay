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

/// Fond du widget : les deux voitures face à face, éclairées par derrière (la C3 est noire), puis assombries sous les chiffres.
/// Positions en fraction du widget. C3Photo.png : image de la C3 donnée par Citroën, détourée.
struct FondVoitures: View {
    let famille: WidgetFamily

    private static let kona = UIImage(named: "KonaPhotoWidget") ?? UIImage(named: "KonaPhoto")     // photo réduite dans l'extension, grande dans l'app
    private static let c3 = UIImage(named: "C3Photo")

    var body: some View {
        GeometryReader { g in
            let l = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [.kBg2, .kBg1], startPoint: .top, endPoint: .bottom)
                switch famille {
                case .systemMedium:
                    lueur(l * 0.58, h * 0.92).position(x: l * 0.25, y: h * 0.36)
                    lueur(l * 0.58, h * 0.92).position(x: l * 0.75, y: h * 0.36)
                    photo(Self.kona, l * 0.434).position(x: l * 0.255, y: h * 0.374)
                    photo(Self.c3, l * 0.505).position(x: l * 0.742, y: h * 0.40)
                    voile([(0.35, 0), (0, 0.22), (0, 0.34), (0.78, 0.66), (0.92, 1)], .top, .bottom)
                case .systemSmall:
                    lueur(l * 0.94, h * 0.54).position(x: l * 0.70, y: h * 0.26)
                    lueur(l * 0.94, h * 0.54).position(x: l * 0.70, y: h * 0.76)
                    photo(Self.kona, l * 0.66).position(x: l * 0.694, y: h * 0.258)
                    photo(Self.c3, l * 0.80).position(x: l * 0.688, y: h * 0.748)
                    voile([(0.85, 0.18), (0, 0.68)], .leading, .trailing)
                default:
                    EmptyView()
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func lueur(_ l: CGFloat, _ h: CGFloat) -> some View {
        let c = Color(red: 0.59, green: 0.75, blue: 0.80)
        return EllipticalGradient(colors: [c.opacity(0.6), c.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: l, height: h)
    }
    @ViewBuilder private func photo(_ i: UIImage?, _ l: CGFloat) -> some View {
        if let i { Image(uiImage: i).resizable().scaledToFit().frame(width: l) }
    }
    /// Dégradé sombre : (opacité, position)
    private func voile(_ s: [(Double, CGFloat)], _ a: UnitPoint, _ z: UnitPoint) -> some View {
        LinearGradient(stops: s.map { Gradient.Stop(color: Color.kBg1.opacity($0.0), location: $0.1) }, startPoint: a, endPoint: z)
    }
}

struct VoituresVue: View {
    let v: Voitures
    let famille: WidgetFamily
    var now = Date()

    private static let clair = Color.white.opacity(0.78), pale = Color.white.opacity(0.62)      // textes posés sur les photos

    var body: some View {
        if let s = v.souci {
            message(s)
        } else {
            voitures
        }
    }

    /// Widget jamais rempli : la raison, là où la photo laisse la place
    private func message(_ s: String) -> some View {
        let petit = famille == .systemSmall
        let place: Alignment = petit ? .leading : famille == .systemMedium ? .bottom : .center
        let police: Font = famille == .accessoryRectangular ? .caption : .footnote.weight(.semibold)
        return Text(s).font(police).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 3)
            .multilineTextAlignment(petit ? .leading : .center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place)
    }

    @ViewBuilder private var voitures: some View {
        switch famille {
        case .accessoryInline:
            Text("Kona \(pct(v.kona)) · C3 \(pct(v.c3))")
        case .accessoryRectangular:
            VStack(spacing: 8) { ligne("Kona", v.kona); ligne("C3", v.c3) }
        case .systemMedium:
            HStack(spacing: 22) { moyen("Kona", v.kona); moyen("C3", v.c3) }
        default:
            VStack(spacing: 0) {
                petit("Kona", v.kona)
                Spacer(minLength: 4)
                petit("C3", v.c3)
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

    /// Format moyen : nom et heure du relevé (éclair en charge), la voiture, niveau, kilomètres restants, barre
    private func moyen(_ nom: String, _ x: Voiture) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) { titre(nom); Spacer(minLength: 4); releve(x) }
            Spacer(minLength: 0)
            niveau(x, 42, .white)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(x.km.map { "\($0) km" } ?? " ").fontWeight(.semibold).foregroundStyle(.white)
                if x.km != nil { Text("restants").foregroundStyle(Self.pale) }
            }
            .font(.system(size: 15, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            barre(x).frame(height: 7).padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dit(nom, x))
    }

    /// Petit format : tout à gauche, la voiture à droite. Pas de place pour la barre : le niveau passe au rouge sous 20 %.
    private func petit(_ nom: String, _ x: Voiture) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) { titre(nom); releve(x) }
            niveau(x, 30, (x.soc ?? 100) < 20 ? .kRed : .white)
            Text(x.km.map { "\($0) km" } ?? " ").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dit(nom, x))
    }

    private func titre(_ nom: String) -> some View {
        Text(nom.uppercased()).font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Self.clair).shadow(color: .black.opacity(0.6), radius: 2)
    }
    @ViewBuilder private func releve(_ x: Voiture) -> some View {
        if x.charge {
            Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(Color.kTeal).shadow(color: .black.opacity(0.6), radius: 2)
        } else {
            Text(Voitures.quand(x.date, a: now)).font(.caption2).monospacedDigit().foregroundStyle(Self.clair).shadow(color: .black.opacity(0.6), radius: 2)
        }
    }
    private func niveau(_ x: Voiture, _ taille: CGFloat, _ c: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(x.soc.map { "\(Int($0.rounded()))" } ?? "—").font(.system(size: taille, weight: .semibold, design: .rounded)).foregroundStyle(c)
            Text("%").font(.system(size: taille * 0.45, weight: .medium, design: .rounded)).foregroundStyle(Self.pale)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .shadow(color: .black.opacity(0.45), radius: 4)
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
