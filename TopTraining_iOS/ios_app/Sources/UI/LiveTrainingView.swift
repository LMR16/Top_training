import SwiftUI
import UIKit
import AVFoundation

/// Tela 4 — 100% Full-Screen (Retrato ou Paisagem) com:
/// - Modo Câmera Híbrido Inteligente (Calibra Quadra -> Contagem c/ Bipes -> Gravação HEVC escurecida + Pré-Análise WASB -> Revisão Instantânea)
/// - Visual Hawk-Eye Minimal Pro (micro-anel fino, rastro ultrafino, elipse achatada no piso com pulso que some após ~2s)
/// - Calibração com Botão 'Recalibrar IA' + Lupa Flutuante 3× com Mira '+' + Zoom por Pinça até 4×
/// - Filtro 'Só com bola' no Player + Exportar Vídeo Compacto p/ Galeria.
struct LiveTrainingView: View {
    @ObservedObject var gameEngine: GameEngine
    @ObservedObject var thermalManager: ThermalManager
    @ObservedObject var settings: AppSettings

    let playerName: String
    let level: DifficultyLevel
    let targetZone: Int
    let sourceMode: TrainingSourceMode
    let durationOption: TrainingDurationOption
    let galleryVideoURL: URL?
    let onFinish: (TrainingSession) -> Void
    let onCancel: () -> Void

    @StateObject private var controller = TrainingPipelineController()
    @State private var showMiniCourt: Bool = false
    @State private var showExportOptions: Bool = false

    // Zoom & Pan para ajuste fino dos 4 cantos no modo 'Quadra'
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    // Lupa flutuante 3× ativa durante o arrasto de um canto
    @State private var draggingCornerIdx: Int? = nil
    @State private var draggingScreenPos: CGPoint = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // ==================== CAMADA 0 + 1: MÍDIA 100% TELA CHEIA + OVERLAY HAWK-EYE ====================
            GeometryReader { geo in
                let contentRect = computeMediaRect(container: geo.size, aspect: controller.videoAspectRatio)
                let isCameraPreview = (controller.stage == .cameraSetup || controller.stage == .cameraCountdown || controller.stage == .cameraRecording)
                let overlayRect = contentRect

                ZStack {
                    if isCameraPreview {
                        if controller.isEditingCorners, let snap = controller.previewImage {
                            // Congela snapshot ao entrar no modo 'Quadra' para permitir Zoom 4× + Lupa 3× com precisão milimétrica
                            Image(uiImage: snap)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: contentRect.width, height: contentRect.height)
                                .position(x: contentRect.midX, y: contentRect.midY)
                        } else {
                            CameraPreviewLayer(session: controller.cameraEngine.session)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                    } else if controller.stage == .reviewing, let avPlayer = controller.player {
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

                    courtAndTrailOverlay(in: overlayRect, containerSize: geo.size)
                }
                .scaleEffect(controller.isEditingCorners ? zoomScale : 1.0)
                .offset(controller.isEditingCorners ? panOffset : .zero)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            guard controller.isEditingCorners else { return }
                            zoomScale = min(max(lastZoomScale * value, 1.0), 4.0)
                        }
                        .onEnded { _ in
                            lastZoomScale = zoomScale
                            if zoomScale <= 1.02 { resetZoom() }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { val in
                            guard controller.isEditingCorners && zoomScale > 1.02 && draggingCornerIdx == nil else { return }
                            panOffset = CGSize(
                                width: lastPanOffset.width + val.translation.width,
                                height: lastPanOffset.height + val.translation.height
                            )
                        }
                        .onEnded { _ in
                            lastPanOffset = panOffset
                        }
                )
                .onChange(of: geo.size) { newSize in
                    if controller.stage == .cameraSetup && !controller.isEditingCorners {
                        controller.cameraEngine.updateVideoOrientation()
                        controller.videoAspectRatio = (newSize.width > newSize.height) ? (16.0 / 9.0) : (9.0 / 16.0)
                    }
                }

                // Lupa Flutuante 3× com Mira '+' (sempre acima do dedo durante arrasto de canto)
                if controller.isEditingCorners,
                   let idx = draggingCornerIdx,
                   let loupeImg = controller.previewImage {
                    let loupeY: CGFloat = draggingScreenPos.y > 145 ? draggingScreenPos.y - 95 : draggingScreenPos.y + 95
                    let loupeX: CGFloat = min(max(draggingScreenPos.x, 70), geo.size.width - 70)
                    CornerMagnifierLoupe(
                        image: loupeImg,
                        normalizedPoint: controller.courtCorners[idx],
                        cornerNumber: idx + 1
                    )
                    .position(x: loupeX, y: loupeY)
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()

            // ==================== CAMADA ESPECIAL: CONTAGEM REGRESSIVA GIGANTE ====================
            if controller.stage == .cameraCountdown {
                countdownOverlay
            }

            // ==================== CAMADA ESPECIAL: GRAVAÇÃO ESCURECIDA (MODO SOL) ====================
            if controller.stage == .cameraRecording {
                recordingOverlay
            }

            // ==================== CAMADA 2: HUD FLUTUANTE MINIMALISTA ====================
            if controller.stage != .cameraCountdown && controller.stage != .cameraRecording {
                VStack(spacing: 0) {
                    topFloatingBar
                        .padding(.horizontal, 12)
                        .padding(.top, 8)

                    statusBadgeRow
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
                            .opacity(0.92)
                            .shadow(color: .black.opacity(0.65), radius: 10)
                            .padding(.trailing, 12)
                            .padding(.bottom, 8)
                        }
                    }

                    bottomContextualControls
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }
        }
        .onChange(of: controller.isEditingCorners) { editing in
            if !editing {
                draggingCornerIdx = nil
                resetZoom()
            }
        }
        .confirmationDialog("Exportar Vídeo Só com Lances", isPresented: $showExportOptions, titleVisibility: .visible) {
            Button("Salvar Só Lances na Galeria") {
                controller.exportFilteredClipToGallery(deleteRawAfter: false)
            }
            if controller.isRecordedFromCamera && !controller.didDeleteRawRecording {
                Button("Salvar Só Lances e Apagar Vídeo Bruto", role: .destructive) {
                    controller.exportFilteredClipToGallery(deleteRawAfter: true)
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Mantém apenas os \(formatMMSS(controller.activeSegmentsTotalSec)) onde a bola aparece, removendo os tempos mortos.")
        }
        .onAppear {
            controller.configure(
                sourceMode: sourceMode,
                galleryURL: galleryVideoURL,
                durationOption: durationOption,
                gameEngine: gameEngine,
                thermalManager: thermalManager,
                settings: settings,
                level: level,
                targetZone: targetZone
            )
        }
        .onDisappear {
            controller.stopAll()
        }
    }

    // MARK: - Topo Flutuante Compacto
    private var topFloatingBar: some View {
        HStack(spacing: 7) {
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

            // Placar compacto
            HStack(spacing: 9) {
                Text("\(gameEngine.score) pts")
                    .font(.system(size: 12.5, weight: .heavy))
                    .foregroundColor(StealthTheme.emerald)
                Text("✓\(gameEngine.hits)")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(StealthTheme.emerald)
                Text("✗\(gameEngine.misses)")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(StealthTheme.hawkCoral)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.66))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))

            Spacer()

            // Botão Recalibrar IA (disponível em Pré-Gravação, Pré-Análise e durante edição de Quadra)
            if controller.stage == .cameraSetup || controller.stage == .galleryReadyToAnalyze || controller.isEditingCorners {
                Button {
                    controller.recalibrateCourtAI()
                } label: {
                    HStack(spacing: 4) {
                        if controller.isRecalibratingCourt {
                            ProgressView().scaleEffect(0.65).tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text("IA")
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.66))
                    .foregroundColor(StealthTheme.hawkLime)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(StealthTheme.hawkLime.opacity(0.35), lineWidth: 1))
                }
            }

            // Reset rápido de zoom quando está ampliado no modo Quadra
            if controller.isEditingCorners && zoomScale > 1.05 {
                Button {
                    resetZoom()
                } label: {
                    Text("1×")
                        .font(.system(size: 11.5, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.70))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
            }

            // Botão Ajustar Quadra (Lupa 3× + Zoom 4×)
            if controller.stage != .analyzing {
                Button {
                    controller.toggleCornerEditing()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.isEditingCorners ? "checkmark" : "viewfinder")
                        Text(controller.isEditingCorners ? "OK" : "Quadra")
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(controller.isEditingCorners ? StealthTheme.warn : Color.black.opacity(0.66))
                    .foregroundColor(controller.isEditingCorners ? .black : .white)
                    .clipShape(Capsule())
                }
            }

            // Mini-Quadra 2D recolhível
            Button {
                withAnimation(.spring(response: 0.25)) {
                    showMiniCourt.toggle()
                }
            } label: {
                Image(systemName: "map.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(showMiniCourt ? StealthTheme.emerald : Color.black.opacity(0.66))
                    .foregroundColor(showMiniCourt ? .black : .white)
                    .clipShape(Circle())
            }

            // Concluir (disponível na revisão ou a qualquer momento)
            if controller.stage == .reviewing {
                Button {
                    controller.stopAll()
                    let summary = gameEngine.buildSessionSummary(playerName: playerName, sourceMode: sourceMode)
                    onFinish(summary)
                } label: {
                    Text("Concluir")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(StealthTheme.emerald)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }
        }
    }

    private var statusBadgeRow: some View {
        HStack(spacing: 6) {
            Text(controller.isEditingCorners ? "Arraste os cantos (Lupa 3×) ou faça pinça p/ zoom" : controller.statusBadge)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.58))
                .foregroundColor(StealthTheme.textPrimary)
                .clipShape(Capsule())

            if let exportMsg = controller.exportStatusMessage {
                Text(exportMsg)
                    .font(.system(size: 10.5, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(StealthTheme.emerald.opacity(0.22))
                    .foregroundColor(StealthTheme.emerald)
                    .clipShape(Capsule())
            }
            Spacer()
        }
    }

    // MARK: - Overlay de Contagem Regressiva Gigante
    private var countdownOverlay: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()

            VStack(spacing: 18) {
                Text("PREPARE-SE NA QUADRA")
                    .font(.caption.bold())
                    .tracking(2)
                    .foregroundColor(StealthTheme.emerald)

                Text(formatCountdown(controller.countdownRemainingSec))
                    .font(.system(size: 86, weight: .heavy).monospacedDigit())
                    .foregroundColor(controller.countdownRemainingSec <= 3 ? StealthTheme.warn : .white)

                Text("Quadra travada ✓ • Gravação de \(durationOption.label) inicia automaticamente")
                    .font(.footnote)
                    .foregroundColor(StealthTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                HStack(spacing: 14) {
                    Button {
                        controller.cancelCountdown()
                    } label: {
                        Text("Cancelar")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.14))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }

                    Button {
                        controller.skipCountdownAndRecordNow()
                    } label: {
                        Text("Gravar Agora")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(StealthTheme.emerald)
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Overlay de Gravação (Modo Tela Escura p/ Economizar Bateria e Calor)
    private var recordingOverlay: some View {
        ZStack {
            Color.black.opacity(controller.isScreenDimmed ? 0.92 : 0.15)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    controller.toggleRecordingScreenDim()
                }

            VStack(spacing: 14) {
                if !controller.isScreenDimmed {
                    Spacer()
                }

                // Indicador REC minimalista
                HStack(spacing: 8) {
                    Circle()
                        .fill(StealthTheme.danger)
                        .frame(width: 10, height: 10)
                    Text("REC  \(formatMMSS(controller.recordingElapsedSec)) / \(formatMMSS(controller.recordingTargetSec))")
                        .font(.system(size: 16, weight: .heavy).monospacedDigit())
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.75))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(StealthTheme.danger.opacity(0.55), lineWidth: 1))

                Text(
                    controller.liveAnalysisPausedForThermal
                    ? "Modo Eco Térmico • Gravando vídeo (IA finaliza no fim)"
                    : "Pré-análise WASB paralela ativa • \(gameEngine.events.count) quique(s)"
                )
                .font(.caption.weight(.semibold))
                .foregroundColor(controller.liveAnalysisPausedForThermal ? StealthTheme.warn : StealthTheme.emerald)

                Text(controller.isScreenDimmed ? "Tela escurecida (toque p/ espiar câmera)" : "Toque na tela para escurecer")
                    .font(.caption2)
                    .foregroundColor(StealthTheme.textSecondary)

                Button {
                    controller.finishCameraRecording()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                        Text("Parar e Revisar Treino")
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(StealthTheme.danger)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.6), radius: 10)
                }
                .padding(.top, 6)
            }
            .padding(.bottom, controller.isScreenDimmed ? 0 : 22)
        }
    }

    // MARK: - Overlay Visual Hawk-Eye Minimal Pro (Quadra + Micro-Bola + Rastro Ultrafino + Elipse de Quique)
    @ViewBuilder
    private func courtAndTrailOverlay(in rect: CGRect, containerSize: CGSize) -> some View {
        ZStack {
            Canvas { ctx, _ in
                let pts = controller.courtCorners.map {
                    CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
                }

                // 1. Polígono limpo da quadra calibrada (sutil na revisão, em destaque ao editar)
                if pts.count == 4 {
                    var poly = Path()
                    poly.move(to: pts[0])
                    poly.addLine(to: pts[1])
                    poly.addLine(to: pts[2])
                    poly.addLine(to: pts[3])
                    poly.closeSubpath()
                    let strokeColor: Color = controller.isEditingCorners
                        ? StealthTheme.warn
                        : (controller.stage == .reviewing ? Color.white.opacity(0.28) : StealthTheme.emerald.opacity(0.70))
                    ctx.stroke(poly, with: .color(strokeColor), lineWidth: controller.isEditingCorners ? 1.8 : 1.2)
                }

                // 2. Rastro ultrafino Hawk-Eye Minimal Pro (espessura 0.7 -> 2.2 pt, 7 frames)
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
                            with: .color(StealthTheme.hawkLime.opacity(0.10 + 0.62 * t)),
                            style: StrokeStyle(lineWidth: CGFloat(0.7 + t * 1.5), lineCap: .round)
                        )
                    }
                }

                // 3. Micro-anel preciso na bola (raio ~3.2 pt — nada de bolão gigante!)
                if let head = trail.last {
                    let microRing = CGRect(x: head.x - 3.2, y: head.y - 3.2, width: 6.4, height: 6.4)
                    ctx.stroke(Path(ellipseIn: microRing), with: .color(StealthTheme.hawkLime), lineWidth: 1.2)
                    let core = CGRect(x: head.x - 1.2, y: head.y - 1.2, width: 2.4, height: 2.4)
                    ctx.fill(Path(ellipseIn: core), with: .color(.white))
                }

                // 4. Marcação de Quique Hawk-Eye: elipse achatada no piso com pulso suave que some após ~2.2s
                if controller.stage == .reviewing {
                    let now = controller.currentTimeSec
                    for ev in gameEngine.events {
                        let age = now - ev.timeSec
                        guard age >= -0.05 && age <= 2.2 else { continue }

                        let fade: Double = age < 1.3 ? 1.0 : max(0.0, 1.0 - (age - 1.3) / 0.9)
                        let pt = CGPoint(
                            x: rect.minX + CGFloat(ev.pixelU) * rect.width,
                            y: rect.minY + CGFloat(ev.pixelV) * rect.height
                        )
                        let col = ev.isHit ? StealthTheme.emerald : StealthTheme.hawkCoral

                        // Pulso concêntrico sutil nos primeiros 0.45s do impacto
                        if age >= 0 && age <= 0.45 {
                            let p = age / 0.45
                            let rx = CGFloat(7.5 + p * 12.0)
                            let ry = CGFloat(3.5 + p * 5.5)
                            let pulseRect = CGRect(x: pt.x - rx, y: pt.y - ry, width: rx * 2, height: ry * 2)
                            ctx.stroke(Path(ellipseIn: pulseRect), with: .color(col.opacity((1.0 - p) * 0.75)), lineWidth: 1.2)
                        }

                        // Elipse achatada em perspectiva simulando a marca da bola na quadra
                        let markRect = CGRect(x: pt.x - 7.5, y: pt.y - 3.4, width: 15.0, height: 6.8)
                        ctx.fill(Path(ellipseIn: markRect), with: .color(col.opacity(0.32 * fade)))
                        ctx.stroke(Path(ellipseIn: markRect), with: .color(col.opacity(0.95 * fade)), lineWidth: 1.3)

                        let centerDot = CGRect(x: pt.x - 1.6, y: pt.y - 1.6, width: 3.2, height: 3.2)
                        ctx.fill(Path(ellipseIn: centerDot), with: .color(.white.opacity(0.95 * fade)))

                        // Micro-badge limpo logo acima da elipse
                        ctx.draw(
                            Text("#\(ev.shotNumber)").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.9 * fade)),
                            at: CGPoint(x: pt.x, y: pt.y - 11)
                        )
                    }
                }
            }
            .allowsHitTesting(false)

            // Alças vazadas de precisão nos 4 cantos (só interativas quando 'Quadra' está ativado)
            if controller.isEditingCorners {
                ForEach(0..<4, id: \.self) { idx in
                    let pt = CGPoint(
                        x: rect.minX + controller.courtCorners[idx].x * rect.width,
                        y: rect.minY + controller.courtCorners[idx].y * rect.height
                    )
                    ZStack {
                        // Área de toque confortável (42×42) sem tampar visualmente a linha da quadra
                        Color.clear.frame(width: 42, height: 42)
                        Circle()
                            .stroke(StealthTheme.warn, lineWidth: 2)
                            .frame(width: 20, height: 20)
                        Circle()
                            .fill(StealthTheme.warn)
                            .frame(width: 4, height: 4)
                    }
                    .contentShape(Rectangle())
                    .position(pt)
                    .gesture(
                        DragGesture(coordinateSpace: .named("mediaSpace"))
                            .onChanged { val in
                                let nx = min(max((val.location.x - rect.minX) / max(1, rect.width), 0.01), 0.99)
                                let ny = min(max((val.location.y - rect.minY) / max(1, rect.height), 0.01), 0.99)
                                controller.updateCorner(index: idx, to: CGPoint(x: nx, y: ny))
                                draggingCornerIdx = idx
                                // Converte posição local (com zoom/pan) para coordenada na tela p/ posicionar a lupa
                                let cx = containerSize.width / 2
                                let cy = containerSize.height / 2
                                let sx = cx + (val.location.x - cx) * zoomScale + panOffset.width
                                let sy = cy + (val.location.y - cy) * zoomScale + panOffset.height
                                draggingScreenPos = CGPoint(x: sx, y: sy)
                            }
                            .onEnded { _ in
                                draggingCornerIdx = nil
                            }
                    )
                }
            }
        }
        .coordinateSpace(name: "mediaSpace")
    }

    // MARK: - Controles Flutuantes Inferiores Contextuais
    @ViewBuilder
    private var bottomContextualControls: some View {
        switch controller.stage {
        case .cameraSetup:
            HStack(spacing: 10) {
                Button {
                    controller.recalibrateCourtAI()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Recalibrar IA")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.72))
                    .foregroundColor(StealthTheme.hawkLime)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(StealthTheme.hawkLime.opacity(0.4), lineWidth: 1))
                }

                Button {
                    controller.startCameraCountdown()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "record.circle.fill")
                        Text("Gravar \(durationOption.label) (espera \(settings.countdownDelay.shortLabel))")
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(StealthTheme.emerald)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.6), radius: 10)
                }
            }

        case .galleryReadyToAnalyze:
            HStack(spacing: 10) {
                Button {
                    controller.recalibrateCourtAI()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                        Text("Recalibrar IA")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.72))
                    .foregroundColor(StealthTheme.hawkLime)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(StealthTheme.hawkLime.opacity(0.4), lineWidth: 1))
                }

                Button {
                    controller.startGalleryAnalysis()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Analisar Vídeo com WASB")
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(StealthTheme.emerald)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.6), radius: 10)
                }
            }

        case .analyzing:
            VStack(spacing: 6) {
                ProgressView(value: controller.analysisProgress)
                    .tint(StealthTheme.emerald)
                Text("\(controller.analysisTitle) (\(Int(controller.analysisProgress * 100))%)")
                    .font(.caption.bold())
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.78))
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))

        case .reviewing:
            VStack(spacing: 6) {
                // Linha 1: Filtro "Só com bola" + Botão Exportar Compacto + Chips de quiques
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        // Toggle Filtro "Só com bola" (pula tempos mortos automaticamente)
                        if !controller.activeSegments.isEmpty {
                            Button {
                                controller.filterBallOnly.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: controller.filterBallOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                    Text("Só bola (\(formatMMSS(controller.activeSegmentsTotalSec)))")
                                }
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(controller.filterBallOnly ? StealthTheme.emerald : Color.black.opacity(0.68))
                                .foregroundColor(controller.filterBallOnly ? .black : .white)
                                .clipShape(Capsule())
                            }

                            Button {
                                showExportOptions = true
                            } label: {
                                HStack(spacing: 4) {
                                    if controller.isExportingClip {
                                        ProgressView().scaleEffect(0.6).tint(.white)
                                    } else {
                                        Image(systemName: "square.and.arrow.down")
                                    }
                                    Text("Exportar Lances")
                                }
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.70))
                                .foregroundColor(StealthTheme.hawkLime)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(StealthTheme.hawkLime.opacity(0.45), lineWidth: 1))
                            }
                            .disabled(controller.isExportingClip)
                        }

                        // Pílulas de salto rápido para cada quique
                        ForEach(gameEngine.events) { ev in
                            Button {
                                controller.jumpToBounce(ev)
                            } label: {
                                Text("#\(ev.shotNumber) (\(String(format: "%.1fs", ev.timeSec))) \(ev.isHit ? "✓" : "✗")")
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.68))
                                    .foregroundColor(ev.isHit ? StealthTheme.emerald : StealthTheme.hawkCoral)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(
                                            (ev.isHit ? StealthTheme.emerald : StealthTheme.hawkCoral).opacity(0.55),
                                            lineWidth: 1
                                        )
                                    )
                            }
                        }
                    }
                }

                // Linha 2: Play/Pause + Slider de Timeline
                HStack(spacing: 10) {
                    Button {
                        controller.togglePlayPause()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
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

                    Text("\(formatMMSS(controller.currentTimeSec)) / \(formatMMSS(controller.durationSec))")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(StealthTheme.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.72))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }

        case .cameraCountdown, .cameraRecording:
            EmptyView()
        }
    }

    // MARK: - Helpers
    private func resetZoom() {
        withAnimation(.spring(response: 0.22)) {
            zoomScale = 1.0
            lastZoomScale = 1.0
            panOffset = .zero
            lastPanOffset = .zero
        }
    }

    private func formatMMSS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    private func formatCountdown(_ seconds: Int) -> String {
        if seconds >= 60 {
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        return "\(max(0, seconds))"
    }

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

/// Lupa Flutuante 3× com Mira '+' para ajuste fino dos cantos da quadra na tela pequena do iPhone SE 2.
struct CornerMagnifierLoupe: View {
    let image: UIImage
    let normalizedPoint: CGPoint
    let cornerNumber: Int

    var body: some View {
        ZStack {
            if let cropped = cropRegion() {
                Image(uiImage: cropped)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 112, height: 112)
                    .clipShape(Circle())
            } else {
                Circle().fill(Color.black.opacity(0.85)).frame(width: 112, height: 112)
            }

            // Mira de precisão '+' exatamente no centro da lupa
            Path { p in
                p.move(to: CGPoint(x: 56, y: 36))
                p.addLine(to: CGPoint(x: 56, y: 76))
                p.move(to: CGPoint(x: 36, y: 56))
                p.addLine(to: CGPoint(x: 76, y: 56))
            }
            .stroke(StealthTheme.warn, lineWidth: 1.4)
            .frame(width: 112, height: 112)

            Circle()
                .stroke(StealthTheme.warn, lineWidth: 2.5)
                .frame(width: 112, height: 112)

            Text("Canto \(cornerNumber)")
                .font(.system(size: 9.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.75))
                .foregroundColor(StealthTheme.warn)
                .clipShape(Capsule())
                .offset(y: 44)
        }
        .shadow(color: .black.opacity(0.75), radius: 10)
    }

    private func cropRegion() -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        // Janela quadrada ~12% da menor dimensão -> ampliação visual ~3× dentro da lupa de 112 pt
        let side = max(48, min(w, h) * 0.14)
        let cx = normalizedPoint.x * w
        let cy = normalizedPoint.y * h
        let cropX = min(max(0, cx - side / 2), max(0, w - side))
        let cropY = min(max(0, cy - side / 2), max(0, h - side))
        let rect = CGRect(x: cropX, y: cropY, width: min(side, w), height: min(side, h))
        guard let sub = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: sub)
    }
}

/// Preview nativo da câmera 100% tela cheia com rotação automática (Retrato ou Paisagem).
struct CameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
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
