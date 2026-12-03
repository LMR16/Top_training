import SwiftUI
import UIKit

/// Design System Stealth Dark Minimal — Mantido fiel ao app desktop Top Training.
enum StealthTheme {
    static let obsidian = Color(red: 9/255, green: 9/255, blue: 11/255)      // #09090B
    static let surface  = Color(red: 18/255, green: 18/255, blue: 21/255)    // #121215
    static let elevated = Color(red: 24/255, green: 24/255, blue: 27/255)    // #18181B
    static let border   = Color.white.opacity(0.09)
    static let emerald  = Color(red: 16/255, green: 185/255, blue: 129/255)  // #10B981
    static let danger   = Color(red: 239/255, green: 68/255, blue: 68/255)   // #EF4444
    static let warn     = Color(red: 245/255, green: 158/255, blue: 11/255)  // #F59E0B
    static let hawkLime = Color(red: 217/255, green: 249/255, blue: 157/255) // #D9F99D (Amarelo-lima tênis Hawk-Eye)
    static let hawkCoral = Color(red: 248/255, green: 113/255, blue: 113/255) // #F87171 (Coral profissional p/ erro)
    static let textPrimary   = Color(red: 250/255, green: 250/255, blue: 250/255)
    static let textSecondary = Color(red: 161/255, green: 161/255, blue: 170/255)
    static let courtOuter = Color(red: 13/255, green: 16/255, blue: 23/255)
    static let courtInner = Color(red: 19/255, green: 28/255, blue: 41/255)
}

/// Controla a orientação de tela (Retrato no Menu/Preparação | Paisagem 16:9 no Treino/Câmera).
final class AppOrientationDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait {
        didSet {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientationLock))
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}
