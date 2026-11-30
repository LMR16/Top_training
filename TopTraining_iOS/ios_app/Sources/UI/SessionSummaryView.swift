import SwiftUI

/// Tela 5 (Retrato) — Resumo da Sessão com Mapa de Calor + Ranking Local no iPhone.
struct SessionSummaryView: View {
    @ObservedObject var store: LocalSessionStore
    let lastSession: TrainingSession?
    let initialLevel: DifficultyLevel
    let onNewTraining: () -> Void
    let onBackToHub: () -> Void

    @State private var activeTab: DifficultyLevel = .basico

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Button("← Menu", action: onBackToHub)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(StealthTheme.textSecondary)
                    Spacer()
                    Text("RESUMO & RANKING")
                        .font(.caption.bold())
                        .tracking(1.5)
                        .foregroundColor(StealthTheme.textSecondary)
                    Spacer()
                    Color.clear.frame(width: 56, height: 1)
                }

                if let sess = lastSession {
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("ÚLTIMA SESSÃO")
                                    .font(.caption2.bold())
                                    .foregroundColor(StealthTheme.textSecondary)
                                Text("\(sess.score) pts")
                                    .font(.system(size: 30, weight: .heavy))
                                    .foregroundColor(StealthTheme.emerald)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("Acertos: \(sess.hits)").foregroundColor(StealthTheme.emerald)
                                Text("Erros: \(sess.misses)").foregroundColor(StealthTheme.danger)
                                Text("Precisão: \(Int(sess.accuracy))%").foregroundColor(.white)
                            }
                            .font(.footnote.bold())
                        }

                        Court2DCanvasView(
                            level: sess.level,
                            targetZone: sess.targetZone,
                            events: sess.events,
                            zoneStats: sess.zoneStats
                        )
                        .aspectRatio(0.72, contentMode: .fit)
                        .frame(maxHeight: 260)
                    }
                    .padding(14)
                    .background(StealthTheme.surface)
                    .cornerRadius(14)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StealthTheme.border, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Ranking Local")
                        .font(.headline)
                        .foregroundColor(.white)

                    Picker("Nível", selection: $activeTab) {
                        ForEach(DifficultyLevel.allCases) { lvl in
                            Text(lvl.displayName).tag(lvl)
                        }
                    }
                    .pickerStyle(.segmented)

                    let rows = store.leaderboard(for: activeTab)
                    if rows.isEmpty {
                        Text("Nenhum treino registrado neste nível ainda.")
                            .font(.footnote)
                            .foregroundColor(StealthTheme.textSecondary)
                            .padding(.vertical, 10)
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, item in
                            HStack {
                                Text("\(idx + 1)º").font(.footnote.bold()).foregroundColor(StealthTheme.textSecondary).frame(width: 26)
                                Text(item.player).font(.subheadline.bold()).foregroundColor(.white)
                                Spacer()
                                Text("\(item.session.score) pts").font(.subheadline.bold()).foregroundColor(StealthTheme.emerald)
                                Text("• \(Int(item.session.accuracy))%").font(.caption).foregroundColor(StealthTheme.textSecondary)
                            }
                            .padding(.vertical, 6)
                            Divider().background(StealthTheme.border)
                        }
                    }
                }
                .padding(14)
                .background(StealthTheme.surface)
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StealthTheme.border, lineWidth: 1))

                Button(action: onNewTraining) {
                    Text("Novo Treino →")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StealthTheme.emerald)
                        .foregroundColor(.black)
                        .cornerRadius(10)
                }
            }
            .padding(16)
        }
        .onAppear { activeTab = initialLevel }
    }
}
