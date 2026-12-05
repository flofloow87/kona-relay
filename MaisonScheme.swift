import CryptoKit
import Foundation
import UniformTypeIdentifiers
import WebKit

/// Adresses happ://app/… de la page Maison :
/// - /app/store.js : le cache du moteur (généré) ; /app/* : fichiers de l'interface, dans l'app ;
/// - /local/* : fichiers de Home Assistant (cartes perso, images), gardés sur le téléphone ;
/// - /api/* : lectures de l'API Home Assistant (historique, agenda, caméras), avec le jeton ; lecture seule :
///   les commandes passent uniquement par le WebSocket, là où sont les confirmations du dashboard ;
/// - toute autre adresse : la page de l'app.
@MainActor
final class MaisonScheme: NSObject, WKURLSchemeHandler {
    private weak var engine: MaisonEngine?
    private let web = Bundle.main.url(forResource: "web", withExtension: nil)
    private let cache: URL
    // tâches arrêtées par WebKit dont une réponse réseau est encore attendue (gardées pour que l'adresse ne soit pas réutilisée)
    private var arretees: [ObjectIdentifier: AnyObject] = [:]
    private var reseau: [ObjectIdentifier: URLSessionTask] = [:]
    private var parTache: [Int: any WKURLSchemeTask] = [:]
    private var repondues = Set<Int>()                        // en-têtes déjà transmis à WebKit
    private lazy var flux: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    init(engine: MaisonEngine) {
        self.engine = engine
        cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Maison/local", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        super.init()
    }

    func viderCache() {
        try? FileManager.default.removeItem(at: cache)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    private func cle(_ t: any WKURLSchemeTask) -> ObjectIdentifier { ObjectIdentifier(t as AnyObject) }

    func webView(_ webView: WKWebView, start t: any WKURLSchemeTask) {
        guard let u = t.request.url else { t.didFailWithError(URLError(.badURL)); return }
        let p = u.path
        if p == "/app/store.js" { repondre(t, 200, "text/javascript", engine?.store.script() ?? Data(), cache: "no-store"); return }
        if p.hasPrefix("/app/") { fichier(t, String(p.dropFirst(5))); return }
        if p.hasPrefix("/local/") { local(t, u); return }
        if p.hasPrefix("/api/") { api(t, u); return }
        fichier(t, "index.html", cache: "no-store")
    }

    func webView(_ webView: WKWebView, stop t: any WKURLSchemeTask) {
        let k = cle(t)
        // la fin de la requête réseau (annulée ici) fera le ménage
        if let r = reseau.removeValue(forKey: k) { arretees[k] = t as AnyObject; r.cancel() }
    }

    // MARK: Réponses (jamais après l'arrêt d'une tâche par WebKit : exception sinon)
    private func vivante(_ t: any WKURLSchemeTask) -> Bool { arretees[cle(t)] == nil }
    private func oublier(_ t: any WKURLSchemeTask) { arretees.removeValue(forKey: cle(t)); reseau.removeValue(forKey: cle(t)) }

    private func repondre(_ t: any WKURLSchemeTask, _ code: Int, _ type: String, _ d: Data, cache: String = "no-cache") {
        defer { oublier(t) }
        guard vivante(t), let u = t.request.url,
              let r = HTTPURLResponse(url: u, statusCode: code, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": type, "Content-Length": "\(d.count)", "Cache-Control": cache]) else { return }
        t.didReceive(r)
        t.didReceive(d)
        t.didFinish()
    }

    private func mime(_ chemin: String) -> String {
        switch (chemin as NSString).pathExtension.lowercased() {
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "html", "htm": return "text/html; charset=utf-8"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        default:
            let e = (chemin as NSString).pathExtension
            return UTType(filenameExtension: e)?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    // MARK: Fichiers de l'interface (dans l'app)
    private func fichier(_ t: any WKURLSchemeTask, _ rel: String, cache: String = "no-cache") {
        guard let web else { repondre(t, 500, "text/plain", Data("dossier web absent".utf8)); return }
        let f = web.appendingPathComponent(rel).standardizedFileURL
        guard f.path.hasPrefix(web.standardizedFileURL.path + "/"), let d = try? Data(contentsOf: f) else {
            repondre(t, 404, "text/plain", Data()); return
        }
        repondre(t, 200, mime(rel), d, cache: cache)
    }

    // MARK: /local : cache sur le téléphone
    private func nom(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func local(_ t: any WKURLSchemeTask, _ u: URL) {
        let rel = u.path + (u.query.map { "?" + $0 } ?? "")
        let f = cache.appendingPathComponent(nom(rel))
        if let d = try? Data(contentsOf: f) {
            repondre(t, 200, mime(u.path), d)
            // adresse versionnée (?v=…) : jamais revalidée ; sinon au plus une fois par heure, en arrière-plan
            let age = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? .infinity
            if u.query == nil, age > 3600 { telecharger(rel, vers: f, tache: nil) }
            return
        }
        telecharger(rel, vers: f, tache: t)
    }

    private func telecharger(_ rel: String, vers f: URL, tache t: (any WKURLSchemeTask)?) {
        guard let b = engine?.adresse(), let u = URL(string: b.absoluteString + rel) else {
            if let t { repondre(t, 503, "text/plain", Data("Home Assistant non configuré".utf8)) }
            return
        }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let dt = URLSession.shared.dataTask(with: r) { d, rep, e in
            let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
            if let d, code == 200 { try? d.write(to: f, options: .atomic) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let t else { return }
                    let s = self
                    guard s.vivante(t) else { s.oublier(t); return }
                    if let d, code == 200 { s.repondre(t, 200, s.mime(u.path), d) }
                    else { s.repondre(t, code == 0 ? 502 : code, "text/plain", Data((e?.localizedDescription ?? "erreur \(code)").utf8)) }
                }
            }
        }
        if let t { reseau[cle(t)] = dt }
        dt.resume()
    }

    // MARK: /api : lecture avec le jeton, réponse transmise au fil de l'eau (flux vidéo MJPEG)
    private func api(_ t: any WKURLSchemeTask, _ u: URL) {
        guard (t.request.httpMethod ?? "GET").uppercased() == "GET" else {
            repondre(t, 405, "text/plain", Data("lecture seule".utf8)); return
        }
        guard let b = engine?.adresse(), let j = MaisonEngine.jeton,
              let dest = URL(string: b.absoluteString + u.path + (u.query.map { "?" + $0 } ?? "")) else {
            repondre(t, 503, "text/plain", Data("Home Assistant non configuré".utf8)); return
        }
        var r = URLRequest(url: dest)
        r.setValue("Bearer " + j, forHTTPHeaderField: "Authorization")
        let dt = flux.dataTask(with: r)
        reseau[cle(t)] = dt
        parTache[dt.taskIdentifier] = t
        dt.resume()
    }

    fileprivate func recu(_ dt: URLSessionTask, _ rep: URLResponse?) {
        guard let rep, !repondues.contains(dt.taskIdentifier) else { return }
        repondues.insert(dt.taskIdentifier)
        guard let t = parTache[dt.taskIdentifier], vivante(t), let u = t.request.url else { return }
        let h = rep as? HTTPURLResponse
        var champs: [String: String] = [:]
        for (k, v) in h?.allHeaderFields ?? [:] {
            guard let ks = k as? String, let vs = v as? String else { continue }
            if ["content-type", "cache-control", "etag", "last-modified"].contains(ks.lowercased()) { champs[ks] = vs }
        }
        if champs.isEmpty { champs["Content-Type"] = rep.mimeType ?? "application/octet-stream" }
        if let r = HTTPURLResponse(url: u, statusCode: h?.statusCode ?? 200, httpVersion: "HTTP/1.1", headerFields: champs) { t.didReceive(r) }
    }

    fileprivate func donnees(_ dt: URLSessionTask, _ d: Data) {
        recu(dt, dt.response)
        guard let t = parTache[dt.taskIdentifier], vivante(t) else { return }
        t.didReceive(d)
    }

    fileprivate func termine(_ dt: URLSessionTask, _ e: Error?) {
        if e == nil { recu(dt, dt.response) }
        repondues.remove(dt.taskIdentifier)
        guard let t = parTache.removeValue(forKey: dt.taskIdentifier) else { return }
        defer { oublier(t) }
        guard vivante(t) else { return }
        if let e { t.didFailWithError(e) } else { t.didFinish() }
    }
}

extension MaisonScheme: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        MainActor.assumeIsolated { self.donnees(dataTask, data) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated { self.termine(task, error) }
    }
}
