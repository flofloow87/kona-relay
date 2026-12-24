import BackgroundTasks
import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    // Instancié dès le lancement, y compris quand iOS relance l'app en arrière-plan pour le BLE
    func application(_ app: UIApplication,
                     didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if DEBUG
        if EcranEssai.nom != nil { return true }       // essais sur simulateur : ni Bluetooth ni tâche de fond
        #endif
        _ = BLERelay.shared
        Store.shared.reprendre()                       // trajet ou recharge en cours si iOS avait fermé l'app
        BGTaskScheduler.shared.register(forTaskWithIdentifier: BLERelay.haTask, using: nil) { task in
            BLERelay.scheduleHA()
            let t = Task { await BLERelay.shared.fetchHA(); task.setTaskCompleted(success: true) }
            task.expirationHandler = { t.cancel() }
        }
        return true
    }

    /// Portrait partout (Info.plist), paysage pendant qu'un graphique est en plein écran
    func application(_ app: UIApplication, supportedInterfaceOrientationsFor w: UIWindow?) -> UIInterfaceOrientationMask {
        Ecran.paysage ? .landscape : app.supportedInterfaceOrientations(for: w)
    }
}

@main
struct KonaRelayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let e = EcranEssai.nom { EcranEssai(e) } else { app }
            #else
            app
            #endif
        }
    }

    private var app: some View {
        ContentView().environmentObject(BLERelay.shared).environmentObject(Store.shared)
            .onOpenURL { BLERelay.shared.demanderConfig($0) }
    }
}
