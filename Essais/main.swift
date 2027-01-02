import Foundation

// Essais des calculs des graphiques, sans iPhone : TZ=Europe/Paris swiftc Courbes.swift Voitures.swift Essais/main.swift -o /tmp/essais && /tmp/essais
var rates = 0
func verifier(_ nom: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { rates += 1 }
    print("\(ok ? "ok" : "RATÉ") \(nom)\(ok ? "" : " : " + detail())")
}
func date(_ s: String) -> Double {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
    return f.date(from: s)!.timeIntervalSince1970
}

// recherche
let xs = [1.0, 2, 4, 8]
verifier("rang", [0.5, 1, 3, 8, 9].map { rang(xs, $0) } == [0, 0, 2, 3, 4])
verifier("plus proche", [0, 2.9, 3.1, 6, 99].map { plusProche(xs, $0)! } == [0, 1, 2, 2, 3])
verifier("plus proche, vide", plusProche([], 1) == nil)

// zoom et déplacement
let t = 0.0...100.0
verifier("vue bornée à gauche", borner(-20, 10, t) == 0...10)
verifier("vue bornée à droite", borner(98, 10, t) == 90...100)
verifier("vue entière", borner(0, 100, t) == nil && borner(3, 200, t) == nil)

// mesures : toutes si elles tiennent, sinon les pics restent visibles
let n = 5000
let mx = (0..<n).map(Double.init), mv = mx.map { $0 == 3333 ? 15.0 : 12 + 0.1 * sin($0 / 50) }
let tout = mesuresVisibles(mx, mv, 0...Double(n), tranches: 200)
verifier("tri", tout.count <= 402 && tout.contains(3333) && tout == tout.sorted() && Set(tout).count == tout.count, "\(tout.count)")
verifier("zoom : toutes les mesures, plus une de chaque côté", mesuresVisibles(mx, mv, 100...200, tranches: 200) == Array(99...200), "\(mesuresVisibles(mx, mv, 100...200, tranches: 200).count)")
verifier("hors des mesures", mesuresVisibles(mx, mv, 6000...7000, tranches: 200) == [4999] && mesuresVisibles([], [], 0...1, tranches: 5).isEmpty)
verifier("extrêmes", extremes(mx, mv, 3300...3400)!.max == 15 && extremes([], [], 0...1) == nil)
verifier("périodes", periodes([0, 10, 20, 500, 510, 2000], trou: 60) { $0 != 1 } == [0...20, 500...510, 2000...2000])

// curseur, écart
var e = EtatGraphe()
e.toucher(40, t); verifier("toucher pose", e.curseur == 40)
e.toucher(60, t); verifier("toucher déplace", e.curseur == 60)
e.toucher(62, t); verifier("toucher retire", e.curseur == nil)
e.curseur = 90; e.basculerEcart(t); verifier("écart à droite", e.repere == 90 && e.curseur == 55)
e.toucher(85, t); verifier("trait le plus proche", e.repere == 85 && e.curseur == 55)
e.basculerEcart(t); verifier("écart retiré", e.repere == nil && e.curseur == 55)
e.vue = 0...10; e.basculerEcart(t); verifier("écart dans la vue", e.repere == 3 && e.curseur == 6.5)

// textes
let a = date("2026-12-24 04:12:33")
func net(_ s: String) -> String { s.replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " ") }
print("   ", net(Fr.instant(a, secondes: true)), "|", net(Fr.instant(a)), "|", net(Fr.plage(a...(a + 7200))), "|", net(Fr.plage(a...(a + 86400))), "|", net(Fr.plage(a...(a + 30 * 86400))))
verifier("instant", net(Fr.instant(a, secondes: true)).contains("04:12:33") && net(Fr.instant(a)).contains("24 déc."))
verifier("durées", [45.0, 720, 15000, 273600, 432000].map { Fr.duree($0) } == ["45 s", "12 min", "4 h 10", "3 j 4 h", "5 j"])
verifier("signes", [Fr.signe(-0.18, 2), Fr.signe(0.12, 2), Fr.signe(-0.001, 2)] == ["−0,18", "+0,12", "0,00"])
for (nom, l) in [("10 min", 600.0), ("1 h", 3600), ("24 h", 86400), ("3 j", 259200), ("10 j", 864000), ("30 j", 2592000), ("2 ans", 63072000)] {
    let r = (a - l)...a, g = Fr.graduations(r)
    print("   ", nom, g.map { net(Fr.graduation($0, largeur: l)) })
    verifier("graduations \(nom)", (2...5).contains(g.count) && g.allSatisfy(r.contains) && Set(g.map { Fr.graduation($0, largeur: l) }).count == g.count)
}
verifier("graduations stables", Set(Fr.graduations((a - 864000)...a)).intersection(Fr.graduations((a - 864000 + 7200)...(a + 7200))).count >= 3)
verifier("changement d'heure", Fr.graduations(date("2026-10-25 00:00:00")...date("2026-10-26 00:00:00")).count >= 3)
verifier("graduations nombre", graduationsNombre(0...100) == [20, 40, 60, 80] && graduationsNombre(40...55) == [45, 50], "\(graduationsNombre(0...100)) \(graduationsNombre(40...55))")


// axe vertical et courbe lissée
func gy(_ r: ClosedRange<Double>, _ n: Int) -> String { let g = graduationsY(r, intervalles: n); return g.valeurs.map { Fr.nombre($0, g.decimales) }.joined(separator: " ") }
verifier("axe vertical, 12 V", gy(11.8...13.2, 5) == "12,0 12,5 13,0", gy(11.8...13.2, 5))
verifier("axe vertical, pneus", gy(2.38...2.6, 5) == "2,40 2,45 2,50 2,55 2,60", gy(2.38...2.6, 5))
verifier("axe vertical, puissance", gy(-20...32, 5) == "−20 0 20", gy(-20...32, 5))
verifier("axe vertical, petite courbe", gy(31...67, 3) == "40 60", gy(31...67, 3))
verifier("axe vertical, zoom", gy(12.41...12.61, 5) == "12,45 12,50 12,55 12,60", gy(12.41...12.61, 5))
verifier("axe vertical, vide", gy(5...5, 5).isEmpty)
verifier("intervalle sûr", plageSure(3, 1) == 3...4 && plageSure(.nan, 1) == 0...1 && plageSure(1, .infinity) == 0...1 && plageSure(1, 2) == 1...2)
let lx = [0.0, 1, 2, 3, 4], ly = [0.0, 0, 5, 5, 1], lp = pentesMonotones(lx, ly)
verifier("lissage : plat aux paliers", lp[1] == 0 && lp[2] == 0 && lp[3] == 0 && lp[4] == -4, "\(lp)")
verifier("lissage : cas limites", pentesMonotones([], []).isEmpty && pentesMonotones([1], [2]) == [0] && pentesMonotones([1, 1], [2, 3]) == [0, 0])
verifier("axe en %", Axe.pourcent.graduation(39.9, largeur: 100) == "40 %" && Axe.pourcent.plage(10...55.2) == "10 → 55 %")
verifier("période sans date à venir", Axe.temps.plage(a...(a + 30 * 86400), maintenant: a + 10 * 86400) == Fr.plage(a...(a + 10 * 86400))
         && Axe.temps.plage(a...(a + 7200), maintenant: a + 86400) == Fr.plage(a...(a + 7200)) && !Axe.temps.plage(a...(a + 60), maintenant: a - 60).isEmpty)

// widget « Voitures »
let soir = Date(timeIntervalSince1970: date("2026-12-29 21:30:00"))
func json(_ s: String) -> Data { s.data(using: .utf8)! }
var vv = Voitures()
verifier("voitures : etat.json", vv.lire(json(#"{"lecture":"2026-12-29T20:17:10.000Z","soc":73.5,"socBms":71,"charging":true,"recharge":{"mode":"hc"},"autonomie":298,"c3":{"soc":96,"charge":false,"km":386,"date":"2026-12-29T20:01:30.000Z"}}"#), a: soir)
         && vv.kona.soc == 73.5 && vv.kona.km == 298 && vv.c3.km == 386 && vv.kona.charge && vv.c3.soc == 96 && Voitures.quand(vv.c3.date, a: soir) == "21:01", "\(vv)")
verifier("voitures : C3 muette, dernier relevé gardé", vv.lire(json(#"{"soc":null,"socBms":71,"c3":{"soc":null,"charge":true,"date":null}}"#), a: soir)
         && vv.c3.soc == 96 && vv.c3.km == 386 && !vv.c3.charge && vv.kona.soc == 71 && vv.kona.km == nil && vv.kona.date == nil, "\(vv)")
verifier("voitures : ancien etat.json, sans C3", vv.lire(json(#"{"lecture":"2026-12-29T20:17:10Z","soc":73}"#), a: soir) && vv.c3.soc == 96 && vv.kona.date != nil)
verifier("voitures : fichier illisible", !vv.lire(json("<html>"), a: soir.addingTimeInterval(60)) && vv.recu == soir)
let lu73 = vv
vv.bluetooth(soc: 60, km: 240, charge: false, date: soir.addingTimeInterval(-86400))
verifier("voitures : Bluetooth ancien ignoré", vv == lu73)
vv.bluetooth(soc: 70, km: 285, charge: true, date: soir); vv.c3.charge = true
verifier("voitures : Bluetooth récent retenu", vv.kona.soc == 70 && vv.kona.km == 285 && vv.kona.charge)
vv.perimer(a: soir.addingTimeInterval(600))
verifier("voitures : charge affichée", vv.kona.charge && vv.c3.charge)
vv.perimer(a: soir.addingTimeInterval(4000))
verifier("voitures : charge périmée après une heure", !vv.kona.charge && !vv.c3.charge && vv.c3.soc == 96)
verifier("voitures : heure du relevé", Voitures.quand(soir.addingTimeInterval(-86400), a: soir) == "hier" && Voitures.quand(nil, a: soir) == ""
         && Voitures.quand(soir.addingTimeInterval(-3 * 86400), a: soir) == "26 déc.", Voitures.quand(soir.addingTimeInterval(-3 * 86400), a: soir))

// autonomie : les kilomètres de Home Assistant, suivis avec le niveau lu en Bluetooth
let au = Autonomie(soc: 98.5, km: 388, soh: 95.4)
verifier("autonomie : même niveau, mêmes kilomètres", au?.km(a: 98.5) == 388 && Autonomie(soc: 12.5, km: 49)?.km(a: 12.5) == 49)
verifier("autonomie : suit le niveau", au?.km(a: 50) == 197 && au?.km(a: 100) == 394 && au?.km(a: 0) == 0 && au?.km(a: nil) == nil, "\(String(describing: au?.km(a: 50)))")
verifier("autonomie : relevé vide ignoré", Autonomie(soc: 0, km: 0) == nil && Autonomie(soc: nil, km: 388) == nil && Autonomie(soc: 80, km: nil) == nil && Autonomie(soc: 80, km: 0) == nil)
verifier("autonomie : batterie usée", abs(Autonomie.pleine(au?.soh) - 61.056) < 0.001 && Autonomie.pleine(nil) == 64 && Autonomie(soc: 80, km: 300, soh: 0)?.soh == nil)
verifier("autonomie : gardée sur l'iPhone", (try? JSONDecoder().decode(Autonomie.self, from: JSONEncoder().encode(au))) == au)

// Groupe d'apps : SideStore le renomme et ne donne plus son nom (15/09/2026), l'app le lit dans son profil de signature
func profil(_ groupes: String) -> Data {
    Data([0x30, 0x82, 0x2F, 0xFF, 0x06, 0x09, 0x00, 0xFE]) + Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Name</key><string>Équipe</string><key>Entitlements</key><dict>\(groupes)<key>get-task-allow</key><true/></dict></dict></plist>
        """.utf8) + Data([0xA0, 0x82, 0xFF, 0x00, 0x3C])
}
let gr = profil("<key>com.apple.security.application-groups</key><array><string>group.autre.ABCDE12345</string><string>group.fr.flo.konarelay.ABCDE12345</string></array>")
verifier("groupe : lu dans le profil", AppGroup.noms(profil: gr, app: "fr.flo.konarelay.ABCDE12345") == ["group.fr.flo.konarelay.ABCDE12345"], "\(AppGroup.noms(profil: gr, app: ""))")
verifier("groupe : profil sans groupe, déduit du nom de l'app", AppGroup.noms(profil: profil(""), app: "fr.flo.konarelay.ABCDE12345.widget") == ["group.fr.flo.konarelay.ABCDE12345"])
verifier("groupe : simulateur, sans profil", AppGroup.noms(profil: nil, app: "fr.flo.konarelay.widget").isEmpty && AppGroup.noms(profil: Data([1, 2, 3]), app: nil).isEmpty)

print(rates == 0 ? "Tout est bon" : "\(rates) essai(s) raté(s)")
exit(rates == 0 ? 0 : 1)
