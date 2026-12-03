import SwiftUI

/// Tela de Configurações locais (⚙) — Atraso antes de gravar, bipes sonoros, tela escurecida e FPS.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.adaptive(minimum: 82), spacing: 8)
    ]

    var body: some View {
        NavigationView {
            ZStack {
                StealthTheme.obsidian.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // 1. Contagem Regressiva antes de gravar
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Atraso antes de gravar", systemImage: "timer")
                                .font(.subheadline.bold())
                                .foregroundColor(StealthTheme.textPrimary)

                            Text("Tempo de espera após apertar Gravar para você atravessar a quadra e ligar o robô lançador.")
                                .font(.caption)
                                .foregroundColor(StealthTheme.textSecondary)

                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(CountdownDelayOption.allCases) { opt in
                                    let active = settings.countdownDelay == opt
                                    Button {
                                        settings.countdownDelay = opt
                                    } label: {
                                        Text(opt.shortLabel)
                                            .font(.footnote.bold())
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(active ? StealthTheme.emerald : StealthTheme.elevated)
                                            .foregroundColor(active ? .black : StealthTheme.textPrimary)
                                            .cornerRadius(9)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9)
                                                    .stroke(active ? StealthTheme.emerald : StealthTheme.border, lineWidth: 1)
                                            )
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .background(StealthTheme.surface)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StealthTheme.border, lineWidth: 1))

                        // 2. Bipes & Economia Térmica
                        VStack(alignment: .leading, spacing: 14) {
                            Toggle(isOn: $settings.beepEnabled) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Bipes sonoros (3-2-1 e Início/Fim)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(StealthTheme.textPrimary)
                                    Text("Toca avisos no alto-falante do iPhone para você ouvir da linha de base.")
                                        .font(.caption)
                                        .foregroundColor(StealthTheme.textSecondary)
                                }
                            }
                            .tint(StealthTheme.emerald)

                            Divider().background(StealthTheme.border)

                            Toggle(isOn: $settings.dimScreenDuringRecording) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Escurecer tela ao gravar (Modo Sol)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(StealthTheme.textPrimary)
                                    Text("Reduz o brilho durante os 5–15 min para evitar superaquecimento e poupar bateria.")
                                        .font(.caption)
                                        .foregroundColor(StealthTheme.textSecondary)
                                }
                            }
                            .tint(StealthTheme.emerald)
                        }
                        .padding(16)
                        .background(StealthTheme.surface)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StealthTheme.border, lineWidth: 1))

                        // 3. Qualidade / Taxa de quadros da gravação
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Qualidade da Gravação", systemImage: "video.fill")
                                .font(.subheadline.bold())
                                .foregroundColor(StealthTheme.textPrimary)

                            ForEach(RecordingFPSOption.allCases) { opt in
                                let active = settings.recordingFPS == opt
                                Button {
                                    settings.recordingFPS = opt
                                } label: {
                                    HStack {
                                        Text(opt.label)
                                            .font(.footnote.weight(.semibold))
                                            .foregroundColor(active ? StealthTheme.emerald : StealthTheme.textPrimary)
                                        Spacer()
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(active ? StealthTheme.emerald : StealthTheme.textSecondary)
                                    }
                                    .padding(12)
                                    .background(active ? StealthTheme.emerald.opacity(0.12) : StealthTheme.elevated)
                                    .cornerRadius(10)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(active ? StealthTheme.emerald.opacity(0.5) : StealthTheme.border, lineWidth: 1)
                                    )
                                }
                            }
                        }
                        .padding(16)
                        .background(StealthTheme.surface)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StealthTheme.border, lineWidth: 1))
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Configurações")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(StealthTheme.emerald)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
