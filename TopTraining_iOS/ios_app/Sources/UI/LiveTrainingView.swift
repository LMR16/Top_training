import SwiftUI
import UIKit
import AVFoundation

/// Tela 4 — 100% Full-Screen (Retrato ou Paisagem) com Camada Flutuante Minimalista (HUD)
/// + Mini-Quadra 2D recolhível no canto inferior direito + Player de Revisão para Vídeos da Galeria.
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

    @StateObject private var controller = TrainingPipelineController()
    @State private var showMiniCourt: Bool = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // ==================== CAMADA 0: VÍDEO / CÂMERA 100% TELA CHEIA ====================
            GeometryReader { geo in
                let contentRect = computeMediaRect(container: geo.size, aspect: controller.videoAspectRatio)

                ZStack {
                    if sourceMode == .liveCamera {
                        CameraPreviewLayer(session: controller.cameraEngine.session)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .opacity(thermalManager.isEconomyModeActive ? 0.25 : 1.0)
                    } else if controller.stage == .galleryReviewing, let avPlayer = controller.player {
                        VideoPlayerLayerView(player: avPlayer)
                            .frame(width: contentRect.width, height: contentRect.height)
                            .position(x: contentRect.midX, y: contentRect.midY)
                    } else if let img = controller.previewImage {
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: contentRect.width, height: contentRect.height)
                            .position(x: contentRect.midX, y: contentRect.midY)
                    } else {
                        ProgressView()
                            .tint(StealthTheme.emerald)
                    }

                    // ==================== CAMADA 1: OVERLAY GEOMÉTRICO (QUADRA + RASTRO + QUIQUES) ====================
                    let overlayRect = (sourceMode == .liveCamera) ? CGRect(origin: .zero, size: geo.size) : contentRect

                    courtAndTrailOverlay(in: overlayRect)
                }
            }
            .ignoresSafeArea()

            // ==================== CAMADA 2: HUD FLUTUANTE MINIMALISTA ====================
            VStack(spacing: 0) {
                // Topo Flutuante (Placar compacto à esquerda | Ações compactas à direita)
                HStack(spacing: 8) {
                    Button {
                        controller.stopAll()
                        onCancel()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.62))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }

                    // Pílula compacta de Placar
                    HStack(spacing: 10) {
                        Text("\(gameEngine.score) pts")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(StealthTheme.emerald)
                        Text("✓\(gameEngine.hits)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(StealthTheme.emerald)
                        Text("✗\(gameEngine.misses)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(StealthTheme.danger)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.68))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))

                    Spacer()

                    // Botão Ajustar Quadra (fallback manual)
                    Button {
                        controller.isEditingCorners.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: controller.isEditingCorners ? "checkmark" : "viewfinder")
                            Text(controller.isEditingCorners ? "OK" : "Quadra")
                        }
                        .font(.system(size: 11.5, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(controller.isEditingCorners ? StealthTheme.warn : Color.black.opacity(0.62))
                        .foregroundColor(controller.isEditingCorners ? .black : .white)
                        .clipShape(Capsule())
                    }

                    // Botão recolher/abrir Mini-Quadra 2D
                    Button {
                        withAnimation(.spring(response: 0.25)) {
                            showMiniCourt.toggle()
                        }
                    } label: {
                        Image(systemName: "map.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(showMiniCourt ? StealthTheme.emerald : Color.black.opacity(0.62))
                            .foregroundColor(showMiniCourt ? .black : .white)
                            .clipShape(Circle())
                    }

                    // Botão Concluir
                    Button {
                        controller.stopAll()
                        let summary = gameEngine.buildSessionSummary(playerName: playerName, sourceMode: sourceMode)
                        onFinish(summary)
                    } label: {
                        Text("Concluir")
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(StealthTheme.emerald)
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)

                // Badge discreto de status (Quadra Auto / Térmico)
                HStack {
                    Text(controller.statusBadge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55))
                        .foregroundColor(StealthTheme.textPrimary)
                        .clipShape(Capsule())
                    if thermalManager.isEconomyModeActive {
                        Text(thermalManager.statusLabel)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(StealthTheme.warn.opacity(0.9))
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)

                Spacer()

                // Mini-Quadra 2D Recolhível (flutua no canto inferior direito apenas quando aberta!)
                if showMiniCourt {
                    HStack {
                        Spacer()
                        Court2DCanvasView(
                            level: level,
                            targetZone: targetZone,
                            events: gameEngine.events,
                            zoneStats: gameEngine.zoneStats
                        )
                        .frame(width: 128, height: 176)
                        .opacity(0.90)
                        .shadow(color: .black.opacity(0.6), radius: 10)
                        .padding(.trailing, 12)
                        .padding(.bottom, 8)
                    }
                }

                // Rodapé Flutuante Contextual (Galeria: Iniciar Análise | Progresso | Player Seek + Chips)
                bottomContextualControls
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
        }
        .onAppear {
            controller.configure(
                sourceMode: sourceMode,
                galleryURL: galleryVideoURL,
                gameEngine: gameEngine,
                thermalManager: thermalManager,
                level: level,
                targetZone: targetZone
            )
        }
        .onDisappear {
            controller.stopAll()
        }
    }

    // MARK: - Overlay de Quadra, Rastro Verde Translúcido e Quiques
    @ViewBuilder
    private func courtAndTrailOverlay(in rect: CGRect) -> some View {
        ZStack {
            Canvas { ctx, _ in
                let pts = controller.courtCorners.map {
                    CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
                }

                // Polígono sutil da quadra calibrada
                if pts.count == 4 {
                    var poly = Path()
                    poly.move(to: pts[0])
                    poly.addLine(to: pts[1])
                    poly.addLine(to: pts[2])
                    poly.addLine(to: pts[3])
                    poly.closeSubpath()
                    ctx.stroke(
                        poly,
                        with: .color(controller.isEditingCorners ? StealthTheme.warn : StealthTheme.emerald.opacity(0.75)),
                        lineWidth: controller.isEditingCorners ? 2.4 : 1.8
                    )
                }

                // Rastro cônico curto (~9 frames) e semitransparente em Verde Esmeralda (WASB)
                let trail = controller.activeTrail.map {
                    CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
                }
                if trail.count >= 2 {
                    for k in 1..<trail.count {
                        let t = Double(k) / Double(trail.count - 1)
                        let p1 = trail[k - 1]
                        let p2 = trail[k]
                        if hypot(p2.x - p1.x, p2.y - p1.y) > rect.width * 0.22 { continue }
                        var seg = Path()
                        seg.move(to: p1)
                        seg.addLine(to: p2)
                        ctx.stroke(
                            seg,
                            with: .color(StealthTheme.emerald.opacity(0.14 + 0.50 * t)),
                            style: StrokeStyle(lineWidth: CGFloat(1.5 + t * 5.0), lineCap: .round)
                        )
                    }
                }
                if let head = trail.last {
                    let halo = CGRect(x: head.x - 9, y: head.y - 9, width: 18, height: 18)
                    ctx.fill(Path(ellipseIn: halo), with: .color(StealthTheme.emerald.opacity(0.32)))
                    let dot = CGRect(x: head.x - 4.5, y: head.y - 4.5, width: 9, height: 9)
                    ctx.fill(Path(ellipseIn: dot), with: .color(StealthTheme.emerald))
                    ctx.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 1)
                }

                // Anéis de impacto dos quiques (no player de revisão, exibe quiques já ocorridos até o instante atual)
                for ev in gameEngine.events {
                    if controller.stage == .galleryReviewing && ev.timeSec > controller.currentTimeSec + 0.15 {
                        continue
                    }
                    let pt = CGPoint(
                        x: rect.minX + CGFloat(ev.pixelU) * rect.width,
                        y: rect.minY + CGFloat(ev.pixelV) * rect.height
                    )
                    let col = ev.isHit ? StealthTheme.emerald : StealthTheme.danger
                    let ring = CGRect(x: pt.x - 11, y: pt.y - 11, width: 22, height: 22)
                    ctx.stroke(Path(ellipseIn: ring), with: .color(col), lineWidth: 2)
                    let center = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                    ctx.fill(Path(ellipseIn: center), with: .color(col))
                    ctx.draw(
                        Text("#\(ev.shotNumber)").font(.system(size: 10, weight: .bold)).foregroundColor(.white),
                        at: CGPoint(x: pt.x + 18, y: pt.y - 2)
                    )
                }
            }
            .allowsHitTesting(false)

            // Alças arrastáveis dos 4 cantos (só interativas quando 'Quadra' está ativado)
            if controller.isEditingCorners {
                ForEach(0..<4, id: \.self) { idx in
                    let pt = CGPoint(
                        x: rect.minX + controller.courtCorners[idx].x * rect.width,
                        y: rect.minY + controller.courtCorners[idx].y * rect.height
                    )
                    Circle()
                        .fill(StealthTheme.warn)
                        .frame(width: 28, height: 28)
                        .overlay(Text("\(idx + 1)").font(.caption2.bold()).foregroundColor(.black))
                        .position(pt)
                        .gesture(
                            DragGesture()
                                .onChanged { val in
                                    let nx = min(max((val.location.x - rect.minX) / max(1, rect.width), 0.01), 0.99)
                                    let ny = min(max((val.location.y - rect.minY) / max(1, rect.height), 0.01), 0.99)
                                    controller.updateCorner(index: idx, to: CGPoint(x: nx, y: ny))
                                }
                        )
                }
            }
        }
    }

    // MARK: - Controles Flutuantes Inferiores (Contextual p/ Galeria)
    @ViewBuilder
    private var bottomContextualControls: some View {
        switch controller.stage {
        case .galleryReadyToAnalyze:
            HStack {
                Spacer()
                Button {
                    controller.startGalleryAnalysis()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Analisar Vídeo com WASB")
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(StealthTheme.emerald)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.6), radius: 10)
                }
                Spacer()
            }

        case .galleryAnalyzing:
            VStack(spacing: 6) {
                ProgressView(value: controller.galleryProgress)
                    .tint(StealthTheme.emerald)
                Text("Analisando trajetória no Neural Engine (\(Int(controller.galleryProgress * 100))%)")
                    .font(.caption.bold())
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.75))
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))

        case .galleryReviewing:
            VStack(spacing: 6) {
                // Pílulas de salto rápido para cada quique detectado
                if !gameEngine.events.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(gameEngine.events) { ev in
                                Button {
                                    controller.jumpToBounce(ev)
                                } label: {
                                    Text("#\(ev.shotNumber) (\(String(format: "%.1fs", ev.timeSec))) \(ev.isHit ? "✓" : "✗")")
                                        .font(.system(size: 11, weight: .bold))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Color.black.opacity(0.65))
                                        .foregroundColor(ev.isHit ? StealthTheme.emerald : StealthTheme.danger)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule().stroke(
                                                (ev.isHit ? StealthTheme.emerald : StealthTheme.danger).opacity(0.55),
                                                lineWidth: 1
                                            )
                                        )
                                }
                            }
                        }
                    }
                }

                // Barra Play/Pause + Seek
                HStack(spacing: 10) {
                    Button {
                        controller.togglePlayPause()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(StealthTheme.emerald)
                            .foregroundColor(.black)
                            .clipShape(Circle())
                    }

                    Slider(
                        value: Binding(
                            get: { controller.currentTimeSec },
                            set: { controller.seek(to: $0) }
                        ),
                        in: 0...max(0.1, controller.durationSec)
                    )
                    .tint(StealthTheme.emerald)

                    Text("\(String(format: "%.1f", controller.currentTimeSec))s / \(String(format: "%.1f", controller.durationSec))s")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(StealthTheme.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.72))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }

        case .liveCamera:
            EmptyView()
        }
    }

    /// Calcula o retângulo exato (aspect-fit) onde o vídeo é renderizado para alinhar overlay e pontos perfeitamente.
    private func computeMediaRect(container: CGSize, aspect: CGFloat) -> CGRect {
        guard container.width > 0 && container.height > 0 && aspect > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let containerAspect = container.width / container.height
        if containerAspect > aspect {
            let h = container.height
            let w = h * aspect
            return CGRect(x: (container.width - w) / 2, y: 0, width: w, height: h)
        } else {
            let w = container.width
            let h = w / aspect
            return CGRect(x: 0, y: (container.height - h) / 2, width: w, height: h)
        }
    }
}

/// Preview nativo da câmera 100% tela cheia com rotação automática (Retrato ou Paisagem).
struct CameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        let orient = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation ?? .portrait
        let avOrient: AVCaptureVideoOrientation
        switch orient {
        case .landscapeLeft: avOrient = .landscapeLeft
        case .landscapeRight: avOrient = .landscapeRight
        case .portraitUpsideDown: avOrient = .portraitUpsideDown
        default: avOrient = .portrait
        }
        if let conn = uiView.previewLayer.connection, conn.isVideoOrientationSupported {
            conn.videoOrientation = avOrient
        }
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// Player nativo AVPlayerLayer sem barras padrão do iOS (para ficar 100% integrado ao nosso HUD flutuante).
struct VideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
