import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Tela 3 (Retrato) — Preparação Ultra-Limpa: Fonte (Gravar Treino 5/10/15 min ou Galeria) + Nível + Zona-Foco + Configurações (⚙).
struct CourtPrepView: View {
    @Binding var level: DifficultyLevel
    @Binding var targetZone: Int
    @Binding var sourceMode: TrainingSourceMode
    @Binding var selectedVideoURL: URL?
    @Binding var selectedDuration: TrainingDurationOption
    @ObservedObject var settings: AppSettings
    let onBack: () -> Void
    let onOpenSettings: () -> Void
    let onStart: () -> Void

    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var isLoadingVideo: Bool = false

    private var selectedZoneName: String {
        GameEngine.zones(for: level).first(where: { $0.id == targetZone })?.name ?? "Zona 1"
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("← Voltar", action: onBack)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(StealthTheme.textSecondary)
                Spacer()
                Text("PREPARAR TREINO")
                    .font(.caption.bold())
                    .tracking(1.5)
                    .foregroundColor(StealthTheme.textSecondary)
                Spacer()
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(StealthTheme.textSecondary)
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .padding(.horizontal)

            VStack(alignment: .leading, spacing: 8) {
                Picker("Fonte", selection: $sourceMode) {
                    ForEach(TrainingSourceMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if sourceMode == .liveCamera {
                    // Seletor de duração do treino (5 / 10 / 15 min) + resumo da contagem configurada
                    HStack(spacing: 6) {
                        ForEach(TrainingDurationOption.allCases) { opt in
                            let active = selectedDuration == opt
                            Button {
                                selectedDuration = opt
                            } label: {
                                Text(opt.label)
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(active ? StealthTheme.emerald.opacity(0.18) : StealthTheme.elevated)
                                    .foregroundColor(active ? StealthTheme.emerald : StealthTheme.textSecondary)
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(active ? StealthTheme.emerald.opacity(0.55) : StealthTheme.border, lineWidth: 1)
                                    )
                            }
                        }
                    }

                    Button(action: onOpenSettings) {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                                .font(.caption2)
                            Text("Espera inicial: \(settings.countdownDelay.shortLabel) • \(settings.recordingFPS.shortLabel)")
                                .font(.caption2.weight(.medium))
                            Spacer()
                            Text("Alterar ⚙")
                                .font(.caption2.bold())
                                .foregroundColor(StealthTheme.emerald)
                        }
                        .foregroundColor(StealthTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StealthTheme.surface)
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StealthTheme.border, lineWidth: 1))
                    }
                } else {
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        HStack {
                            Image(systemName: "film")
                            Text(selectedVideoURL != nil ? "Vídeo selecionado ✓" : "Escolher vídeo da Galeria")
                            Spacer()
                            if isLoadingVideo { ProgressView() }
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(10)
                        .background(StealthTheme.elevated)
                        .foregroundColor(selectedVideoURL != nil ? StealthTheme.emerald : StealthTheme.textPrimary)
                        .cornerRadius(9)
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StealthTheme.border, lineWidth: 1))
                    }
                    .onChange(of: pickerItem) { newItem in
                        guard let newItem else { return }
                        isLoadingVideo = true
                        Task {
                            if let movie = try? await newItem.loadTransferable(type: GalleryMovieTransferable.self) {
                                await MainActor.run {
                                    selectedVideoURL = movie.url
                                    isLoadingVideo = false
                                }
                            } else {
                                await MainActor.run { isLoadingVideo = false }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)

            HStack(spacing: 8) {
                ForEach(DifficultyLevel.allCases) { lvl in
                    let active = lvl == level
                    Button {
                        level = lvl
                        targetZone = 0
                    } label: {
                        Text(lvl.displayName)
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(active ? StealthTheme.emerald : StealthTheme.elevated)
                            .foregroundColor(active ? .black : StealthTheme.textSecondary)
                            .cornerRadius(8)
                    }
                }
            }
            .padding(.horizontal)

            VStack(spacing: 4) {
                Text("REDE").font(.caption2.bold()).foregroundColor(StealthTheme.textSecondary)
                Court2DCanvasView(level: level, targetZone: targetZone) { clickedId in
                    targetZone = clickedId
                }
                .aspectRatio(0.72, contentMode: .fit)
                .frame(maxHeight: 280)
                Text("LINHA DE BASE").font(.caption2.bold()).foregroundColor(StealthTheme.textSecondary)
            }
            .padding(.horizontal)

            HStack {
                HStack(spacing: 8) {
                    Circle().fill(StealthTheme.emerald).frame(width: 8, height: 8)
                    Text(selectedZoneName)
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                }
                Spacer()
                Button(action: onStart) {
                    Text(sourceMode == .liveCamera ? "Calibrar e Gravar →" : "Iniciar →")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(StealthTheme.emerald)
                        .foregroundColor(.black)
                        .cornerRadius(10)
                }
                .disabled(sourceMode == .galleryVideo && selectedVideoURL == nil)
                .opacity((sourceMode == .galleryVideo && selectedVideoURL == nil) ? 0.45 : 1.0)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
    }
}

struct GalleryMovieTransferable: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("toptraining_gallery_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copyURL)
            return Self(url: copyURL)
        }
    }
}
