import SwiftUI

/// Tela 1 — Box Central de Perfil (Stealth Dark Minimal — adaptado p/ tela 4.7" do iPhone SE 2).
struct ProfileSelectView: View {
    @ObservedObject var store: LocalSessionStore
    @Binding var activePlayer: String
    let onContinue: (String) -> Void

    @State private var nameInput: String = ""

    var body: some View {
        VStack {
            Spacer()

            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text("VISION AI • EDGE iOS")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(2)
                        .foregroundColor(StealthTheme.emerald)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(StealthTheme.emerald.opacity(0.14))
                        .clipShape(Capsule())

                    Text("Top Training")
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundColor(StealthTheme.textPrimary)

                    Text("Selecione seu perfil ou crie um novo")
                        .font(.footnote)
                        .foregroundColor(StealthTheme.textSecondary)
                }

                if !store.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PERFIS LOCAIS")
                            .font(.caption2.bold())
                            .foregroundColor(StealthTheme.textSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(store.profiles) { profile in
                                    let isSelected = profile.name.caseInsensitiveCompare(nameInput) == .orderedSame
                                    Button(profile.name) {
                                        nameInput = profile.name
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(isSelected ? StealthTheme.emerald.opacity(0.16) : StealthTheme.elevated)
                                    .foregroundColor(isSelected ? StealthTheme.emerald : StealthTheme.textSecondary)
                                    .overlay(
                                        Capsule().stroke(isSelected ? StealthTheme.emerald.opacity(0.5) : StealthTheme.border, lineWidth: 1)
                                    )
                                    .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("NOME DO JOGADOR")
                        .font(.caption2.bold())
                        .foregroundColor(StealthTheme.textSecondary)

                    TextField("Digite seu nome...", text: $nameInput)
                        .padding(12)
                        .background(StealthTheme.elevated)
                        .foregroundColor(StealthTheme.textPrimary)
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StealthTheme.border, lineWidth: 1))
                }

                Button {
                    onContinue(nameInput.isEmpty ? activePlayer : nameInput)
                } label: {
                    Text("Continuar →")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StealthTheme.emerald)
                        .foregroundColor(Color(red: 4/255, green: 19/255, blue: 13/255))
                        .cornerRadius(10)
                }
            }
            .padding(22)
            .background(StealthTheme.surface)
            .cornerRadius(18)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StealthTheme.border, lineWidth: 1))
            .padding(.horizontal, 20)

            Spacer()
        }
        .onAppear { nameInput = activePlayer }
    }
}

/// Tela 2 — Hub Minimalista do Jogador (100% Local no iPhone).
struct PlayerHubView: View {
    @ObservedObject var store: LocalSessionStore
    let playerName: String
    let onStartTraining: () -> Void
    let onOpenRanking: () -> Void
    let onOpenSettings: () -> Void
    let onSwitchProfile: () -> Void

    private var profile: PlayerProfile? {
        store.profiles.first { $0.name.caseInsensitiveCompare(playerName) == .orderedSame }
    }

    var body: some View {
        VStack {
            Spacer()

            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Text("PERFIL ATIVO")
                        .font(.caption2.bold())
                        .tracking(1.5)
                        .foregroundColor(StealthTheme.textSecondary)

                    Text(playerName)
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundColor(StealthTheme.textPrimary)

                    HStack(spacing: 18) {
                        HStack(spacing: 6) {
                            Text("Sessões").foregroundColor(StealthTheme.textSecondary)
                            Text("\(profile?.sessions.count ?? 0)").bold().foregroundColor(.white)
                        }
                        Divider().frame(height: 14)
                        HStack(spacing: 6) {
                            Text("Recorde").foregroundColor(StealthTheme.textSecondary)
                            Text("\(profile?.bestScore ?? 0) pts").bold().foregroundColor(StealthTheme.emerald)
                        }
                    }
                    .font(.footnote)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(StealthTheme.elevated)
                    .clipShape(Capsule())
                }

                VStack(spacing: 12) {
                    Button(action: onStartTraining) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Iniciar Treino")
                                    .font(.headline)
                                    .foregroundColor(StealthTheme.emerald)
                                Text("Zona-foco • Câmera Ao Vivo ou Galeria")
                                    .font(.caption)
                                    .foregroundColor(StealthTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundColor(StealthTheme.emerald)
                        }
                        .padding(15)
                        .background(StealthTheme.emerald.opacity(0.12))
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(StealthTheme.emerald.opacity(0.45), lineWidth: 1))
                    }

                    Button(action: onOpenRanking) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Histórico & Ranking Local")
                                    .font(.headline)
                                    .foregroundColor(StealthTheme.textPrimary)
                                Text("Melhores pontuações salvas no iPhone")
                                    .font(.caption)
                                    .foregroundColor(StealthTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundColor(StealthTheme.textSecondary)
                        }
                        .padding(15)
                        .background(StealthTheme.elevated)
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(StealthTheme.border, lineWidth: 1))
                    }
                }

                HStack {
                    Button("Trocar de perfil", action: onSwitchProfile)
                        .font(.footnote)
                        .foregroundColor(StealthTheme.textSecondary)
                    Spacer()
                    Button(action: onOpenSettings) {
                        HStack(spacing: 5) {
                            Image(systemName: "gearshape.fill")
                            Text("Configurações")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(StealthTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StealthTheme.elevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(StealthTheme.border, lineWidth: 1))
                    }
                }
            }
            .padding(22)
            .background(StealthTheme.surface)
            .cornerRadius(18)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StealthTheme.border, lineWidth: 1))
            .padding(.horizontal, 20)

            Spacer()
        }
    }
}
