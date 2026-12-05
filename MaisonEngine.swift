import Network
import SafariServices
import Security
import SwiftUI
import UIKit
import WebKit
import os

// Mode Maison : le dashboard mobile de Home Assistant, rendu sur le téléphone.
// Les fichiers de l'interface sont dans l'app (dossier web) ; les cartes perso et le dashboard viennent de Home Assistant
// et restent en cache. Seuls les états des entités et les commandes passent par le réseau (WebSocket ouvert ici).

/// Onglet de la barre Maison (ordre et titres du dashboard, envoyés par le moteur web)
struct MaisonTab: Identifiable, Equatable {
    let path: String
    let title: String
    let icon: String
    let voiture: Bool
    var id: String { path }
}

enum MaisonErreur: Error { case jetonRefuse, reponse }

/// Jeton d'accès Home Assistant, rangé dans le trousseau de l'iPhone
enum Trousseau {
    private static let service = "fr.flo.konarelay.maison"
    static func lire(_ k: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: k, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var r: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func ecrire(_ k: String, _ v: String?) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k]
        SecItemDelete(q as CFDictionary)
        guard let v, !v.isEmpty else { return }
        var a = q
        a[kSecValueData as String] = Data(v.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(a as CFDictionary, nil)
    }
}

/// Cache du moteur web (dashboard, états, registre…) : un fichier par clé, servi à la page par /app/store.js
final class MaisonStore {
    private(set) var d: [String: String] = [:]
    private let dir: URL
    private let q = DispatchQueue(label: "fr.flo.konarelay.maison.store", qos: .utility)

    init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Maison/store", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            if let s = try? String(contentsOf: f, encoding: .utf8) { d[f.deletingPathExtension().lastPathComponent] = s }
        }
    }
    func set(_ k: String, _ v: String) {
        guard k.range(of: "^[A-Za-z0-9_-]{1,40}$", options: .regularExpression) != nil else { return }
        d[k] = v
        let u = dir.appendingPathComponent(k + ".json")
        q.async { try? v.write(to: u, atomically: true, encoding: .utf8) }
    }
    func script() -> Data {
        let j = (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8)
        return Data("window.HAPP_STORE=".utf8) + j + Data(";".utf8)
    }
    var taille: Int { d.values.reduce(0) { $0 + $1.utf8.count } }
    func vider() {
        d = [:]
        let dir = dir
        q.async {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

@MainActor
final class MaisonEngine: NSObject, ObservableObject {
    static let shared = MaisonEngine()

    enum Etat: Equatable { case sansJeton, connexion, connecte, horsLigne, jetonRefuse }
    @Published private(set) var etat: Etat = .connexion
    @Published private(set) var pret = false                 // page affichée (depuis le cache ou après connexion)
    @Published private(set) var vide = true                  // aucun dashboard en cache (premier lancement)
    @Published private(set) var tabs: [MaisonTab] = []
    @Published private(set) var current = "accueil"
    @Published private(set) var badges: [String: Color] = [:]
    @Published private(set) var sheet = false
    @Published private(set) var sub = false
    @Published private(set) var version = ""
    @Published private(set) var via = ""                     // « réseau local » ou « Internet »
    @Published var toast: String?
    @Published var versVoiture = 0                           // demande de passage au mode Voiture
    @Published private(set) var journal: [String] = []

    let store = MaisonStore()
    private(set) lazy var scheme = MaisonScheme(engine: self)
    private var web: WKWebView?
    private let log = Logger(subsystem: "fr.flo.konarelay", category: "maison")

    private var ws: URLSessionWebSocketTask?
    private var gen = 0                                       // une connexion par chargement de page
    private var pageReady = false
    private var actif = false
    private var sortie: [String] = []
    private var sortiePrevue = false
    private var essai = 0
    private var relance: Timer?
    private var ping: Timer?
    private var toastTimer: Timer?
    private var insetsJS: (CGFloat, CGFloat)?
    private var confirmations = 0
    private let reseau = NWPathMonitor()
    private var wifi = true
    private(set) var base: URL?                               // adresse de Home Assistant qui a répondu

    override init() {
        super.init()
        vide = store.d["cfg"] == nil
        reseau.pathUpdateHandler = { p in
            let w = p.usesInterfaceType(.wifi) || p.usesInterfaceType(.wiredEthernet)
            DispatchQueue.main.async { MainActor.assumeIsolated { MaisonEngine.shared.reseauChange(wifi: w, ok: p.status == .satisfied) } }
        }
        reseau.start(queue: DispatchQueue(label: "fr.flo.konarelay.maison.reseau"))
    }

    // MARK: Réglages
    nonisolated static var jeton: String? { Trousseau.lire("haToken") }
    nonisolated static var adresseLocale: String { UserDefaults.standard.string(forKey: "haLocal") ?? "" }
    nonisolated static var adresseExterne: String { UserDefaults.standard.string(forKey: "haExterne") ?? "" }
    /// Adresse Internet par défaut : l'hôte des liens Home Assistant déjà configurés pour la Kona
    nonisolated static var externeParDefaut: String {
        for k in ["webhook", "haFolder", "cmdWebhook"] {
            if let s = UserDefaults.standard.string(forKey: k), let u = URL(string: s), u.scheme == "https", let h = u.host {
                return "https://" + h + (u.port.map { ":\($0)" } ?? "")
            }
        }
        return ""
    }
    nonisolated static func normaliser(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if !t.contains("://") { t = "http://" + t }
        while t.hasSuffix("/") { t.removeLast() }
        guard let u = URL(string: t), u.host != nil, ["http", "https"].contains(u.scheme ?? "") else { return nil }
        return u
    }
    /// Adresses à essayer : la locale d'abord en WiFi, Internet d'abord sinon
    func candidats() -> [(URL, Bool)] {
        let l = Self.normaliser(Self.adresseLocale)
        let e = Self.normaliser(Self.adresseExterne.isEmpty ? Self.externeParDefaut : Self.adresseExterne)
        var a: [(URL, Bool)] = []
        if wifi { if let l { a.append((l, true)) }; if let e { a.append((e, false)) } }
        else { if let e { a.append((e, false)) }; if let l { a.append((l, true)) } }
        return a
    }
    /// Adresse pour /local et /api : celle de la connexion, sinon la première à essayer
    func adresse() -> URL? { base ?? candidats().first?.0 }

    // MARK: Vue web (créée une fois, gardée pendant toute la vie de l'app)
    var webView: WKWebView {
        if let web { return web }
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(scheme, forURLScheme: "happ")
        c.userContentController.add(self, name: "happ")
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.suppressesIncrementalRendering = false
        let w = WKWebView(frame: .zero, configuration: c)
        w.isOpaque = false
        w.backgroundColor = UIColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1)
        w.scrollView.backgroundColor = w.backgroundColor
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.scrollView.keyboardDismissMode = .interactive
        w.allowsBackForwardNavigationGestures = false
        w.allowsLinkPreview = false
        w.isInspectable = true
        w.navigationDelegate = self
        w.uiDelegate = self
        web = w
        w.load(URLRequest(url: URL(string: "happ://app/dashboard-mobile/accueil")!))
        return w
    }

    func js(_ body: String, _ args: [String: Any] = [:]) {
        guard pageReady, let web else { return }
        web.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { [weak self] r in
            if case .failure(let e) = r { self?.noter("erreur", "js : \(e.localizedDescription)") }
        }
    }

    // MARK: Cycle de vie
    func phase(_ p: ScenePhase) {
        switch p {
        case .active:
            actif = true
            _ = webView
            if ws == nil, pageReady { connecter() }
        case .background:
            actif = false
            js("HAPP.flush && HAPP.flush()")
            fermer(prevenir: true)
        default: break
        }
    }

    private func reseauChange(wifi w: Bool, ok: Bool) {
        let avant = wifi
        wifi = w
        guard actif, pageReady, ok else { return }
        // changement WiFi <-> 4G : la bonne adresse n'est plus la même
        if avant != w || etat == .horsLigne { connecter() }
    }

    func reglagesModifies() {
        base = nil
        if pageReady { connecter() } else { _ = webView }
    }

    func recharger(viderCache: Bool = false) {
        if viderCache { store.vider(); scheme.viderCache(); vide = true }
        fermer(prevenir: false)
        pageReady = false
        pret = false
        web?.load(URLRequest(url: URL(string: "happ://app/dashboard-mobile/\(current)")!))
    }

    // MARK: WebSocket
    func connecter() {
        guard actif, pageReady else { return }
        relance?.invalidate()
        fermer(prevenir: true)
        guard let j = Self.jeton, !j.isEmpty else { etat = .sansJeton; return }
        let urls = candidats()
        guard !urls.isEmpty else { etat = .sansJeton; return }
        let g = gen
        etat = .connexion
        Task { await essayer(urls, jeton: j, gen: g) }
    }

    private func essayer(_ urls: [(URL, Bool)], jeton: String, gen g: Int) async {
        for (i, (u, local)) in urls.enumerated() {
            guard g == gen, actif else { return }
            var c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
            c.scheme = u.scheme == "https" ? "wss" : "ws"
            c.path = (c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path) + "/api/websocket"
            guard let wsu = c.url else { continue }
            let t = URLSession.shared.webSocketTask(with: wsu)
            t.maximumMessageSize = 64 << 20          // états complets, registre : plusieurs Mo
            t.resume()
            // l'adresse locale doit répondre vite (sinon on passe par Internet)
            let limite: Double = i + 1 < urls.count ? 3 : 15
            let chrono = Task {
                do { try await Task.sleep(for: .seconds(limite)) } catch { return }   // annulé : connexion réussie, on ne coupe rien
                t.cancel(with: .goingAway, reason: nil)
            }
            do {
                let v = try await authentifier(t, jeton)
                chrono.cancel()
                guard g == gen, actif else { t.cancel(with: .goingAway, reason: nil); return }
                ws = t; base = u; essai = 0
                version = v; via = local ? "réseau local" : "Internet"; etat = .connecte
                noter("info", "connecté à Home Assistant \(v) (\(via))")
                js("HAPP.status('connected', v)", ["v": v])
                recevoir(t, gen: g)
                ping?.invalidate()
                ping = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self, weak t] _ in
                    t?.sendPing { e in
                        guard e != nil else { return }
                        DispatchQueue.main.async { MainActor.assumeIsolated { self?.perdu(g) } }
                    }
                }
                return
            } catch MaisonErreur.jetonRefuse {
                chrono.cancel()
                t.cancel(with: .goingAway, reason: nil)
                guard g == gen else { return }
                etat = .jetonRefuse
                noter("erreur", "jeton refusé par Home Assistant")
                return
            } catch {
                chrono.cancel()
                t.cancel(with: .goingAway, reason: nil)
                noter("info", "\(local ? "adresse locale" : "adresse Internet") injoignable : \(error.localizedDescription)")
            }
        }
        guard g == gen else { return }
        perdu(g)
    }

    private func authentifier(_ t: URLSessionWebSocketTask, _ jeton: String) async throws -> String {
        func lire() async throws -> [String: Any] {
            let m = try await t.receive()
            guard case .string(let s) = m, let o = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { throw MaisonErreur.reponse }
            return o
        }
        guard try await lire()["type"] as? String == "auth_required" else { throw MaisonErreur.reponse }
        let a = try JSONSerialization.data(withJSONObject: ["type": "auth", "access_token": jeton])
        try await t.send(.string(String(decoding: a, as: UTF8.self)))
        let o = try await lire()
        switch o["type"] as? String {
        case "auth_ok": return o["ha_version"] as? String ?? ""
        case "auth_invalid": throw MaisonErreur.jetonRefuse
        default: throw MaisonErreur.reponse
        }
    }

    private func recevoir(_ t: URLSessionWebSocketTask, gen g: Int) {
        Task { [weak self] in
            while true {
                do {
                    let m = try await t.receive()
                    guard let self, g == self.gen else { return }
                    if case .string(let s) = m { self.versPage(s) }
                } catch {
                    guard let self, g == self.gen else { return }
                    self.perdu(g)
                    return
                }
            }
        }
    }

    /// Messages de HA vers la page, regroupés par passage de la boucle principale
    private func versPage(_ s: String) {
        sortie.append(s)
        guard !sortiePrevue else { return }
        sortiePrevue = true
        DispatchQueue.main.async { MainActor.assumeIsolated { MaisonEngine.shared.vider() } }
    }
    private func vider() {
        sortiePrevue = false
        let a = sortie
        sortie = []
        if !a.isEmpty { js("for (const t of a) HAPP.recv(t)", ["a": a]) }
    }

    private func fermer(prevenir: Bool) {
        gen += 1
        ping?.invalidate(); ping = nil
        sortie = []
        if let ws {
            ws.cancel(with: .goingAway, reason: nil)
            self.ws = nil
            if prevenir { js("HAPP.status('disconnected')") }
        }
    }

    private func perdu(_ g: Int) {
        guard g == gen else { return }
        fermer(prevenir: true)
        etat = Self.jeton == nil ? .sansJeton : .horsLigne
        guard actif, pageReady else { return }
        let d: [Double] = [1, 2, 5, 10, 30]
        let attente = d[min(essai, d.count - 1)]
        essai += 1
        relance?.invalidate()
        relance = Timer.scheduledTimer(withTimeInterval: attente, repeats: false) { _ in
            MainActor.assumeIsolated { MaisonEngine.shared.connecter() }
        }
    }

    // MARK: Barre d'onglets
    func choisir(_ t: MaisonTab) {
        if t.voiture { versVoiture += 1; return }
        if t.path == current && !sub {
            js("window.scrollTo({ top: 0, behavior: 'smooth' })")
        } else {
            js("HAPP.showView(p)", ["p": t.path])
        }
        current = t.path
    }

    func insets(haut: CGFloat, bas: CGFloat) {
        insetsJS = (haut, bas)
        js("HAPP.insets(h, b)", ["h": Double(haut), "b": Double(bas)])
    }

    // MARK: Divers
    func noter(_ niveau: String, _ texte: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        journal.append("\(f.string(from: Date())) \(niveau == "error" || niveau == "erreur" ? "⚠︎ " : "")\(texte)")
        if journal.count > 200 { journal.removeFirst(journal.count - 200) }
        if niveau == "error" || niveau == "erreur" { log.error("\(texte, privacy: .public)") } else { log.info("\(texte, privacy: .public)") }
    }

    func montrer(_ t: String) {
        withAnimation(.spring(duration: 0.4, bounce: 0.3)) { toast = t }
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { _ in
            MainActor.assumeIsolated { withAnimation(.easeOut(duration: 0.25)) { MaisonEngine.shared.toast = nil } }
        }
    }

    static func hautVC() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let s = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = s?.keyWindow?.rootViewController ?? s?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }

    /// Lien d'une carte : page web dans Safari, autre page de HA dans l'app Home Assistant (sinon Safari)
    func ouvrir(_ s: String) {
        if s.hasPrefix("http://") || s.hasPrefix("https://"), let u = URL(string: s) { safari(u); return }
        guard s.hasPrefix("/") else { return }
        let page = adresse().flatMap { URL(string: $0.absoluteString + s) }
        if s.hasPrefix("/local/") { if let page { safari(page) }; return }
        if let app = URL(string: "homeassistant://navigate" + s) {
            UIApplication.shared.open(app) { ok in
                if !ok, let page { MainActor.assumeIsolated { MaisonEngine.shared.safari(page) } }
            }
        }
    }
    private func safari(_ u: URL) {
        guard ["http", "https"].contains(u.scheme ?? "") else { UIApplication.shared.open(u); return }
        let v = SFSafariViewController(url: u)
        v.preferredControlTintColor = .white
        v.preferredBarTintColor = UIColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        MaisonEngine.hautVC()?.present(v, animated: true)
    }

    private func confirmer(_ id: Int, _ texte: String) {
        let a = UIAlertController(title: nil, message: texte, preferredStyle: .alert)
        let non = UIAlertAction(title: "Annuler", style: .cancel) { _ in MainActor.assumeIsolated { MaisonEngine.shared.js("HAPP.confirmed(i, false)", ["i": id]) } }
        a.addAction(non)
        a.addAction(UIAlertAction(title: "Confirmer", style: .default) { _ in MainActor.assumeIsolated { MaisonEngine.shared.js("HAPP.confirmed(i, true)", ["i": id]) } })
        a.preferredAction = non
        if let vc = Self.hautVC() { vc.present(a, animated: true) } else { js("HAPP.confirmed(i, false)", ["i": id]) }
    }

    private func vibrer(_ style: String?) {
        switch style {
        case "selection": UISelectionFeedbackGenerator().selectionChanged()
        case "light": UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
        default: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    static func couleur(_ s: String) -> Color {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return .red }
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

// MARK: - Messages de la page
extension MaisonEngine: WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let o = m.body as? [String: Any], let op = o["op"] as? String else { return }
        switch op {
        case "send":
            if let s = o["msg"] as? String { ws?.send(.string(s)) { _ in } }
        case "store":
            if let k = o["k"] as? String, let v = o["v"] as? String {
                store.set(k, v)
                if k == "cfg" { vide = false }
            }
        case "log":
            noter(o["level"] as? String ?? "info", o["text"] as? String ?? "")
        case "haptic":
            vibrer(o["style"] as? String)
        case "toast":
            if let t = o["text"] as? String { montrer(t) }
        case "confirm":
            if let i = (o["id"] as? NSNumber)?.intValue { confirmer(i, o["text"] as? String ?? "Confirmer ?") }
        case "mode":
            versVoiture += 1
        case "tab":
            if let p = o["path"] as? String { current = p }
        case "tabs":
            let a = (o["tabs"] as? [[String: Any]]) ?? []
            let t = a.compactMap { x -> MaisonTab? in
                guard let p = x["path"] as? String else { return nil }
                return MaisonTab(path: p, title: x["title"] as? String ?? p, icon: x["icon"] as? String ?? "", voiture: x["mode"] as? String == "voiture")
            }
            if t != tabs { tabs = t }
        case "badges":
            let b = (o["badges"] as? [String: String]) ?? [:]
            badges = b.mapValues { Self.couleur($0) }
        case "sheet":
            sheet = o["open"] as? Bool ?? false
        case "sub":
            sub = o["open"] as? Bool ?? false
        case "url":
            if let u = o["url"] as? String { ouvrir(u) }
        case "reload":
            recharger()
        case "ready":
            pageReady = true
            withAnimation(.easeOut(duration: 0.2)) { pret = true }
            if let i = insetsJS { insets(haut: i.0, bas: i.1) }
            // nouvelle page : nouvelle connexion (numéros de messages et abonnements repartent de zéro)
            if actif { connecter() } else if Self.jeton == nil { etat = .sansJeton }
        default:
            break
        }
    }
}

// MARK: - Navigation et fenêtres de la page
extension MaisonEngine: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url else { return .cancel }
        if ["happ", "about", "blob", "data"].contains(u.scheme ?? "") { return .allow }
        // lien vers l'extérieur dans la page principale : Safari ; les cadres (carte iframe) se chargent normalement
        if a.targetFrame?.isMainFrame ?? true { ouvrir(u.absoluteString); return .cancel }
        return .allow
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        noter("erreur", "moteur web redémarré par iOS")
        fermer(prevenir: false)
        pageReady = false
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        noter("erreur", "chargement : \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { ouvrir(u.absoluteString) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default) { _ in k.resume() })
            if let vc = Self.hautVC() { vc.present(a, animated: true) } else { k.resume() }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            let non = UIAlertAction(title: "Annuler", style: .cancel) { _ in k.resume(returning: false) }
            a.addAction(non)
            a.addAction(UIAlertAction(title: "Confirmer", style: .default) { _ in k.resume(returning: true) })
            a.preferredAction = non
            if let vc = Self.hautVC() { vc.present(a, animated: true) } else { k.resume(returning: false) }
        }
    }
}
