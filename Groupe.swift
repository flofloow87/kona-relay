import Foundation

// Espace partagé entre l'app et ses widgets (groupe d'apps). Calculs seuls, essayés par Essais/main.swift ; le reste est dans Shared.swift.

enum AppGroup {
    static let base = "group.fr.flo.konarelay"

    /// Noms possibles du groupe une fois l'app signée : SideStore ajoute l'équipe Apple à la fin. Lus dans le profil de signature,
    /// placé dans l'app et dans l'extension, sinon déduits de l'identifiant de l'app (fr.flo.konarelay.ÉQUIPE…).
    static func noms(profil: Data?, app: String?) -> [String] {
        var l: [String] = []
        // le profil est un message signé : la partie utile y est écrite en clair, en XML
        if let d = profil, let a = d.range(of: Data("<?xml".utf8)), let z = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex),
           let p = try? PropertyListSerialization.propertyList(from: Data(d[a.lowerBound..<z.upperBound]), options: [], format: nil) as? [String: Any],
           let droits = p["Entitlements"] as? [String: Any] {
            l = (droits["com.apple.security.application-groups"] as? [String] ?? []).filter { $0.hasPrefix(base) }
        }
        let racine = base.dropFirst("group.".count) + "."
        if let app, app.hasPrefix(racine), let equipe = app.dropFirst(racine.count).split(separator: ".").first,
           equipe.count == 10, equipe.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
            let n = base + "." + equipe
            if !l.contains(n) { l.append(n) }
        }
        return l
    }
}
