import SwiftUI
import UIKit
import AVFoundation

/// Tela 4 (Paisagem 16:9) — Otimizada para tela compacta do iPhone SE 2 (4.7" / A13 Bionic).
/// Layout limpo em 2 colunas (Câmera/Vídeo à esquerda + Placar e Mini-Quadra 2D à direita),
/// com Detecção Automática da Quadra (14 Keypoints) + Arraste Manual dos 4 Cantos e Proteção Térmica.
struct LiveTrainingView: View {
    @ObservedObject var gameEngine: GameEngine
    @ObservedObject var thermalManager: ThermalManager

    let playerName: String
    let level: DifficultyLevel
    let targetZone: Int
    let sourceMode: TrainingSourceMode
    let galleryVideoURL: URL?
    let onFinish: (TrainingSession) -> Void
    let onCancel: () -> Void

    @StateObject private var cameraEngine = CameraEngine()
    private let ballTracker = BallTrackerCoreML()
    private let courtDetector = CourtDetectorCoreML()
    private let homography = HomographyEngine()
    private let physics = BouncePhysicsEngine()
    private let motionGuard = MotionGuard()

    @State private var courtCorners: [CGPoint] = [
        CGPoint(x: 0.19, y: 0.80),
        CGPoint(x: 0.81, y: 0.80),
        CGPoint(x: 0.74, y: 0.48),
        CGPoint(x: 0.26, y: 0.48)
    ]
    @State private var isEditingCorners: Bool = false
    @State private var needsCourtRecalibration: Bool = true
    @State private var lastBallPoint: CGPoint? = nil
    @State private var statusBadge: String = "Calibrando quadra..."
    @State private var galleryProgress: Double = 0.0

    var body: some View {
        HStack(spacing: 10) {
            // COLUNA 1: PALCO DA CÂMERA / VÍDEO + OVERLAY DOS 4 CANTOS
            ZStack {
                if sourceMode == .liveCamera {
                    CameraPreviewLayer(session: cameraEngine.session)
                        .opacity(thermalManager.isEconomyModeActive ? 0.25 : 1.0)
                } else {
                    StealthTheme.surface
                    VStack(spacing: 12) {
                        ProgressView(value: galleryProgress)
                            .tint(StealthTheme.emerald)
                            .frame(width: 220)
                        Text("Analisando vídeo da Galeria (\(Int(galleryProgress * 100))%)")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                    }
                }

                // Polígono da Quadra + Pontos Arrastáveis (Fallback Manual)
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let pts = courtCorners.map { CGPoint(x: $0.x * w, y: $0.y * h) }

                    Path { path in
                        guard pts.count == 4 else { return }
                        path.move(to: pts[0])
                        path.addLine(to: pts[1])
                        path.addLine(to: pts[2])
                        path.addLine(to: pts[3])
                        path.closeSubpath()
                    }
                    .stroke(isEditingCorners ? StealthTheme.warn : StealthTheme.emerald, lineWidth: 2)

                    if let bp = lastBallPoint {
                        Circle()
                            .fill(StealthTheme.emerald)
                            .frame(width: 11, height: 11)
                            .position(x: bp.x * w, y: bp.y * h)
                    }

                    if isEditingCorners {
                        ForEach(0..<4, id: \.self) { idx in
                            Circle()
                                .fill(StealthTheme.warn)
                                .frame(width: 26, height: 26)
                                .overlay(Text("\(idx + 1)").font(.caption2.bold()).foregroundColor(.black))
                                .position(pts[idx])
                                .gesture(
                                    DragGesture()
                                        .onChanged { val in
                                            let nx = min(max(val.location.x / w, 0.02), 0.98)
                                            let ny = min(max(val.location.y / h, 0.02), 0.98)
                                            courtCorners[idx] = CGPoint(x: nx, y: ny)
                                            homography.calibrate(normalizedPoints: courtCorners)
                                        }
                                )
                        }
                    }
                }

                // Barra Discreta no Topo do Vídeo
                VStack {
                    HStack {
                        Button("←", action: {
                            stopAll()
                            onCancel()
                        })
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.65))
                        .foregroundColor(.white)
                        .clipShape(Capsule())

                        Text(statusBadge)
                            .font(.caption2.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.65))
                            .foregroundColor(StealthTheme.textPrimary)
                            .clipShape(Capsule())

                        Spacer()

                        Button(isEditingCorners ? "Travado ✓" : "Ajustar Quadra") {
                            isEditingCorners.toggle()
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isEditingCorners ? StealthTheme.warn : Color.black.opacity(0.65))
                        .foregroundColor(isEditingCorners ? .black : .white)
                        .clipShape(Capsule())
                    }
                    .padding(8)
                    Spacer()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(StealthTheme.border, lineWidth: 1))

            // COLUNA 2: PLACAR COMPACTO + MINI-QUADRA 2D DE CALOR + ENCERRAR
            VStack(spacing: 8) {
                VStack(spacing: 5) {
                    HStack {
                        Text("PONTOS").font(.system(size: 9.5, weight: .bold)).foregroundColor(StealthTheme.textSecondary)
                        Spacer()
                        Text("\(gameEngine.score)")
                            .font(.system(size: 22, weight: .heavy))
                            .foregroundColor(StealthTheme.emerald)
                    }
                    HStack {
                        miniKPI("Acertos", "\(gameEngine.hits)", StealthTheme.emerald)
                        Spacer()
                        miniKPI("Erros", "\(gameEngine.misses)", StealthTheme.danger)
                        Spacer()
                        miniKPI("Precisão", "\(Int(gameEngine.accuracy))%", .white)
                    }
                }
                .padding(9)
                .background(StealthTheme.surface)
                .cornerRadius(10)

                Court2DCanvasView(
                    level: level,
                    targetZone: targetZone,
                    events: gameEngine.events,
                    zoneStats: gameEngine.zoneStats
                )

                Text(thermalManager.statusLabel)
                    .font(.system(size: 10))
                    .foregroundColor(thermalManager.isEconomyModeActive ? StealthTheme.warn : StealthTheme.textSecondary)

                Button {
                    stopAll()
                    let summary = gameEngine.buildSessionSummary(playerName: playerName, sourceMode: sourceMode)
                    onFinish(summary)
                } label: {
                    Text("Concluir")
                        .font(.footnote.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(StealthTheme.emerald)
                        .foregroundColor(.black)
                        .cornerRadius(9)
                }
            }
            .frame(width: 175)
        }
        .padding(8)
        .onAppear(perform: startPipeline)
        .onDisappear(perform: stopAll)
    }

    private func miniKPI(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(label).font(.system(size: 8.5)).foregroundColor(StealthTheme.textSecondary)
            Text(value).font(.caption2.bold()).foregroundColor(color)
        }
    }

    private func startPipeline() {
        ballTracker.reset()
        physics.reset()
        homography.calibrate(normalizedPoints: courtCorners)

        motionGuard.onTripodMoved = {
            needsCourtRecalibration = true
            statusBadge = "Tripé mexeu • Recalibrando..."
        }
        motionGuard.startMonitoring()

        if sourceMode == .liveCamera {
            cameraEngine.onFrameCaptured = { buffer, idx, ts in
                let skip = thermalManager.recommendedInferenceSkip
                guard idx % skip == 0 else { return }
                handleVideoFrame(buffer: buffer, frameIdx: idx, timestamp: ts)
            }
            cameraEngine.configureAndStart()
        } else if let url = galleryVideoURL {
            statusBadge = "Analisando vídeo..."
            cameraEngine.processGalleryVideo(
                url: url,
                onFrame: { buffer, idx, ts, progress in
                    handleVideoFrame(buffer: buffer, frameIdx: idx, timestamp: ts)
                    DispatchQueue.main.async { galleryProgress = progress }
                },
                onComplete: {
                    let summary = gameEngine.buildSessionSummary(playerName: playerName, sourceMode: sourceMode)
                    onFinish(summary)
                }
            )
        }
    }

    private func handleVideoFrame(buffer: CVPixelBuffer, frameIdx: Int, timestamp: Double) {
        if needsCourtRecalibration && !isEditingCorners {
            needsCourtRecalibration = false
            if let autoCorners = courtDetector.detectHalfCourtCorners(in: buffer) {
                homography.calibrate(normalizedPoints: autoCorners)
                motionGuard.lockCurrentPosition()
                DispatchQueue.main.async {
                    courtCorners = autoCorners
                    statusBadge = ballTracker.isModelLoaded ? "Quadra Auto ✓ • WASB Ativo" : "Aguardando .mlpackage"
                }
            } else {
                DispatchQueue.main.async {
                    statusBadge = "Quadra Manual (toque 'Ajustar Quadra')"
                }
            }
        }

        guard let obs = ballTracker.detectBall(in: buffer, frameIndex: frameIdx, timestampSec: timestamp) else {
            return
        }

        DispatchQueue.main.async { lastBallPoint = obs.point }

        if let bounce = physics.appendAndDetectBounce(obs) {
            DispatchQueue.main.async {
                _ = gameEngine.evaluateBounce(bounce, homography: homography)
            }
        }
    }

    private func stopAll() {
        cameraEngine.stop()
        motionGuard.stopMonitoring()
    }
}

struct CameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.previewLayer.connection?.videoOrientation = .landscapeRight
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
