import CoreBluetooth
import CoreLocation
import CryptoKit
import Foundation
import BackgroundTasks
import UIKit
import UserNotifications
import WidgetKit

// Trajets synchronisés, commandes, réglages, mise à jour du firmware, position
extension BLERelay {
    // MARK: Trajets enregistrés (synchro BLE)
    /// Paquet de trajet : posté tel quel au webhook, puis accusé à l'ESP32 qui l'efface de sa mémoire.
    func relayTrip(_ d: Data, ack: String, p: CBPeripheral) {
        guard let s = ud.string(forKey: "webhook"), URL(string: s)?.scheme != nil else { return }
        http(s, d) { ok in
            guard ok, let ch = self.ackChar, p.state == .connected else { return }
            p.writeValue(Data("tack:\(ack)".utf8), for: ch, type: .withoutResponse)
            if ack == "done" {
                self.tripSync = Date(); self.ud.set(self.tripSync, forKey: "tripSync")
                self.st.note("Trajet enregistré synchronisé avec Home Assistant")
            }
        }
    }

    // MARK: Commandes et réglages
    var bleReady: Bool { connected && cmdChar != nil && peripheral?.state == .connected }

    func send(_ c: KonaCommand) {
        guard busy == nil else { return }
        if bleReady, let p = peripheral, let ch = cmdChar {
            busy = c
            st.note("Commande \(c.label) (Bluetooth)")
            p.writeValue(Data("cmd:\(c.rawValue)".utf8), for: ch, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
                guard let self, self.busy == c else { return }
                self.busy = nil; self.show("\(c.label) : pas de réponse de l'ESP32")
            }
        } else {
            busy = c
            st.note("Commande \(c.label) (Home Assistant)")
            postCommand(["commande": c.rawValue]) { ok in
                self.busy = nil
                // HA répond toujours 200 : la commande n'est exécutée que si l'ESP32 est sur le WiFi maison (MQTT)
                self.show(ok ? "\(c.label) transmis à Home Assistant (exécuté seulement si la Kona est au WiFi maison)" : "\(c.label) : Home Assistant injoignable")
            }
        }
    }

    // MARK: Recharge à la maison : mode de la borne (Node-RED fait la régulation)
    /// Mode affiché : celui choisi dans l'app pendant 2 min (le temps que Home Assistant l'applique), sinon celui de etat.json
    var modeRecharge: ModeRecharge? {
        if let d = modeDemande, Date().timeIntervalSince(d.date) < 120 { return ModeRecharge(rawValue: d.mode) }
        return maison?.mode.flatMap(ModeRecharge.init)
    }

    func choisirMode(_ m: ModeRecharge) {
        modeDemande = (m.rawValue, Date())
        st.note("Recharge maison : mode \(m.label)")
        postCommand(["mode_charge": m.rawValue]) { ok in
            self.show(ok ? "Mode \(m.label) demandé à Home Assistant" : "Mode \(m.label) : Home Assistant injoignable")
            if !ok { self.modeDemande = nil }
        }
    }

    // MARK: Objectif et vitesse de charge (appliqués à la borne de la maison par Home Assistant)
    /// Objectif de charge : gardé dans l'app (notification, heure d'arrivée) et envoyé comme limite de la borne.
    /// L'envoi part 1 s après le dernier changement, pour ne pas envoyer chaque cran pendant le glissement.
    func choisirLimite(_ pct: Int) {
        let n = min(100, max(50, pct))
        guard n != ud.integer(forKey: "socCible") else { return }
        ud.set(n, forKey: "socCible")
        limiteDemande = (n, Date())
        limiteTask?.cancel()
        guard ud.string(forKey: "cmdWebhook").flatMap({ URL(string: $0)?.scheme }) != nil else { return }   // sans Home Assistant : objectif local
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.limiteDemande = (n, Date())
            self.postCommand(["charge_maxi": n]) { ok in
                self.st.note(ok ? "Limite de charge de la borne : \(n) %" : "Limite de charge \(n) % non envoyée")
                self.show(ok ? "Objectif \(n) % envoyé à la borne" : "Objectif \(n) % : Home Assistant injoignable, borne inchangée")
            }
        }
        limiteTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    /// Vitesses proposées, plus celle réglée dans Home Assistant si elle n'est pas dans la liste
    var vitesses: [Int] { Array(Set([8, 10, 13, 16, 20, 25, 32] + (ampMaxi.map { [$0] } ?? []))).sorted() }

    /// Vitesse maxi de la borne (A) : celle demandée dans l'app pendant 2 min, sinon celle de Home Assistant
    var ampMaxi: Int? {
        if let d = ampDemande, Date().timeIntervalSince(d.date) < 120 { return d.a }
        return maison?.aMaxi.map { Int($0.rounded()) }
    }

    func choisirAmpMaxi(_ a: Int) {
        guard a != ampMaxi else { return }
        ampDemande = (a, Date())
        st.note("Recharge maison : vitesse maxi \(a) A")
        postCommand(["ampere_maxi": a]) { ok in
            self.show(ok ? "Vitesse maxi \(a) A demandée à Home Assistant" : "Vitesse maxi \(a) A : Home Assistant injoignable")
            if !ok { self.ampDemande = nil }
        }
    }

    /// Reprend la limite de Home Assistant quand elle a été changée ailleurs (dashboard), sauf si l'app vient d'en demander une autre
    func suivreReglages() {
        if let l = maison?.limite.map({ Int($0.rounded()) }), (50...100).contains(l) {
            if let d = limiteDemande, Date().timeIntervalSince(d.date) < 120, d.pct != l { return }
            limiteDemande = nil
            if l != ud.integer(forKey: "socCible") { ud.set(l, forKey: "socCible") }
        }
    }

    func applyCadence(main: Int, extra: Int, drive: Int) {
        ud.set(main, forKey: "cfgMain"); ud.set(extra, forKey: "cfgExtra"); ud.set(drive, forKey: "cfgDrive")
        st.note("Cadences : \(main) s / \(extra) s / \(drive == 0 ? "pas de cadence en roulant" : "\(drive) s en roulant")")
        if bleReady, let p = peripheral, let ch = cmdChar {
            p.writeValue(Data(cadenceCmd.utf8), for: ch, type: .withResponse)
        } else {
            ud.set(true, forKey: "cfgPending")          // renvoyé à l'ESP32 à la prochaine connexion Bluetooth
        }
        postCommand(["cfg": ["main": main, "extra": extra, "drive": drive]]) { ok in
            if !self.bleReady { self.show(ok ? "Cadences enregistrées, appliquées au prochain contact avec l'ESP32" : "Home Assistant injoignable") }
        }
    }

    /// "cfg:<principal>,<secondaire>,<roulant>" : un ESP32 en ws-2.5 ou avant ignore le 3e nombre
    var cadenceCmd: String {
        "cfg:\(ud.integer(forKey: "cfgMain")),\(ud.integer(forKey: "cfgExtra")),\(ud.integer(forKey: "cfgDrive"))"
    }

    func handleAck(_ ack: String, ok: Bool, _ o: [String: Any]) {
        switch ack {
        case "cfg":
            if ok { ud.set(false, forKey: "cfgPending") }
            let roulant = (o["drive"] as? Int).map { $0 == 0 ? " · pas de cadence en roulant" : " · \($0) s en roulant" }
                ?? " · cadence en roulant non gérée (firmware à mettre à jour)"
            show(ok ? "Cadences appliquées : \(o["main"] ?? "?") s / \(o["extra"] ?? "?") s" + roulant : "Cadences refusées")
        case "net", "url":
            if !ok { netQueue.removeAll(); show("L'ESP32 a refusé un réglage réseau"); return }
            if netQueue.isEmpty { st.note("Réseaux de l'ESP32 mis à jour"); show("Réseaux enregistrés dans l'ESP32 ✓"); espReadNets() } else { nextNet() }
        case "netlist":
            espNets = (o["m"] as? String ?? "", o["p"] as? [String] ?? [], o["url"] as? Bool ?? false)
            nextNet()
        case "ota_begin":
            if ok { st.note("Mise à jour : envoi de \(otaData.count / 1024) Ko"); pumpOTA() }
            else { otaProgress = nil; show("L'ESP32 refuse la mise à jour") }
        case "ota_end":
            otaProgress = nil
            st.note(ok ? "Firmware installé, redémarrage de l'ESP32" : "Échec de la mise à jour (\(o["got"] ?? "?") octets reçus)")
            show(ok ? "Firmware installé, l'ESP32 redémarre ✓" : "Échec de la mise à jour, réessaie")
        case "assoc":                               // ws-2.9 : iPhone inconnu, l'ESP32 n'envoie rien et va couper
            guard !nonAssocie else { return }
            nonAssocie = true; connected = false
            status = "iPhone non associé"
            lm.stopUpdatingLocation()
            st.note("L'ESP32 ne connaît pas cet iPhone (Réglages > Bluetooth)")
            show("iPhone non associé à l'ESP32 : voir Réglages > Bluetooth")
        case "pair":
            st.note("Association d'un nouveau téléphone ouverte 5 min")
            show("Nouveau téléphone autorisé pendant 5 min ✓")
        case "?":
            show("L'ESP32 ne connaît pas cette demande (firmware à mettre à jour)")
        default:
            let c = KonaCommand(rawValue: ack)
            if c == busy { busy = nil }
            if o["why"] as? String == "roule" {     // ws-2.9 : klaxon, phares et verrouillage refusés en D, R ou N
                st.note("\(c?.label ?? ack) : refusé, voiture en marche")
                show("\(c?.label ?? ack) refusé : voiture en D, R ou N")
                return
            }
            if ok, let c { done = CmdDone(c: c, date: Date()) }
            st.note("\(c?.label ?? ack) : \(ok ? "OK" : "pas de réponse de la voiture")")
            show(ok ? "\(c?.label ?? ack) ✓" : "\(c?.label ?? ack) : la voiture n'a pas répondu")
        }
    }

    // MARK: Association d'un téléphone (ws-2.9)
    /// Depuis un iPhone déjà associé : l'ESP32 en accepte un autre pendant 5 min
    func autoriserTelephone() {
        guard bleReady, let p = peripheral, let ch = cmdChar else { show("ESP32 non connecté en Bluetooth"); return }
        p.writeValue(Data("pair".utf8), for: ch, type: .withResponse)
    }
    /// Cet iPhone n'est pas associé : nouvelle tentative, pendant que l'association est ouverte
    func associer() {
        guard let p = peripheral else { kick(); return }
        if p.state == .connected { reessai = true; cm.cancelPeripheralConnection(p) } else { cm.connect(p) }
        show("Recherche de l'ESP32, code à 6 chiffres à saisir")
    }

    // MARK: Mise à jour du firmware par Bluetooth
    func startOTA(_ d: Data) {
        guard bleReady, let p = peripheral, let ch = cmdChar, otaChar != nil else { show("ESP32 non connecté en Bluetooth"); return }
        otaData = d; otaOff = 0; otaProgress = 0
        let md5 = Insecure.MD5.hash(data: d).map { String(format: "%02x", $0) }.joined()
        st.note("Mise à jour du firmware demandée (\(d.count / 1024) Ko)")
        p.writeValue(Data("ota:begin:\(d.count):\(md5)".utf8), for: ch, type: .withResponse)
    }

    func pumpOTA() {
        guard let p = peripheral, let ch = otaChar, otaProgress != nil, otaOff < otaData.count else { return }
        let n = min(p.maximumWriteValueLength(for: .withoutResponse), 244)
        while p.canSendWriteWithoutResponse && otaOff < otaData.count {
            let e = min(otaOff + n, otaData.count)
            p.writeValue(otaData.subdata(in: otaOff..<e), for: ch, type: .withoutResponse)
            otaOff = e
        }
        otaProgress = Double(otaOff) / Double(max(otaData.count, 1))
        if otaOff >= otaData.count, let c = cmdChar { p.writeValue(Data("ota:end".utf8), for: c, type: .withResponse) }
    }

    func show(_ t: String) {
        toast = t
        toastTask?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: w)
        UINotificationFeedbackGenerator().notificationOccurred(t.contains("✓") || t.contains("envoyé") || t.contains("appliquées") ? .success : .warning)
    }

    // MARK: Position
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        loc = l.last; hasGPS = true
        if let x = loc { st.addPoint(x) }
        // Vitesse en direct : le GPS de l'iPhone donne ~1 mesure/s, sans attendre le prochain envoi de l'ESP32
        if connected, var k = data, ["D", "R", "N"].contains(k.gear ?? ""), let x = loc, x.speed >= 0 {
            let v = Int(x.speed * 3.6)                    // même calcul qu'à la réception des données de l'ESP32
            if v != k.speed { k.speed = v; data = k }
        }
    }

    func withLocation(_ d: Data) -> Data {
        guard var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return d }
        o["via"] = "ble"
        let dev = UIDevice.current
        let app: [String: Any] = ["v": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
                                  "bat": dev.batteryLevel >= 0 ? Int(dev.batteryLevel * 100) : -1, "eco": eco,
                                  "charge": dev.batteryState == .charging || dev.batteryState == .full]
        o["app"] = app
        guard let l = loc, -l.timestamp.timeIntervalSinceNow < 120 else {
            return (try? JSONSerialization.data(withJSONObject: o)) ?? d
        }
        o["latitude"] = l.coordinate.latitude
        o["longitude"] = l.coordinate.longitude
        o["gps_accuracy"] = Int(l.horizontalAccuracy)
        if l.speed >= 0 { o["gps_kmh"] = Int(l.speed * 3.6) }
        if l.course >= 0 { o["cap"] = Int(l.course) }
        return (try? JSONSerialization.data(withJSONObject: o)) ?? d
    }

    /// Relance la recherche / la connexion (appelé par le raccourci)
    func kick() { if cm.state == .poweredOn { centralManagerDidUpdateState(cm) } }

    func notify(_ text: String, title: String = "Kona", id: String = "etat") {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    var lastLocation: CLLocation? { loc }

}

/// Modes de recharge à la maison, comme les boutons de la notification de branchement de Node-RED
enum ModeRecharge: String, CaseIterable, Identifiable {
    case solaire, pleine, hc
    var id: String { rawValue }
    var label: String { switch self { case .solaire: "Solaire"; case .pleine: "32 A"; case .hc: "Heures creuses" } }
    var icone: String { switch self { case .solaire: "sun.max.fill"; case .pleine: "bolt.fill"; case .hc: "moon.fill" } }
}
