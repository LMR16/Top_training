import Foundation
import Combine

/// Proteção térmica em tempo real (fundamental para iPhone SE 2 / A13 Bionic sob o sol da quadra).
final class ThermalManager: ObservableObject {
    @Published private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var recommendedInferenceSkip: Int = 2 // 60 FPS câmera / 2 = 30 FPS IA
    @Published private(set) var isEconomyModeActive: Bool = false

    private var observer: NSObjectProtocol?

    init() {
        updatePolicy(for: ProcessInfo.processInfo.thermalState)
        observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updatePolicy(for: ProcessInfo.processInfo.thermalState)
        }
    }

    deinit {
        if let obs = observer { NotificationCenter.default.removeObserver(obs) }
    }

    private func updatePolicy(for state: ProcessInfo.ThermalState) {
        self.thermalState = state
        switch state {
        case .nominal, .fair:
            recommendedInferenceSkip = 2 // 30 FPS IA em câmera 60 FPS
            isEconomyModeActive = false
        case .serious:
            recommendedInferenceSkip = 3 // 20 FPS IA + escurece preview p/ reduzir calor
            isEconomyModeActive = true
        case .critical:
            recommendedInferenceSkip = 4 // Mínimo térmico (15 FPS) p/ preservar bateria e não encerrar treino
            isEconomyModeActive = true
        @unknown default:
            recommendedInferenceSkip = 2
            isEconomyModeActive = false
        }
    }

    var statusLabel: String {
        switch thermalState {
        case .nominal: return "Térmico: Normal"
        case .fair: return "Térmico: Estável"
        case .serious: return "Modo Eco Térmico"
        case .critical: return "Alerta de Calor"
        @unknown default: return "Normal"
        }
    }
}
