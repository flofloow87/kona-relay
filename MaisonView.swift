import SwiftUI
import WebKit

// MARK: - Racine : mode Maison (au lancement) ou Voiture (l'app Kona), même place dans la barre d'onglets

enum ModeApp { case maison, voiture }

struct RacineView: View {
    @StateObject private var maison = MaisonEngine.shared
    @State private var mode: ModeApp = .maison
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ZStack {
            // les deux modes restent montés : la page Maison et l'état de la Kona ne repartent pas de zéro
            ContentView(versMaison: { aller(.maison) })
                .opacity(mode == .voiture ? 1 : 0)
                .scaleEffect(mode == .voiture || reduce ? 1 : 1.04)
                .allowsHitTesting(mode == .voiture)
                .accessibilityHidden(mode != .voiture)
            MaisonView(versVoiture: { aller(.voiture) })
                .opacity(mode == .maison ? 1 : 0)
                .scaleEffect(mode == .maison || reduce ? 1 : 0.96)
                .allowsHitTesting(mode == .maison)
                .accessibilityHidden(mode != .maison)
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: mode == .maison)
        .onChange(of: maison.versVoiture) { _, _ in aller(.voiture) }
        .onChange(of: phase, initial: true) { _, p in maison.phase(p) }
        .onOpenURL { BLERelay.shared.applyConfig($0) }
    }

    private func aller(_ m: ModeApp) {
        guard m != mode else { return }
        withAnimation(reduce ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15)) { mode = m }
    }
}

// MARK: - Mode Maison

struct MaisonView: View {
    @ObservedObject var m = MaisonEngine.shared
    let versVoiture: () -> Void
    @State private var barre: CGFloat = 76
    @State private var reglages = false
    @State private var horsLigneVisible = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // page visible dès qu'elle a de quoi s'afficher (cache), sinon une fois connectée
                let web = m.pret && (!m.vide || m.etat == .connecte) && m.etat != .sansJeton
                Color(red: 0.067, green: 0.067, blue: 0.067).ignoresSafeArea()
                MaisonWeb().ignoresSafeArea().opacity(web ? 1 : 0)
                if m.etat == .sansJeton || (m.etat == .jetonRefuse && m.vide) {
                    connexionHA
                } else if !web {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text(m.etat == .horsLigne ? "Home Assistant injoignable…" : "Connexion à Home Assistant…")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay(alignment: .top) {
                if horsLigneVisible && !m.vide {
                    Label(m.etat == .jetonRefuse ? "Jeton refusé" : "Hors ligne · données en cache",
                          systemImage: m.etat == .jetonRefuse ? "key.slash" : "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .onTapGesture { if m.etat == .jetonRefuse { reglages = true } else { m.connecter() } }
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 12) {
                    if let t = m.toast {
                        Text(t).font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
                            .padding(.horizontal, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
                    }
                    if !m.sheet {
                        MaisonTabBar(tabs: m.tabs.isEmpty ? MaisonTabBar.defaut : m.tabs, sel: m.current, badges: m.badges,
                                     reglages: { reglages = true }) { t in
                            if t.voiture { versVoiture() } else { m.choisir(t) }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barre = $0 }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.35, bounce: 0.2), value: m.sheet)
            }
            .onAppear { envoyerMarges(geo) }
            .onChange(of: barre) { _, _ in envoyerMarges(geo) }
            .onChange(of: geo.safeAreaInsets) { _, _ in envoyerMarges(geo) }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .task(id: m.etat) {
            // pastille « hors ligne » seulement si la coupure dure
            if m.etat == .connecte || m.etat == .sansJeton { withAnimation { horsLigneVisible = false }; return }
            guard m.etat == .horsLigne || m.etat == .jetonRefuse else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation(.spring(duration: 0.4)) { horsLigneVisible = true } }
        }
        .sheet(isPresented: $reglages) { MaisonReglages() }
    }

    private func envoyerMarges(_ geo: GeometryProxy) {
        m.insets(haut: geo.safeAreaInsets.top, bas: barre + geo.safeAreaInsets.bottom + 12)
    }

    private var connexionHA: some View {
        VStack(spacing: 18) {
            Image(systemName: "house.and.flag.fill")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.bottom, 4)
            Text(m.etat == .jetonRefuse ? "Jeton refusé" : "Connecter Home Assistant")
                .font(.title2.weight(.bold))
            Text("La maison s'affiche ici, comme le dashboard mobile : il faut l'adresse de Home Assistant et un jeton d'accès longue durée (profil HA → Sécurité).")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { reglages = true } label: {
                Label("Configurer", systemImage: "key.fill").font(.headline).frame(maxWidth: 260).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.25, green: 0.6, blue: 0.95))
            Button("Passer au mode Voiture", action: versVoiture).font(.subheadline)
        }
        .padding(32)
    }
}

/// Vue web de la maison (la même instance pour toute la vie de l'app)
struct MaisonWeb: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let c = UIView()
        c.backgroundColor = .clear
        let w = MaisonEngine.shared.webView
        w.removeFromSuperview()
        w.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(w)
        NSLayoutConstraint.activate([
            w.leadingAnchor.constraint(equalTo: c.leadingAnchor), w.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            w.topAnchor.constraint(equalTo: c.topAnchor), w.bottomAnchor.constraint(equalTo: c.bottomAnchor),
        ])
        return c
    }
    func updateUIView(_ v: UIView, context: Context) {}
}

// MARK: - Barre d'onglets Maison (même style que celle de la Kona)

struct MaisonTabBar: View {
    let tabs: [MaisonTab]
    let sel: String
    let badges: [String: Color]
    let reglages: () -> Void
    let choisir: (MaisonTab) -> Void
    @Namespace private var ns
    @State private var taps: [String: Int] = [:]

    /// Avant le premier chargement du dashboard
    static let defaut: [MaisonTab] = [
        MaisonTab(path: "accueil", title: "Accueil", icon: "mdi:home", voiture: false),
        MaisonTab(path: "voiture", title: "Voiture", icon: "mdi:car", voiture: true),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { t in
                Button {
                    taps[t.path, default: 0] += 1
                    choisir(t)
                } label: { item(t) }
                .buttonStyle(PressStyle(scale: 0.92))
                .accessibilityLabel(t.voiture ? "Passer au mode Voiture" : t.title)
                .accessibilityAddTraits(sel == t.path ? .isSelected : [])
                .contextMenu {
                    Button { reglages() } label: { Label("Réglages Maison", systemImage: "gearshape") }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Onglets de la maison")
        .padding(6)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 2)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: sel)
    }

    private func item(_ t: MaisonTab) -> some View {
        let on = sel == t.path && !t.voiture
        return VStack(spacing: 4) {
            Image(systemName: Self.symbole(t.icon, t.path))
                .font(.title3.weight(on ? .semibold : .regular))
                .symbolEffect(.bounce, value: taps[t.path, default: 0])
                .overlay(alignment: .topTrailing) {
                    if let c = badges[t.path] {
                        Circle().fill(c).frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
                            .offset(x: 6, y: -4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(height: 24)
            Text(t.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(on ? Color.white : Color.white.opacity(0.6))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background {
            if on {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
                    .matchedGeometryEffect(id: "pastille", in: ns)
            }
        }
        .contentShape(Rectangle())
        .animation(.snappy(duration: 0.3), value: sel)
        .animation(.spring(duration: 0.3), value: badges[t.path] != nil)
    }

    /// Icône MDI de la vue → symbole iOS équivalent
    static func symbole(_ mdi: String, _ path: String) -> String {
        let n = mdi.replacingOccurrences(of: "mdi:", with: "")
        let table: [(String, String)] = [
            ("home-lightning", "bolt.house"), ("home-city", "building.2"), ("office-building", "building.2"), ("city", "building.2"),
            ("apartment", "building.2"), ("domain", "building.2"),
            ("home", "house"), ("sofa", "sofa"), ("bed", "bed.double"), ("floor-plan", "square.split.2x2"),
            ("lightning", "bolt"), ("flash", "bolt"), ("solar", "sun.max"), ("battery", "battery.75percent"),
            ("car", "car"), ("server", "server.rack"), ("flask", "flask"), ("test-tube", "testtube.2"), ("chip", "cpu"),
            ("shield", "shield"), ("security", "shield"), ("cctv", "video"), ("camera", "video"), ("bell", "bell"),
            ("thermometer", "thermometer.medium"), ("thermostat", "thermometer.medium"), ("fire", "flame"), ("radiator", "heater.vertical"),
            ("water", "drop"), ("weather", "cloud.sun"), ("calendar", "calendar"), ("chart", "chart.xyaxis.line"),
            ("garage", "door.garage.closed"), ("gate", "door.left.hand.closed"), ("lightbulb", "lightbulb"), ("tree", "tree"),
            ("cog", "gearshape"), ("tune", "slider.horizontal.3"), ("account", "person"), ("robot", "cpu"),
        ]
        for (k, s) in table where n.contains(k) { return s }
        switch path {
        case "accueil": return "house"
        case "pieces": return "sofa"
        case "energie": return "bolt"
        case "lab": return "server.rack"
        case "voiture": return "car"
        default: return "square.grid.2x2"
        }
    }
}
