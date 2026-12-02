import SwiftUI
import UIKit

enum AppScreen {
    case profile
    case hub
    case prep
    case training
    case summary
}

@main
struct TopTrainingApp: App {
    @UIApplicationDelegateAdaptor(AppOrientationDelegate.self) var appDelegate
    @StateObject private var store = LocalSessionStore()
    @StateObject private var gameEngine = GameEngine()
    @StateObject private var thermalManager = ThermalManager()

    @State private var screen: AppScreen = .profile
    @State private var activePlayer: String = "Lukas"
    @State private var selectedLevel: DifficultyLevel = .basico
    @State private var targetZone: Int = 0
    @State private var sourceMode: TrainingSourceMode = .liveCamera
    @State private var selectedGalleryVideoURL: URL? = nil
    @State private var lastSession: TrainingSession? = nil

    var body: some Scene {
        WindowGroup {
            ZStack {
                StealthTheme.obsidian.ignoresSafeArea()

                switch screen {
                case .profile:
                    ProfileSelectView(
                        store: store,
                        activePlayer: $activePlayer,
                        onContinue: { name in
                            let prof = store.getOrCreateProfile(named: name)
                            activePlayer = prof.name
                            navigate(to: .hub)
                        }
                    )

                case .hub:
                    PlayerHubView(
                        store: store,
                        playerName: activePlayer,
                        onStartTraining: { navigate(to: .prep) },
                        onOpenRanking: { navigate(to: .summary) },
                        onSwitchProfile: { navigate(to: .profile) }
                    )

                case .prep:
                    CourtPrepView(
                        level: $selectedLevel,
                        targetZone: $targetZone,
                        sourceMode: $sourceMode,
                        selectedVideoURL: $selectedGalleryVideoURL,
                        onBack: { navigate(to: .hub) },
                        onStart: {
                            gameEngine.startSession(level: selectedLevel, targetZone: targetZone)
                            navigate(to: .training)
                        }
                    )

                case .training:
                    LiveTrainingView(
                        gameEngine: gameEngine,
                        thermalManager: thermalManager,
                        playerName: activePlayer,
                        level: selectedLevel,
                        targetZone: targetZone,
                        sourceMode: sourceMode,
                        galleryVideoURL: selectedGalleryVideoURL,
                        onFinish: { session in
                            store.recordSession(session)
                            lastSession = session
                            navigate(to: .summary)
                        },
                        onCancel: { navigate(to: .prep) }
                    )

                case .summary:
                    SessionSummaryView(
                        store: store,
                        lastSession: lastSession,
                        initialLevel: selectedLevel,
                        onNewTraining: { navigate(to: .prep) },
                        onBackToHub: { navigate(to: .hub) }
                    )
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private func navigate(to next: AppScreen) {
        if next == .training {
            // Permite Retrato OU Paisagem livremente na tela cheia de Treino/Vídeo
            AppOrientationDelegate.orientationLock = .allButUpsideDown
        } else {
            AppOrientationDelegate.orientationLock = .portrait
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            screen = next
        }
    }
}
