import Foundation
import Combine
import AVFoundation
import CoreVideo
import ImageIO
import UIKit

enum TrainingStage {
    case cameraSetup
    case cameraCountdown
    case cameraRecording
    case galleryReadyToAnalyze
    case analyzing
    case reviewing
}

struct TimedBallPoint {
    let timeSec: Double
    let point: CGPoint
}

/// Controlador dedicado (`@StateObject`) que orquestra:
/// 1. Modo Câmera Híbrido Inteligente (Calibra Quadra -> Contagem c/ Bipes -> Gravação HEVC + Pré-Análise WASB paralela c/ Fallback Térmico -> Revisão instantânea)
/// 2. Modo Vídeo da Galeria (1º frame c/ Quadra + Recalibrar IA + Lupa 3× -> Análise WASB -> Revisão)
/// 3. Filtro "Só onde existe a bola" (pulo automático no Player + Exportação física compacta p/ Galeria).
final class TrainingPipelineController: ObservableObject {
    @Published var stage: TrainingStage = .cameraSetup
    @Published var courtCorners: [CGPoint] = [
        CGPoint(x: 0.19, y: 0.80),
        CGPoint(x: 0.81, y: 0.80),
        CGPoint(x: 0.74, y: 0.48),
        CGPoint(x: 0.26, y: 0.48)
    ]
    @Published var isEditingCorners: Bool = false
    @Published var isRecalibratingCourt: Bool = false
    @Published var statusBadge: String = "Preparando..."

    // Preview congelado (usado na Galeria e também na Lupa 3× ao ajustar cantos na Câmera)
    @Published var previewImage: UIImage? = nil
    @Published var videoAspectRatio: CGFloat = 16.0 / 9.0

    // Contagem regressiva & Gravação (5 / 10 / 15 min)
    @Published var countdownRemainingSec: Int = 0
    @Published var recordingElapsedSec: Double = 0
    @Published var recordingTargetSec: Double = 300
    @Published var isScreenDimmed: Bool = false
    @Published var liveAnalysisPausedForThermal: Bool = false

    // Progresso da análise pós-vídeo (Galeria ou trecho restante após pausa térmica)
    @Published var analysisProgress: Double = 0.0
    @Published var analysisTitle: String = "Analisando trajetória no Neural Engine"

    // Rastro Hawk-Eye Minimal Pro (últimos 7 pontos)
    @Published var activeTrail: [CGPoint] = []

    // Player de revisão unificado + Filtro "Só com bola"
    @Published var player: AVPlayer? = nil
    @Published var isPlaying: Bool = false
    @Published var currentTimeSec: Double = 0.0
    @Published var durationSec: Double = 1.0
    @Published var activeSegments: [ActiveVideoSegment] = []
    @Published var filterBallOnly: Bool = true
    @Published var isRecordedFromCamera: Bool = false

    // Exportação compacta de lances
    @Published var isExportingClip: Bool = false
    @Published var exportStatusMessage: String? = nil
    @Published var didDeleteRawRecording: Bool = false

    let cameraEngine = CameraEngine()
    let homography = HomographyEngine()
    private let ballTracker = BallTrackerCoreML()
    private let courtDetector = CourtDetectorCoreML()
    private let physics = BouncePhysicsEngine()
    private let motionGuard = MotionGuard()

    private let analysisQueue = DispatchQueue(label: "br.ufsc.toptraining.wasbQueue", qos: .userInitiated)
    private let analysisLock = NSLock()
    private var isAnalyzingFrame: Bool = false
    private var thermalPauseStartSec: Double? = nil

    private var activeVideoURL: URL? = nil
    private var rawCameraRecordingURL: URL? = nil
    private var galleryOrientation: CGImagePropertyOrientation = .up

    private var ballTimeline: [TimedBallPoint] = []
    private var pendingBounces: [BallObservation] = []

    private var countdownTimer: Timer? = nil
    private var recordingTimer: Timer? = nil
    private var timeObserverToken: Any? = nil
    private var endObserver: NSObjectProtocol? = nil
    private var savedBrightness: CGFloat? = nil

    private weak var gameEngine: GameEngine? = nil
    private weak var thermalManager: ThermalManager? = nil
    private weak var settings: AppSettings? = nil
    private var sessionLevel: DifficultyLevel = .basico
    private var sessionTargetZone: Int = 0

    var activeSegmentsTotalSec: Double {
        activeSegments.reduce(0) { $0 + $1.durationSec }
    }

    // MARK: - Configuração Inicial da Tela
    func configure(
        sourceMode: TrainingSourceMode,
        galleryURL: URL?,
        durationOption: TrainingDurationOption,
        gameEngine: GameEngine,
        thermalManager: ThermalManager,
        settings: AppSettings,
        level: DifficultyLevel,
        targetZone: Int
    ) {
        self.gameEngine = gameEngine
        self.thermalManager = thermalManager
        self.settings = settings
        self.sessionLevel = level
        self.sessionTargetZone = targetZone
        self.recordingTargetSec = durationOption.seconds
        self.isRecordedFromCamera = (sourceMode == .liveCamera)
        self.didDeleteRawRecording = false
        self.exportStatusMessage = nil

        stopAll()
        ballTracker.reset()
        physics.reset()
        ballTimeline.removeAll()
        pendingBounces.removeAll()
        activeTrail.removeAll()
        activeSegments.removeAll()
        homography.calibrate(normalizedPoints: courtCorners)

        if sourceMode == .liveCamera {
            stage = .cameraSetup
            statusBadge = "Calibrando quadra..."
            ToneCuePlayer.prepareAudioSession()

            cameraEngine.onFirstPreviewFrame = { [weak self] buffer, size in
                guard let self else { return }
                DispatchQueue.main.async {
                    if size.width > 0 && size.height > 0 {
                        self.videoAspectRatio = size.width / size.height
                    }
                }
                self.runCourtCalibration(on: buffer, orientation: .up)
            }

            cameraEngine.configureAndStart(targetFPS: settings.recordingFPS.rawValue)
        } else if let url = galleryURL {
            activeVideoURL = url
            stage = .galleryReadyToAnalyze
            statusBadge = "Detectando quadra..."
            cameraEngine.extractPreviewFrame(url: url, atSec: 0.25) { [weak self] image, buffer, size, orient in
                guard let self else { return }
                self.galleryOrientation = orient
                if size.width > 0 && size.height > 0 {
                    self.videoAspectRatio = size.width / size.height
                }
                self.previewImage = image
                if let buf = buffer {
                    self.runCourtCalibration(on: buf, orientation: orient)
                } else {
                    self.statusBadge = "Ajuste os 4 cantos em 'Quadra'"
                }
            }
        }
    }

    // MARK: - Calibração Manual & Botão "Recalibrar IA"
    func updateCorner(index: Int, to normalizedPoint: CGPoint) {
        guard index >= 0 && index < 4 else { return }
        courtCorners[index] = normalizedPoint
        homography.calibrate(normalizedPoints: courtCorners)
    }

    /// Captura snapshot da câmera quando o usuário entra no modo 'Quadra' (para alimentar a Lupa 3×).
    func toggleCornerEditing() {
        isEditingCorners.toggle()
        if isEditingCorners && stage == .cameraSetup {
            cameraEngine.captureCurrentSnapshot { [weak self] img, _, size in
                guard let self else { return }
                if let img { self.previewImage = img }
                if size.width > 0 && size.height > 0 {
                    self.videoAspectRatio = size.width / size.height
                }
            }
        }
    }

    /// Re-executa o modelo `CourtKeypoints` (14 pontos) sob demanda no frame atual da Câmera ou do Vídeo.
    func recalibrateCourtAI() {
        guard !isRecalibratingCourt else { return }
        isRecalibratingCourt = true
        statusBadge = "Recalibrando quadra (IA)..."

        if stage == .cameraSetup {
            cameraEngine.captureCurrentSnapshot { [weak self] img, buf, size in
                guard let self else { return }
                if let img { self.previewImage = img }
                if size.width > 0 && size.height > 0 {
                    self.videoAspectRatio = size.width / size.height
                }
                if let buf {
                    self.runCourtCalibration(on: buf, orientation: .up)
                } else {
                    self.isRecalibratingCourt = false
                    self.statusBadge = "Sem frame disponível"
                }
            }
        } else if let url = activeVideoURL {
            let sampleTime = (stage == .reviewing) ? currentTimeSec : 0.4
            cameraEngine.extractPreviewFrame(url: url, atSec: sampleTime) { [weak self] img, buf, size, orient in
                guard let self else { return }
                self.galleryOrientation = orient
                if let img { self.previewImage = img }
                if size.width > 0 && size.height > 0 {
                    self.videoAspectRatio = size.width / size.height
                }
                if let buf {
                    self.runCourtCalibration(on: buf, orientation: orient)
                } else {
                    self.isRecalibratingCourt = false
                    self.statusBadge = "Ajuste manual em 'Quadra'"
                }
            }
        } else {
            isRecalibratingCourt = false
        }
    }

    private func runCourtCalibration(on buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.courtDetector.detectHalfCourtCorners(in: buffer, orientation: orientation)
            DispatchQueue.main.async {
                self.isRecalibratingCourt = false
                if let res = result {
                    self.courtCorners = res.corners
                    self.homography.calibrate(normalizedPoints: res.corners)
                    self.statusBadge = "Quadra Auto (\(res.detectedCount)/14) ✓"
                } else {
                    self.statusBadge = "Ajuste os 4 cantos em 'Quadra'"
                }
            }
        }
    }

    // MARK: - Fluxo Câmera: Contagem Regressiva -> Gravação Híbrida -> Revisão Instantânea
    func startCameraCountdown() {
        guard stage == .cameraSetup else { return }
        isEditingCorners = false
        homography.calibrate(normalizedPoints: courtCorners)

        let delaySec = settings?.countdownDelay.rawValue ?? 15
        if delaySec <= 0 {
            beginHybridRecording()
            return
        }

        stage = .cameraCountdown
        countdownRemainingSec = delaySec
        statusBadge = "Posicione-se na quadra..."
        UIApplication.shared.isIdleTimerDisabled = true

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.countdownRemainingSec -= 1
            if self.countdownRemainingSec > 0 && self.countdownRemainingSec <= 3 {
                if self.settings?.beepEnabled == true {
                    ToneCuePlayer.playCountdownTick()
                }
            }
            if self.countdownRemainingSec <= 0 {
                timer.invalidate()
                self.countdownTimer = nil
                self.beginHybridRecording()
            }
        }
    }

    func skipCountdownAndRecordNow() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        beginHybridRecording()
    }

    func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        UIApplication.shared.isIdleTimerDisabled = false
        stage = .cameraSetup
        statusBadge = "Quadra pronta • Toque em Gravar"
    }

    private func beginHybridRecording() {
        guard let gameEngine = self.gameEngine else { return }
        stage = .cameraRecording
        recordingElapsedSec = 0
        thermalPauseStartSec = nil
        liveAnalysisPausedForThermal = false

        ballTracker.reset()
        physics.reset()
        ballTimeline.removeAll()
        pendingBounces.removeAll()
        activeTrail.removeAll()
        homography.calibrate(normalizedPoints: courtCorners)
        gameEngine.startSession(level: sessionLevel, targetZone: sessionTargetZone)

        UIApplication.shared.isIdleTimerDisabled = true
        if settings?.beepEnabled == true {
            ToneCuePlayer.playRecordingStarted()
        }
        if settings?.dimScreenDuringRecording == true {
            applyScreenDim(true)
        }

        statusBadge = "Gravando + Pré-análise WASB"

        // Monitora se o tripé mexer durante a gravação
        motionGuard.lockCurrentPosition()
        motionGuard.startMonitoring()

        // Pré-análise WASB em fila dedicada (NUNCA bloqueia a gravação de vídeo!)
        cameraEngine.onRecordingFrame = { [weak self] buffer, frameIdx, relSec in
            guard let self else { return }

            // Se iOS entrar em estado térmico sério/crítico, pausa a pré-análise ao vivo
            // mas mantém a gravação 100% estável; o trecho faltante será finalizado no fim!
            if self.thermalManager?.isEconomyModeActive == true {
                if self.thermalPauseStartSec == nil {
                    self.thermalPauseStartSec = max(0, relSec - 0.1)
                    DispatchQueue.main.async {
                        self.liveAnalysisPausedForThermal = true
                        self.statusBadge = "Modo Eco Térmico • Gravando vídeo"
                    }
                }
                return
            }

            // Se já entrou em fallback térmico, deixa o restante para o pós-processamento contínuo
            if self.thermalPauseStartSec != nil { return }

            self.analysisLock.lock()
            let busy = self.isAnalyzingFrame
            if !busy { self.isAnalyzingFrame = true }
            self.analysisLock.unlock()
            if busy { return }

            self.analysisQueue.async { [weak self] in
                guard let self else { return }
                defer {
                    self.analysisLock.lock()
                    self.isAnalyzingFrame = false
                    self.analysisLock.unlock()
                }
                if let obs = self.ballTracker.detectBall(in: buffer, frameIndex: frameIdx, timestampSec: relSec, orientation: .up) {
                    self.ballTimeline.append(TimedBallPoint(timeSec: relSec, point: obs.point))
                    if let bounce = self.physics.appendAndDetectBounce(obs) {
                        self.pendingBounces.append(bounce)
                        DispatchQueue.main.async {
                            _ = self.gameEngine?.evaluateBounce(bounce, homography: self.homography)
                        }
                    }
                }
            }
        }

        let targetFPS = settings?.recordingFPS.rawValue ?? 30
        cameraEngine.startRecording(targetFPS: targetFPS)

        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.recordingElapsedSec += 0.5
            if self.recordingElapsedSec >= self.recordingTargetSec {
                timer.invalidate()
                self.recordingTimer = nil
                self.finishCameraRecording()
            }
        }
    }

    /// Acorda ou escurece temporariamente a tela durante a gravação ao tocar na tela.
    func toggleRecordingScreenDim() {
        applyScreenDim(!isScreenDimmed)
    }

    func finishCameraRecording() {
        guard stage == .cameraRecording else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        motionGuard.stopMonitoring()
        cameraEngine.onRecordingFrame = nil
        applyScreenDim(false)
        UIApplication.shared.isIdleTimerDisabled = false

        if settings?.beepEnabled == true {
            ToneCuePlayer.playRecordingFinished()
        }

        statusBadge = "Finalizando gravação..."
        cameraEngine.stopRecording { [weak self] recordedURL, totalDur in
            guard let self else { return }
            self.cameraEngine.stop()

            guard let recURL = recordedURL else {
                self.stage = .cameraSetup
                self.statusBadge = "Falha ao salvar gravação"
                return
            }

            self.activeVideoURL = recURL
            self.rawCameraRecordingURL = recURL
            self.durationSec = max(0.1, totalDur)

            // Aguarda qualquer último frame ainda na fila de pré-análise
            self.analysisQueue.async { [weak self] in
                guard let self else { return }
                DispatchQueue.main.async {
                    if let pauseStart = self.thermalPauseStartSec, pauseStart < totalDur - 0.5 {
                        // Fallback térmico: completa apenas o pedaço que faltou!
                        self.finishPendingTailAnalysis(url: recURL, fromSec: pauseStart)
                    } else {
                        // 100% pré-analisado durante a gravação -> revisão INSTANTÂNEA!
                        self.finalizeReviewWithComputedSegments(url: recURL, totalDuration: totalDur)
                    }
                }
            }
        }
    }

    private func finishPendingTailAnalysis(url: URL, fromSec: Double) {
        stage = .analyzing
        analysisProgress = 0.0
        analysisTitle = "Completando trecho final pós-pausa térmica"
        statusBadge = "Completando análise WASB..."
        ballTracker.reset()
        physics.reset()

        var tailBounces: [BallObservation] = []

        cameraEngine.processVideoRange(
            url: url,
            startTimeSec: fromSec,
            onFrame: { [weak self] buffer, idx, ts, progress, orient in
                guard let self else { return }
                if let obs = self.ballTracker.detectBall(in: buffer, frameIndex: idx, timestampSec: ts, orientation: orient) {
                    self.ballTimeline.append(TimedBallPoint(timeSec: ts, point: obs.point))
                    if let bounce = self.physics.appendAndDetectBounce(obs) {
                        tailBounces.append(bounce)
                    }
                }
                if idx % 3 == 0 {
                    DispatchQueue.main.async {
                        self.analysisProgress = progress
                        self.statusBadge = "Finalizando WASB • \(Int(progress * 100))%"
                    }
                }
            },
            onComplete: { [weak self] totalDuration in
                guard let self, let gameEngine = self.gameEngine else { return }
                for b in tailBounces {
                    _ = gameEngine.evaluateBounce(b, homography: self.homography)
                }
                self.finalizeReviewWithComputedSegments(url: url, totalDuration: totalDuration)
            }
        )
    }

    // MARK: - Fluxo Vídeo da Galeria: Análise Completa WASB
    func startGalleryAnalysis() {
        guard let url = activeVideoURL, let gameEngine = self.gameEngine else { return }
        isEditingCorners = false
        stage = .analyzing
        analysisProgress = 0.0
        analysisTitle = "Analisando trajetória no Neural Engine"
        statusBadge = "Analisando com WASB..."
        ballTracker.reset()
        physics.reset()
        ballTimeline.removeAll()
        pendingBounces.removeAll()
        activeTrail.removeAll()
        homography.calibrate(normalizedPoints: courtCorners)
        gameEngine.startSession(level: sessionLevel, targetZone: sessionTargetZone)

        var recordedBounces: [BallObservation] = []

        cameraEngine.processVideoRange(
            url: url,
            startTimeSec: 0.0,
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
                        self.analysisProgress = progress
                        self.statusBadge = "Analisando WASB • \(Int(progress * 100))%"
                    }
                }
            },
            onComplete: { [weak self] totalDuration in
                guard let self, let gameEngine = self.gameEngine else { return }
                for b in recordedBounces {
                    _ = gameEngine.evaluateBounce(b, homography: self.homography)
                }
                self.finalizeReviewWithComputedSegments(url: url, totalDuration: totalDuration)
            }
        )
    }

    // MARK: - Player de Revisão Unificado + Filtro "Só com bola"
    private func finalizeReviewWithComputedSegments(url: URL, totalDuration: Double) {
        self.durationSec = max(0.1, totalDuration)
        self.ballTimeline.sort { $0.timeSec < $1.timeSec }

        let ballTimes = ballTimeline.map(\.timeSec)
        let bounceTimes = (gameEngine?.events ?? []).map(\.timeSec)
        self.activeSegments = VideoClipExporter.computeActiveSegments(
            ballTimes: ballTimes,
            bounceTimes: bounceTimes,
            totalDuration: self.durationSec
        )
        self.filterBallOnly = !self.activeSegments.isEmpty

        setupReviewPlayer(url: url)
    }

    private func setupReviewPlayer(url: URL) {
        cleanupPlayer()
        let item = AVPlayerItem(url: url)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer
        self.stage = .reviewing

        let bounceCount = gameEngine?.events.count ?? 0
        self.statusBadge = "Revisão • \(bounceCount) quique(s)"

        let interval = CMTime(value: 1, timescale: 30)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            guard let self else { return }
            let t = CMTimeGetSeconds(cmTime)
            guard t.isFinite else { return }
            self.currentTimeSec = t
            self.updateTrailForReviewTime(t)

            // Pulo automático de tempos mortos quando "Só com bola" está ativado
            if self.filterBallOnly && self.isPlaying && !self.activeSegments.isEmpty {
                let insideSegment = self.activeSegments.contains { t >= $0.startSec - 0.08 && t <= $0.endSec + 0.05 }
                if !insideSegment {
                    if let nextSeg = self.activeSegments.first(where: { $0.startSec > t }) {
                        self.seek(to: nextSeg.startSec)
                    } else if let firstSeg = self.activeSegments.first {
                        self.seek(to: firstSeg.startSec)
                    }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let restartSec = (self.filterBallOnly ? self.activeSegments.first?.startSec : 0) ?? 0
            self.seek(to: restartSec)
            self.player?.play()
        }

        if filterBallOnly, let firstSeg = activeSegments.first {
            seek(to: firstSeg.startSec)
        } else if let firstBounce = gameEngine?.events.first?.timeSec, firstBounce > 1.5 {
            seek(to: max(0, firstBounce - 1.0))
        }

        avPlayer.play()
        isPlaying = true
    }

    private func updateTrailForReviewTime(_ t: Double) {
        // Rastro Hawk-Eye curto (~0.24s / últimos 7 frames)
        let windowStart = t - 0.24
        let pts = ballTimeline
            .filter { $0.timeSec >= windowStart && $0.timeSec <= t + 0.02 }
            .suffix(7)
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

    // MARK: - Exportar Vídeo Compacto "Só com Lances" + Salvar na Galeria
    func exportFilteredClipToGallery(deleteRawAfter: Bool) {
        guard let sourceURL = activeVideoURL, !isExportingClip else { return }
        isExportingClip = true
        exportStatusMessage = "Compactando apenas os lances..."

        VideoClipExporter.exportFilteredVideo(sourceURL: sourceURL, segments: activeSegments) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let exportedURL):
                self.exportStatusMessage = "Salvando na Galeria..."
                VideoClipExporter.saveToPhotoLibrary(videoURL: exportedURL) { [weak self] saveRes in
                    guard let self else { return }
                    self.isExportingClip = false
                    switch saveRes {
                    case .success:
                        if deleteRawAfter, let rawURL = self.rawCameraRecordingURL {
                            self.player?.pause()
                            self.isPlaying = false
                            try? FileManager.default.removeItem(at: rawURL)
                            self.rawCameraRecordingURL = nil
                            self.didDeleteRawRecording = true
                            self.exportStatusMessage = "Lances salvos na Galeria • Bruto apagado ✓"
                        } else {
                            self.exportStatusMessage = "Vídeo só com lances salvo na Galeria ✓"
                        }
                    case .failure(let err):
                        self.exportStatusMessage = err.localizedDescription
                    }
                    try? FileManager.default.removeItem(at: exportedURL)
                }
            case .failure(let err):
                self.isExportingClip = false
                self.exportStatusMessage = err.localizedDescription
            }
        }
    }

    // MARK: - Brilho da Tela & Limpeza
    private func applyScreenDim(_ dim: Bool) {
        DispatchQueue.main.async {
            if dim {
                if self.savedBrightness == nil {
                    self.savedBrightness = UIScreen.main.brightness
                }
                UIScreen.main.brightness = 0.04
                self.isScreenDimmed = true
            } else {
                if let orig = self.savedBrightness {
                    UIScreen.main.brightness = orig
                    self.savedBrightness = nil
                }
                self.isScreenDimmed = false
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
        countdownTimer?.invalidate()
        countdownTimer = nil
        recordingTimer?.invalidate()
        recordingTimer = nil
        cameraEngine.onRecordingFrame = nil
        cameraEngine.onFirstPreviewFrame = nil
        cameraEngine.stop()
        motionGuard.stopMonitoring()
        cleanupPlayer()
        applyScreenDim(false)
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
