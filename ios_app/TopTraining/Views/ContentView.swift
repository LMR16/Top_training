import SwiftUI
import UIKit
import AVFoundation

struct StealthTheme {
    static let obsidian = Color(red: 0.035, green: 0.035, blue: 0.043)
    static let surface = Color(red: 0.071, green: 0.071, blue: 0.082)
    static let elevated = Color(red: 0.094, green: 0.094, blue: 0.106)
    static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)
    static let emeraldDark = Color(red: 0.016, green: 0.075, blue: 0.051)
    static let danger = Color(red: 0.937, green: 0.267, blue: 0.267)
    static let textSecondary = Color(red: 0.631, green: 0.631, blue: 0.667)
    static let textMuted = Color(red: 0.443, green: 0.443, blue: 0.478)
}

enum AppScreen {
    case profile, hub, prep, training
}

struct ContentView: View {
    @StateObject private var cameraVM = CameraVisionManager()
    @StateObject private var syncService = SyncService()

    @State private var screen: AppScreen = .profile
    @State private var playerName: String = "Erik"
    @State private var level: DifficultyLevel = .basico
    @State private var targetZone: Int = 0
    @State private var soundEnabled: Bool = true
    @State private var showSyncSheet: Bool = false

    @State private var homography = HomographySolver()
    @State private var normCalibPoints: [CGPoint] = [
        CGPoint(x: 0.22, y: 0.85),
        CGPoint(x: 0.78, y: 0.85),
        CGPoint(x: 0.68, y: 0.30),
        CGPoint(x: 0.32, y: 0.30)
    ]

    @State private var score: Int = 0
    @State private var hits: Int = 0
    @State private var misses: Int = 0
    @State private var events: [BounceEvent] = []

    var accuracy: Double {
        let total = hits + misses
        return total > 0 ? (Double(hits) / Double(total)) * 100.0 : 0.0
    }

    var body: some View {
        ZStack {
            StealthTheme.obsidian.ignoresSafeArea()

            VStack(spacing: 0) {
                topHudBar
                Divider().background(Color.white.opacity(0.08))

                switch screen {
                case .profile:
                    profileView
                case .hub:
                    hubView
                case .prep:
                    prepView
                case .training:
                    trainingLiveView
                }
            }
        }
        .sheet(isPresented: $showSyncSheet) {
            syncConfigSheet
        }
        .onAppear {
            cameraVM.onBounceDetected = { obs in
                handleDetectedBounce(obs)
            }
        }
    }

    private var topHudBar: some View {
        HStack {
            if screen != .profile {
                Button {
                    if screen == .training {
                        cameraVM.stopSession()
                        screen = .prep
                    } else if screen == .prep {
                        screen = .hub
                    } else {
                        screen = .profile
                    }
                } label: {
                    Text("← Voltar")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StealthTheme.elevated)
                        .clipShape(Capsule())
                }
                .foregroundColor(.white)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(StealthTheme.emerald)
                    .frame(width: 8, height: 8)
                Text("TOP TRAINING")
                    .font(.caption.weight(.bold))
                    .tracking(1.6)
                    .foregroundColor(StealthTheme.textSecondary)
            }

            Spacer()

            Button {
                soundEnabled.toggle()
            } label: {
                Text(soundEnabled ? "Som: ON" : "Som: OFF")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(StealthTheme.elevated)
                    .clipShape(Capsule())
                    .foregroundColor(StealthTheme.textSecondary)
            }

            Button {
                showSyncSheet = true
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.bold))
                    .padding(7)
                    .background(StealthTheme.elevated)
                    .clipShape(Circle())
                    .foregroundColor(StealthTheme.emerald)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var profileView: some View {
        VStack(spacing: 20) {
            Spacer()
            VStack(spacing: 16) {
                Text("VISION AI • IPHONE 14 PRO")
                    .font(.caption2.weight(.bold))
                    .tracking(1.8)
                    .foregroundColor(StealthTheme.emerald)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(StealthTheme.emerald.opacity(0.14))
                    .clipShape(Capsule())

                Text("Top Training")
                    .font(.title.weight(.heavy))

                Text("Análise de precisão em quadra via Apple Neural Engine")
                    .font(.subheadline)
                    .foregroundColor(StealthTheme.textSecondary)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 6) {
                    Text("NOME DO JOGADOR")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(StealthTheme.textMuted)
                    TextField("Digite seu nome...", text: $playerName)
                        .padding(12)
                        .background(StealthTheme.elevated)
                        .cornerRadius(8)
                }

                Button {
                    if playerName.trimmingCharacters(in: .whitespaces).isEmpty {
                        playerName = "Erik"
                    }
                    screen = .hub
                } label: {
                    Text("Continuar →")
                        .font(.headline.weight(.bold))
                        .foregroundColor(StealthTheme.emeraldDark)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StealthTheme.emerald)
                        .cornerRadius(10)
                }
            }
            .padding(24)
            .background(StealthTheme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.08)))
            .padding(.horizontal, 20)
            Spacer()
        }
    }

    private var hubView: some View {
        VStack(spacing: 18) {
            Spacer()
            VStack(spacing: 16) {
                Text("PERFIL ATIVO")
                    .font(.caption2.weight(.bold))
                    .tracking(1.4)
                    .foregroundColor(StealthTheme.textMuted)
                Text(playerName)
                    .font(.title.weight(.heavy))

                HStack(spacing: 12) {
                    Circle()
                        .fill(cameraVM.modelLoaded ? StealthTheme.emerald : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(cameraVM.modelLoaded ? "CoreML YOLOv8 Pronto (ANE)" : "Modo Câmera / Sem .mlpackage")
                        .font(.caption)
                        .foregroundColor(StealthTheme.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(StealthTheme.elevated)
                .clipShape(Capsule())

                Button {
                    screen = .prep
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Iniciar Treino Ao Vivo")
                                .font(.headline)
                                .foregroundColor(StealthTheme.emerald)
                            Text("Escolher nível, zona-foco e abrir câmera 60 FPS")
                                .font(.caption)
                                .foregroundColor(StealthTheme.textSecondary)
                        }
                        Spacer()
                        Text("→").foregroundColor(StealthTheme.emerald)
                    }
                    .padding(16)
                    .background(StealthTheme.emerald.opacity(0.12))
                    .cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(StealthTheme.emerald.opacity(0.4)))
                }

                Button {
                    showSyncSheet = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Sincronização com PC")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Text(syncService.syncStatus)
                                .font(.caption)
                                .foregroundColor(StealthTheme.textSecondary)
                        }
                        Spacer()
                        Text("→").foregroundColor(StealthTheme.textMuted)
                    }
                    .padding(16)
                    .background(StealthTheme.elevated)
                    .cornerRadius(12)
                }
            }
            .padding(22)
            .background(StealthTheme.surface)
            .cornerRadius(16)
            .padding(.horizontal, 20)
            Spacer()
        }
    }

    private var prepView: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("1. NÍVEL DE DIVISÃO DA QUADRA")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(StealthTheme.textMuted)

                    Picker("Nível", selection: $level) {
                        ForEach(DifficultyLevel.allCases) { lvl in
                            Text(lvl.label).tag(lvl)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: level) { _ in targetZone = 0 }

                    Text("2. TOQUE NA ZONA-FOCO")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(StealthTheme.textMuted)
                        .padding(.top, 6)

                    CourtMap2DView(
                        zones: CourtGameEngine.zones(for: level),
                        targetZone: targetZone,
                        events: [],
                        onSelectZone: { zid in targetZone = zid }
                    )
                    .frame(height: 290)
                }
                .padding(18)
                .background(StealthTheme.surface)
                .cornerRadius(16)

                Button {
                    resetLiveStats()
                    applyCalibrationFromNormalized()
                    cameraVM.startSession()
                    screen = .training
                } label: {
                    Text("Abrir Câmera & Iniciar →")
                        .font(.headline.weight(.bold))
                        .foregroundColor(StealthTheme.emeraldDark)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StealthTheme.emerald)
                        .cornerRadius(10)
                }
            }
            .padding(16)
        }
    }

    private var trainingLiveView: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    kpiPill(title: "PONTOS", value: "\(score)", color: StealthTheme.emerald)
                    kpiPill(title: "ACERTOS", value: "\(hits)", color: StealthTheme.emerald)
                    kpiPill(title: "ERROS", value: "\(misses)", color: StealthTheme.danger)
                    kpiPill(title: "PRECISÃO", value: "\(Int(accuracy.rounded()))%", color: .white)
                }

                if cameraVM.tripodMovedWarning {
                    Text("Tripé movimentado (acima de 0,5°). Reajuste os 4 cantos na imagem abaixo.")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.black)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(Color.orange)
                        .cornerRadius(8)
                }

                GeometryReader { geo in
                    ZStack {
                        CameraPreviewRepresentable(session: cameraVM.session)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        Path { path in
                            guard normCalibPoints.count == 4 else { return }
                            let pts = normCalibPoints.map {
                                CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height)
                            }
                            path.move(to: pts[0])
                            path.addLine(to: pts[1])
                            path.addLine(to: pts[2])
                            path.addLine(to: pts[3])
                            path.closeSubpath()
                        }
                        .stroke(StealthTheme.emerald, lineWidth: 2)

                        ForEach(0..<4, id: \.self) { idx in
                            let pt = CGPoint(
                                x: normCalibPoints[idx].x * geo.size.width,
                                y: normCalibPoints[idx].y * geo.size.height
                            )
                            Circle()
                                .fill(StealthTheme.emerald)
                                .frame(width: 24, height: 24)
                                .overlay(Text("\(idx + 1)").font(.caption2.bold()).foregroundColor(.black))
                                .position(pt)
                                .gesture(
                                    DragGesture()
                                        .onChanged { val in
                                            let nx = min(max(val.location.x / geo.size.width, 0.02), 0.98)
                                            let ny = min(max(val.location.y / geo.size.height, 0.02), 0.98)
                                            normCalibPoints[idx] = CGPoint(x: nx, y: ny)
                                            applyCalibrationFromNormalized()
                                        }
                                )
                        }

                        if let ball = cameraVM.currentBallPixel {
                            let bx = (ball.x / max(cameraVM.frameSize.width, 1)) * geo.size.width
                            let by = (ball.y / max(cameraVM.frameSize.height, 1)) * geo.size.height
                            Circle()
                                .stroke(Color.yellow, lineWidth: 2.5)
                                .frame(width: 22, height: 22)
                                .position(x: bx, y: by)
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)

                HStack {
                    Button {
                        cameraVM.toggleFastShutter(!cameraVM.fastShutterEnabled)
                    } label: {
                        Text(cameraVM.fastShutterEnabled ? "Obturador: 1/500s (Sol)" : "Obturador: Auto (Indoor)")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StealthTheme.elevated)
                            .cornerRadius(8)
                    }
                    .foregroundColor(cameraVM.fastShutterEnabled ? StealthTheme.emerald : .white)

                    Spacer()

                    Button {
                        resetLiveStats()
                    } label: {
                        Text("Zerar Placar")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StealthTheme.elevated)
                            .cornerRadius(8)
                    }
                    .foregroundColor(StealthTheme.textSecondary)
                }

                CourtMap2DView(
                    zones: CourtGameEngine.zones(for: level),
                    targetZone: targetZone,
                    events: events,
                    onSelectZone: nil
                )
                .frame(height: 230)

                Button {
                    cameraVM.stopSession()
                    Task {
                        await syncService.syncSession(
                            player: playerName,
                            level: level,
                            targetZone: targetZone,
                            score: score,
                            hits: hits,
                            misses: misses,
                            accuracy: accuracy,
                            events: events
                        )
                    }
                    screen = .hub
                } label: {
                    Text("Concluir & Sincronizar com PC")
                        .font(.headline.weight(.bold))
                        .foregroundColor(StealthTheme.emeraldDark)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StealthTheme.emerald)
                        .cornerRadius(10)
                }
            }
            .padding(14)
        }
    }

    private var syncConfigSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("Servidor FastAPI no Computador")) {
                    TextField("Ex: http://192.168.1.15:8000", text: $syncService.serverUrl)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                    Text("Status: \(syncService.syncStatus)")
                        .font(.caption)
                        .foregroundColor(StealthTheme.textSecondary)
                }
            }
            .navigationTitle("Sincronizar PC")
            .toolbar {
                Button("Fechar") { showSyncSheet = false }
            }
        }
    }

    private func kpiPill(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(StealthTheme.textMuted)
            Text(value)
                .font(.title3.weight(.heavy))
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(StealthTheme.surface)
        .cornerRadius(10)
    }

    private func resetLiveStats() {
        score = 0
        hits = 0
        misses = 0
        events.removeAll()
    }

    private func applyCalibrationFromNormalized() {
        let w = Double(cameraVM.frameSize.width)
        let h = Double(cameraVM.frameSize.height)
        let pts = normCalibPoints.map { CGPoint(x: $0.x * w, y: $0.y * h) }
        homography.calibrate(pixelPoints: pts)
    }

    private func handleDetectedBounce(_ obs: BallObservation) {
        if !homography.isCalibrated {
            applyCalibrationFromNormalized()
        }
        let proj = homography.pixelToMeters(u: obs.u, v: obs.v)
        guard proj.x >= -1.0 && proj.x <= 9.23 && proj.y >= -1.5 && proj.y <= 13.385 else { return }

        let matchedZone = proj.inside ? CourtGameEngine.findZone(x: proj.x, y: proj.y, level: level) : nil
        let isHit = (matchedZone?.id == targetZone)

        if isHit {
            hits += 1
            score += 10
        } else {
            misses += 1
            score = max(0, score - 5)
        }

        if soundEnabled {
            CameraVisionManager.playFeedbackSound(isHit: isHit)
        }

        let ev = BounceEvent(
            id: UUID(),
            shotNumber: events.count + 1,
            frame: obs.frame,
            timeSec: (obs.timestamp * 100).rounded() / 100,
            pixelU: obs.u,
            pixelV: obs.v,
            xM: (proj.x * 100).rounded() / 100,
            yM: (proj.y * 100).rounded() / 100,
            zoneId: matchedZone?.id ?? -1,
            zoneName: matchedZone?.name ?? "Fora",
            isHit: isHit
        )
        events.append(ev)
    }
}

struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

struct CourtMap2DView: View {
    let zones: [CourtZone]
    let targetZone: Int
    let events: [BounceEvent]
    let onSelectZone: ((Int) -> Void)?

    var body: some View {
        GeometryReader { geo in
            let padX: CGFloat = 18
            let padY: CGFloat = 14
            let cw = geo.size.width - padX * 2
            let ch = geo.size.height - padY * 2
            let wM = HomographySolver.widthM
            let lM = HomographySolver.lengthM

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(red: 0.051, green: 0.063, blue: 0.090))

                Rectangle()
                    .fill(Color(red: 0.075, green: 0.110, blue: 0.161))
                    .frame(width: cw, height: ch)

                ForEach(zones) { z in
                    let x1 = padX + CGFloat(z.x1 / wM) * cw
                    let x2 = padX + CGFloat(z.x2 / wM) * cw
                    let yTop = padY + CGFloat((lM - z.y2) / lM) * ch
                    let yBot = padY + CGFloat((lM - z.y1) / lM) * ch
                    let isTarget = z.id == targetZone

                    Rectangle()
                        .fill(isTarget ? StealthTheme.emerald.opacity(0.26) : Color.clear)
                        .border(isTarget ? StealthTheme.emerald : Color.white.opacity(0.18), width: isTarget ? 2 : 1)
                        .frame(width: x2 - x1, height: yBot - yTop)
                        .position(x: (x1 + x2) / 2, y: (yTop + yBot) / 2)
                        .overlay(
                            Text(z.name)
                                .font(.caption2.weight(isTarget ? .bold : .medium))
                                .foregroundColor(isTarget ? .white : StealthTheme.textSecondary)
                                .position(x: (x1 + x2) / 2, y: (yTop + yBot) / 2)
                        )
                        .onTapGesture {
                            onSelectZone?(z.id)
                        }
                }

                Rectangle()
                    .fill(StealthTheme.emerald)
                    .frame(width: cw + 10, height: 3.5)
                    .position(x: geo.size.width / 2, y: padY)

                ForEach(events) { ev in
                    let px = padX + CGFloat(ev.xM / wM) * cw
                    let py = padY + CGFloat((lM - ev.yM) / lM) * ch
                    Circle()
                        .fill(ev.isHit ? StealthTheme.emerald : StealthTheme.danger)
                        .frame(width: 14, height: 14)
                        .overlay(Text("\(ev.shotNumber)").font(.system(size: 8, weight: .bold)).foregroundColor(.black))
                        .position(x: px, y: py)
                }
            }
        }
    }
}
