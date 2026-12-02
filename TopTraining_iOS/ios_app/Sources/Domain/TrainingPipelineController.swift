import Foundation
import Combine
import AVFoundation
import CoreVideo
import ImageIO
import UIKit

enum TrainingStage {
    case liveCamera
    case galleryReadyToAnalyze
    case galleryAnalyzing
    case galleryReviewing
}

struct TimedBallPoint {
    let timeSec: Double
    let point: CGPoint
}

/// Controlador dedicado (`@StateObject`) que mantém os modelos CoreML vivos fora do ciclo de re-render da View SwiftUI,
/// evitando recarregamento repetido do WASB/CourtDetector e eliminando corridas de memória.
final class TrainingPipelineController: ObservableObject {
    @Published var stage: TrainingStage = .liveCamera
    @Published var courtCorners: [CGPoint] = [
        CGPoint(x: 0.19, y: 0.80),
        CGPoint(x: 0.81, y: 0.80),
        CGPoint(x: 0.74, y: 0.48),
        CGPoint(x: 0.26, y: 0.48)
    ]
    @Published var isEditingCorners: Bool = false
    @Published var statusBadge: String = "Preparando..."
    @Published var galleryProgress: Double = 0.0
    @Published var previewImage: UIImage? = nil
    @Published var videoAspectRatio: CGFloat = 16.0 / 9.0

    // Rastro ao vivo (últimos 9 pontos)
    @Published var activeTrail: [CGPoint] = []

    // Player de revisão para Vídeo da Galeria
    @Published var player: AVPlayer? = nil
    @Published var isPlaying: Bool = false
    @Published var currentTimeSec: Double = 0.0
    @Published var durationSec: Double = 1.0

    let cameraEngine = CameraEngine()
    let homography = HomographyEngine()
    private let ballTracker = BallTrackerCoreML()
    private let courtDetector = CourtDetectorCoreML()
    private let physics = BouncePhysicsEngine()
    private let motionGuard = MotionGuard()

    private var needsCourtRecalibration: Bool = true
    private var galleryURL: URL? = nil
    private var ballTimeline: [TimedBallPoint] = []
    private var timeObserverToken: Any? = nil
    private var endObserver: NSObjectProtocol? = nil
    private weak var gameEngine: GameEngine? = nil
    private weak var thermalManager: ThermalManager? = nil
    private var sessionLevel: DifficultyLevel = .basico
    private var sessionTargetZone: Int = 0

    func configure(
        sourceMode: TrainingSourceMode,
        galleryURL: URL?,
        gameEngine: GameEngine,
        thermalManager: ThermalManager,
        level: DifficultyLevel,
        targetZone: Int
    ) {
        self.gameEngine = gameEngine
        self.thermalManager = thermalManager
        self.galleryURL = galleryURL
        self.sessionLevel = level
        self.sessionTargetZone = targetZone

        stopAll()
        ballTracker.reset()
        physics.reset()
        ballTimeline.removeAll()
        activeTrail.removeAll()
        homography.calibrate(normalizedPoints: courtCorners)

        if sourceMode == .liveCamera {
            stage = .liveCamera
            needsCourtRecalibration = true
            statusBadge = "Calibrando quadra..."

            motionGuard.onTripodMoved = { [weak self] in
                self?.needsCourtRecalibration = true
                DispatchQueue.main.async {
                    self?.statusBadge = "Tripé mexeu • Recalibrando..."
                }
            }
            motionGuard.startMonitoring()

            cameraEngine.onFrameCaptured = { [weak self] buffer, idx, ts in
                guard let self else { return }
                let skip = self.thermalManager?.recommendedInferenceSkip ?? 2
                guard idx % skip == 0 else { return }
                self.handleLiveCameraFrame(buffer: buffer, frameIdx: idx, timestamp: ts)
            }
            cameraEngine.configureAndStart()
        } else if let url = galleryURL {
            stage = .galleryReadyToAnalyze
            statusBadge = "Detectando quadra..."
            cameraEngine.extractPreviewFrame(url: url) { [weak self] image, buffer, size, orient in
                guard let self else { return }
                if size.width > 0 && size.height > 0 {
                    self.videoAspectRatio = size.width / size.height
                }
                self.previewImage = image

                if let buf = buffer {
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        guard let self else { return }
                        if let res = self.courtDetector.detectHalfCourtCorners(in: buf, orientation: orient) {
                            self.homography.calibrate(normalizedPoints: res.corners)
                            DispatchQueue.main.async {
                                self.courtCorners = res.corners
                                self.statusBadge = "Quadra Auto (\(res.detectedCount)/14) ✓"
                            }
                        } else {
                            DispatchQueue.main.async {
                                self.statusBadge = "Ajuste os 4 cantos em 'Quadra'"
                            }
                        }
                    }
                }
            }
        }
    }

    func updateCorner(index: Int, to normalizedPoint: CGPoint) {
        guard index >= 0 && index < 4 else { return }
        courtCorners[index] = normalizedPoint
        homography.calibrate(normalizedPoints: courtCorners)
    }

    /// Inicia a análise completa do Vídeo da Galeria (após o usuário confirmar os 4 cantos no 1º frame).
    func startGalleryAnalysis() {
        guard let url = galleryURL, let gameEngine = self.gameEngine else { return }
        isEditingCorners = false
        stage = .galleryAnalyzing
        galleryProgress = 0.0
        statusBadge = "Analisando com WASB..."
        ballTracker.reset()
        physics.reset()
        ballTimeline.removeAll()
        activeTrail.removeAll()
        homography.calibrate(normalizedPoints: courtCorners)
        gameEngine.startSession(level: sessionLevel, targetZone: sessionTargetZone)

        var recordedBounces: [BallObservation] = []

        cameraEngine.processGalleryVideo(
            url: url,
            onFrame: { [weak self] buffer, idx, ts, progress, orient in
                guard let self else { return }
                if let obs = self.ballTracker.detectBall(in: buffer, frameIndex: idx, timestampSec: ts, orientation: orient) {
                    self.ballTimeline.append(TimedBallPoint(timeSec: ts, point: obs.point))
                    if let bounce = self.physics.appendAndDetectBounce(obs) {
                        recordedBounces.append(bounce)
                    }
                }
                if idx % 3 == 0 {
                    DispatchQueue.main.async {
                        self.galleryProgress = progress
                        self.statusBadge = "Analisando WASB • \(Int(progress * 100))%"
                    }
                }
            },
            onComplete: { [weak self] totalDuration in
                guard let self, let gameEngine = self.gameEngine else { return }
                for b in recordedBounces {
                    _ = gameEngine.evaluateBounce(b, homography: self.homography)
                }
                self.durationSec = max(0.1, totalDuration)
                self.setupReviewPlayer(url: url, firstBounceTime: gameEngine.events.first?.timeSec)
            }
        )
    }

    private func setupReviewPlayer(url: URL, firstBounceTime: Double?) {
        cleanupPlayer()
        let item = AVPlayerItem(url: url)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer
        self.stage = .galleryReviewing
        self.statusBadge = "Revisão • \(gameEngine?.events.count ?? 0) quique(s)"

        let interval = CMTime(value: 1, timescale: 30)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            guard let self else { return }
            let t = CMTimeGetSeconds(cmTime)
            if t.isFinite {
                self.currentTimeSec = t
                self.updateTrailForReviewTime(t)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.player?.seek(to: .zero)
            self?.player?.play()
        }

        if let firstT = firstBounceTime, firstT > 1.5 {
            seek(to: max(0, firstT - 1.0))
        }
        avPlayer.play()
        isPlaying = true
    }

    private func updateTrailForReviewTime(_ t: Double) {
        // Rastro curto de ~0.30s (~9 frames a 30 FPS) antes do instante atual
        let windowStart = t - 0.30
        let pts = ballTimeline
            .filter { $0.timeSec >= windowStart && $0.timeSec <= t + 0.02 }
            .suffix(9)
            .map(\.point)
        self.activeTrail = Array(pts)
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(to timeSec: Double) {
        guard let player else { return }
        let clamped = min(max(0, timeSec), durationSec)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTimeSec = clamped
        updateTrailForReviewTime(clamped)
    }

    func jumpToBounce(_ ev: BounceEvent) {
        seek(to: max(0, ev.timeSec - 0.85))
        if !isPlaying {
            player?.play()
            isPlaying = true
        }
    }

    private func handleLiveCameraFrame(buffer: CVPixelBuffer, frameIdx: Int, timestamp: Double) {
        if needsCourtRecalibration && !isEditingCorners {
            needsCourtRecalibration = false
            if let res = courtDetector.detectHalfCourtCorners(in: buffer) {
                homography.calibrate(normalizedPoints: res.corners)
                motionGuard.lockCurrentPosition()
                DispatchQueue.main.async {
                    self.courtCorners = res.corners
                    self.statusBadge = self.ballTracker.isModelLoaded
                        ? "Quadra Auto (\(res.detectedCount)/14) • WASB"
                        : "Aguardando .mlpackage"
                }
            } else {
                DispatchQueue.main.async {
                    self.statusBadge = "Quadra Manual (toque 'Quadra')"
                }
            }
        }

        guard let obs = ballTracker.detectBall(in: buffer, frameIndex: frameIdx, timestampSec: timestamp) else {
            return
        }

        DispatchQueue.main.async {
            self.activeTrail.append(obs.point)
            if self.activeTrail.count > 9 { self.activeTrail.removeFirst() }
        }

        if let bounce = physics.appendAndDetectBounce(obs) {
            DispatchQueue.main.async {
                _ = self.gameEngine?.evaluateBounce(bounce, homography: self.homography)
            }
        }
    }

    private func cleanupPlayer() {
        if let token = timeObserverToken, let p = player {
            p.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    func stopAll() {
        cameraEngine.stop()
        motionGuard.stopMonitoring()
        cleanupPlayer()
    }
}
