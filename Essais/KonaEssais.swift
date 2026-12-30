import XCTest

/// Graphiques sur simulateur, avec des données fictives : curseur, zoom, déplacement, écart, plein écran, défilement.
/// Chaque étape laisse une capture dans les résultats (workflow « essais »).
final class KonaEssais: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }

    private func ouvrir(_ ecran: String) {
        app = XCUIApplication()
        app.launchArguments = ["-essai", ecran, "-AppleLocale", "fr_FR"]      // région de l'iPhone de Flo
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        sleep(2)
    }
    private func capture(_ nom: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = nom; a.lifetime = .keepAlways
        add(a)
    }
    private func surface(_ nom: String) -> XCUIElement { app.descendants(matching: .any)["gestes " + nom].firstMatch }
    /// Texte au-dessus de la n-ième courbe de l'écran
    private func lecture(_ n: Int = 0) -> String {
        let q = app.descendants(matching: .any).matching(identifier: "lecture")
        return q.count > n ? q.element(boundBy: n).label : "(absente)"
    }
    private func glisser(_ e: XCUIElement, _ a: CGVector, _ b: CGVector, appui: TimeInterval = 0.05) {
        e.coordinate(withNormalizedOffset: a).press(forDuration: appui, thenDragTo: e.coordinate(withNormalizedOffset: b), withVelocity: .slow, thenHoldForDuration: 0.1)
        usleep(500_000)
    }

    /// Les gestes qui fermaient l'app sur iOS 27 : onglet Trajets → un trajet, onglet Santé → Batterie 12 V
    func testParcours() {
        ouvrir("app")
        capture("parcours-1-voiture")
        app.buttons["Trajets"].firstMatch.tap(); sleep(2)
        capture("parcours-2-trajets")
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'dernier trajet'")).firstMatch.tap(); sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "l'app s'est fermée en ouvrant un trajet")
        XCTAssertTrue(surface("Puissance").waitForExistence(timeout: 10))
        capture("parcours-3-trajet")
        app.buttons["Santé"].firstMatch.tap(); sleep(2)
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'batterie 12 V'")).firstMatch.tap(); sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "l'app s'est fermée en ouvrant Batterie 12 V")
        XCTAssertTrue(surface("Tension de repos").waitForExistence(timeout: 10))
        capture("parcours-4-12v")
        app.navigationBars["Batterie 12 V"].buttons.element(boundBy: 0).tap(); sleep(1)      // pas le « Retour » du trajet, resté ouvert
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'batterie haute tension'")).firstMatch.tap(); sleep(2)
        XCTAssertTrue(surface("État de santé").waitForExistence(timeout: 10))
        capture("parcours-5-soh")
    }

    /// Widget « Voitures » : toutes les tailles, avec ses vraies vues
    func testWidget() {
        ouvrir("widget")
        XCTAssertTrue(app.descendants(matching: .any)["Kona, 100 %, 402 kilomètres restants, en charge"].firstMatch.waitForExistence(timeout: 5))
        capture("widget-1")
        app.swipeUp()
        capture("widget-2")
    }

    func test12Volts() {
        ouvrir("12v")
        capture("12v-1-haut")
        let nuits = surface("Tension de repos")
        XCTAssertTrue(nuits.waitForExistence(timeout: 10))
        // un geste vertical commencé sur la courbe fait défiler la page
        let y0 = nuits.frame.midY
        glisser(nuits, CGVector(dx: 0.5, dy: 0.9), CGVector(dx: 0.52, dy: -1.2))
        XCTAssertLessThan(nuits.frame.midY, y0 - 60, "la page doit défiler")
        let g = surface("Batterie 12 V")
        for _ in 0..<4 where !(g.exists && g.isHittable && g.frame.maxY < app.frame.maxY - 60) { app.swipeUp(velocity: .slow) }
        app.buttons["24 h"].tap(); sleep(1)
        let i = max(app.descendants(matching: .any).matching(identifier: "lecture").count - 1, 0)
        capture("12v-2-24h")
        let entiere = lecture(i)

        // curseur : suit le doigt, reste après
        glisser(g, CGVector(dx: 0.2, dy: 0.5), CGVector(dx: 0.7, dy: 0.5))
        let lu = lecture(i)
        XCTAssertTrue(lu.contains(" V"), lu); XCTAssertNotEqual(lu, entiere)
        capture("12v-3-curseur")

        // écart entre deux points
        app.buttons.matching(identifier: "Écart entre deux points").element(boundBy: i).tap(); usleep(500_000)
        XCTAssertTrue(lecture(i).contains(" en "), lecture(i))
        capture("12v-4-ecart")
        app.buttons.matching(identifier: "Écart entre deux points").element(boundBy: i).tap()

        // zoom à deux doigts, puis déplacement
        g.pinch(withScale: 4, velocity: 3); sleep(1)
        XCTAssertTrue(app.buttons["Tout voir"].exists, "le zoom doit être actif")
        capture("12v-5-zoom")
        if app.buttons["Tout voir"].exists {
            let zoome = lecture(i)
            glisser(g, CGVector(dx: 0.3, dy: 0.5), CGVector(dx: 0.8, dy: 0.5))
            XCTAssertNotEqual(lecture(i), zoome, "la courbe doit se déplacer")
            capture("12v-6-deplacement")
            glisser(g, CGVector(dx: 0.3, dy: 0.5), CGVector(dx: 0.6, dy: 0.5), appui: 0.6)
            capture("12v-7-appui-long")
            g.doubleTap(); sleep(1)
            XCTAssertFalse(app.buttons["Tout voir"].exists, "double toucher : vue entière")
        }

        // 30 jours et plein écran
        app.buttons["30 jours"].tap(); sleep(1)
        capture("12v-8-30-jours")
        app.buttons.matching(identifier: "Plein écran").element(boundBy: i).tap(); sleep(2)
        capture("12v-9-plein-ecran")
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "plein écran en paysage")
        let p = app.buttons["Quitter le plein écran"]
        XCTAssertTrue(p.exists)
        let gp = surface("Batterie 12 V")
        gp.pinch(withScale: 5, velocity: 3); sleep(1)
        glisser(gp, CGVector(dx: 0.3, dy: 0.5), CGVector(dx: 0.55, dy: 0.5), appui: 0.6)
        capture("12v-10-plein-ecran-zoom")
        p.tap(); sleep(2)
        XCTAssertLessThan(app.frame.width, app.frame.height, "retour en portrait")
        capture("12v-11-retour")
    }

    func testTrajet() {
        ouvrir("trajet")
        sleep(3)
        capture("trajet-1")
        let g = surface("Puissance")
        // la carte et la courbe tiennent ensemble à l'écran : le point blanc doit être visible
        XCTAssertTrue(g.waitForExistence(timeout: 5))
        g.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["Position du curseur"].firstMatch.waitForExistence(timeout: 15), "toucher la courbe : point sur la carte")
        capture("trajet-2-carte")
        glisser(g, CGVector(dx: 0.2, dy: 0.5), CGVector(dx: 0.6, dy: 0.5))
        XCTAssertTrue(lecture(0).contains("kW") && lecture(0).contains("km/h"), lecture(0))
        capture("trajet-3-curseur")
        g.pinch(withScale: 4, velocity: 3); sleep(1)
        app.swipeUp(velocity: .slow); sleep(1)
        capture("trajet-4-courbes-synchronisees")
    }

    func testRechargeMaison() {
        ouvrir("maison")
        capture("maison-1-liste")
        // la première cellule est le titre de la section
        app.buttons.matching(NSPredicate(format: "label CONTAINS '3,61'")).firstMatch.tap(); sleep(2)
        capture("maison-2-detail")
        let g = surface("Puissance")
        XCTAssertTrue(g.waitForExistence(timeout: 15))
        glisser(g, CGVector(dx: 0.2, dy: 0.5), CGVector(dx: 0.7, dy: 0.5))
        XCTAssertTrue(lecture(0).contains("kW"), lecture(0))
        capture("maison-3-curseur")
        // en français : « Retour » sur iOS 18, « Précédent » (une flèche seule) sur iOS 27
        let retour = app.navigationBars.buttons.element(boundBy: 0).label
        XCTAssertTrue(["Retour", "Précédent"].contains(retour), retour)
    }

    func testBarres() {
        for (e, dx) in [("temperature", 0.35), ("vitesse", 0.4), ("bilans", 0.4)] {
            ouvrir(e)
            capture(e + "-1")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.33)).tap(); sleep(1)
            capture(e + "-2-barre")
        }
    }

    func testAutresCourbes() {
        for (e, nom) in [("soh", "État de santé"), ("pneus", "Pression des pneus"), ("bornes", "Comparer les bornes"), ("recharge", "Puissance"), ("encours", "Puissance")] {
            ouvrir(e)
            let g = surface(nom)
            XCTAssertTrue(g.waitForExistence(timeout: 5), e)
            glisser(g, CGVector(dx: 0.2, dy: 0.5), CGVector(dx: 0.6, dy: 0.5))
            capture(e)
        }
        ouvrir("sante")
        app.swipeUp()
        capture("sante")
    }
}
