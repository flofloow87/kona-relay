import SwiftUI

/// Réglages du mode Maison, en feuille (depuis la maison) ou en page (Réglages de la Kona)
struct MaisonReglages: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            MaisonReglagesForm()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct MaisonReglagesForm: View {
    @ObservedObject private var m = MaisonEngine.shared
    @AppStorage("haLocal") private var local = ""
    @AppStorage("haExterne") private var externe = ""
    @State private var jeton = ""
    @State private var jetonEnregistre = MaisonEngine.jeton != nil
    @State private var confirmerVidage = false
    @State private var adressesModifiees = false

    var body: some View {
        Form {
            Section {
                LabeledContent("État") {
                    HStack(spacing: 6) {
                        Circle().fill(couleur).frame(width: 8, height: 8)
                        Text(etat).foregroundStyle(.secondary)
                    }
                }
                if m.etat == .connecte {
                    LabeledContent("Home Assistant", value: m.version)
                    LabeledContent("Par", value: m.via)
                }
            }
            Section {
                TextField("http://homeassistant.local:8123", text: $local)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(MaisonEngine.externeParDefaut.isEmpty ? "https://….ui.nabu.casa" : MaisonEngine.externeParDefaut, text: $externe)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Adresses")
            } footer: {
                Text("En WiFi, l'adresse locale est essayée d'abord, puis l'adresse Internet. Laissée vide, l'adresse Internet est celle des liens Home Assistant de la Kona.")
            }
            Section {
                SecureField(jetonEnregistre ? "Jeton enregistré ••••••" : "Coller le jeton", text: $jeton)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    Trousseau.ecrire("haToken", jeton.trimmingCharacters(in: .whitespacesAndNewlines))
                    jeton = ""
                    jetonEnregistre = MaisonEngine.jeton != nil
                    m.reglagesModifies()
                } label: { Label("Enregistrer le jeton", systemImage: "key.fill") }
                .disabled(jeton.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
                if jetonEnregistre {
                    Button(role: .destructive) {
                        Trousseau.ecrire("haToken", nil)
                        jetonEnregistre = false
                        m.reglagesModifies()
                    } label: { Label("Oublier le jeton", systemImage: "key.slash") }
                }
            } header: {
                Text("Jeton d'accès")
            } footer: {
                Text("Home Assistant → profil → Sécurité → Jetons d'accès longue durée. Rangé dans le trousseau de l'iPhone, jamais affiché.")
            }
            Section {
                Button { m.reglagesModifies() } label: { Label("Se reconnecter", systemImage: "arrow.clockwise") }
                Button { m.recharger() } label: { Label("Recharger la maison", systemImage: "arrow.triangle.2.circlepath") }
                Button(role: .destructive) { confirmerVidage = true } label: { Label("Vider le cache Maison", systemImage: "trash") }
                    .confirmationDialog("Le dashboard, les cartes et les états seront retéléchargés.", isPresented: $confirmerVidage, titleVisibility: .visible) {
                        Button("Vider le cache", role: .destructive) { m.recharger(viderCache: true) }
                    }
                NavigationLink { MaisonJournal() } label: { Label("Journal", systemImage: "list.bullet.rectangle") }
            } footer: {
                Text("Cache : \(ByteCountFormatter.string(fromByteCount: Int64(m.store.taille), countStyle: .file))")
            }
        }
        .navigationTitle("Maison")
        .navigationBarTitleDisplayMode(.inline)
        // reconnexion à la fin de la saisie, pas à chaque lettre
        .onChange(of: local) { _, _ in adressesModifiees = true }
        .onChange(of: externe) { _, _ in adressesModifiees = true }
        .onSubmit { if adressesModifiees { adressesModifiees = false; m.reglagesModifies() } }
        .onDisappear { if adressesModifiees { adressesModifiees = false; m.reglagesModifies() } }
    }

    private var etat: String {
        switch m.etat {
        case .connecte: "Connecté"
        case .connexion: "Connexion…"
        case .horsLigne: "Injoignable"
        case .jetonRefuse: "Jeton refusé"
        case .sansJeton: "Non configuré"
        }
    }
    private var couleur: Color {
        switch m.etat {
        case .connecte: .green
        case .connexion: .yellow
        default: .red
        }
    }
}

/// Dernières lignes du journal du mode Maison (erreurs des cartes, connexions)
struct MaisonJournal: View {
    @ObservedObject private var m = MaisonEngine.shared
    var body: some View {
        List(Array(m.journal.reversed().enumerated()), id: \.offset) { e in
            Text(e.element).font(.caption.monospaced()).textSelection(.enabled)
        }
        .overlay { if m.journal.isEmpty { ContentUnavailableView("Rien pour l'instant", systemImage: "list.bullet.rectangle") } }
        .navigationTitle("Journal")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: m.journal.joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }
}
