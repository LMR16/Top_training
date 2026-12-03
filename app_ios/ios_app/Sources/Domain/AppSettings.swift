import Foundation
import Combine
import AudioToolbox
import AVFoundation

/// Durações suportadas para gravação de treino com câmera (protege memória/armazenamento no iPhone SE 2).
enum TrainingDurationOption: Int, CaseIterable, Identifiable, Codable {
    case fiveMin = 300
    case tenMin = 600
    case fifteenMin = 900

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .fiveMin: return "5 min"
        case .tenMin: return "10 min"
        case .fifteenMin: return "15 min"
        }
    }

    var seconds: Double { Double(rawValue) }
}

/// Opções de atraso inicial (contagem regressiva) antes de começar a gravar.
enum CountdownDelayOption: Int, CaseIterable, Identifiable {
    case zero = 0
    case fiveSec = 5
    case tenSec = 10
    case fifteenSec = 15
    case thirtySec = 30
    case oneMin = 60
    case twoMin = 120

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .zero: return "Sem espera (0s)"
        case .fiveSec: return "5 seg"
        case .tenSec: return "10 seg"
        case .fifteenSec: return "15 seg"
        case .thirtySec: return "30 seg"
        case .oneMin: return "1 min"
        case .twoMin: return "2 min"
        }
    }

    var shortLabel: String {
        switch self {
        case .zero: return "0s"
        case .fiveSec: return "5s"
        case .tenSec: return "10s"
        case .fifteenSec: return "15s"
        case .thirtySec: return "30s"
        case .oneMin: return "1 min"
        case .twoMin: return "2 min"
        }
    }
}

/// Taxa de quadros para gravação longa (30 FPS HEVC é ideal para 10–15 min no iPhone SE 2).
enum RecordingFPSOption: Int, CaseIterable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .fps30: return "1080p • 30 FPS HEVC (Recomendado)"
        case .fps60: return "1080p • 60 FPS (Maior arquivo)"
        }
    }

    var shortLabel: String { "\(rawValue) FPS" }
}

/// Preferências locais persistidas em `UserDefaults` (100% offline no iPhone).
final class AppSettings: ObservableObject {
    private enum Keys {
        static let countdownSec = "tt_countdown_sec"
        static let beepEnabled = "tt_beep_enabled"
        static let dimScreen = "tt_dim_screen_recording"
        static let recordingFPS = "tt_recording_fps"
    }

    @Published var countdownDelay: CountdownDelayOption {
        didSet { UserDefaults.standard.set(countdownDelay.rawValue, forKey: Keys.countdownSec) }
    }

    @Published var beepEnabled: Bool {
        didSet { UserDefaults.standard.set(beepEnabled, forKey: Keys.beepEnabled) }
    }

    @Published var dimScreenDuringRecording: Bool {
        didSet { UserDefaults.standard.set(dimScreenDuringRecording, forKey: Keys.dimScreen) }
    }

    @Published var recordingFPS: RecordingFPSOption {
        didSet { UserDefaults.standard.set(recordingFPS.rawValue, forKey: Keys.recordingFPS) }
    }

    init() {
        let savedDelay = UserDefaults.standard.object(forKey: Keys.countdownSec) as? Int ?? CountdownDelayOption.fifteenSec.rawValue
        self.countdownDelay = CountdownDelayOption(rawValue: savedDelay) ?? .fifteenSec

        if UserDefaults.standard.object(forKey: Keys.beepEnabled) == nil {
            self.beepEnabled = true
        } else {
            self.beepEnabled = UserDefaults.standard.bool(forKey: Keys.beepEnabled)
        }

        if UserDefaults.standard.object(forKey: Keys.dimScreen) == nil {
            self.dimScreenDuringRecording = true
        } else {
            self.dimScreenDuringRecording = UserDefaults.standard.bool(forKey: Keys.dimScreen)
        }

        let savedFPS = UserDefaults.standard.object(forKey: Keys.recordingFPS) as? Int ?? RecordingFPSOption.fps30.rawValue
        self.recordingFPS = RecordingFPSOption(rawValue: savedFPS) ?? .fps30
    }
}

/// Bipes sonoros locais no alto-falante do iPhone para contagem regressiva (3-2-1) e início/fim do treino.
enum ToneCuePlayer {
    static func prepareAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    static func playCountdownTick() {
        AudioServicesPlaySystemSound(1057) // Bip curto e limpo (Tink)
    }

    static func playRecordingStarted() {
        AudioServicesPlaySystemSound(1113) // Begin Recording tone nativo do iOS
    }

    static func playRecordingFinished() {
        AudioServicesPlaySystemSound(1114) // End Recording tone nativo do iOS
    }
}
