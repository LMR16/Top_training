import Foundation
import Combine

/// Protocolo de persistência desacoplado:
/// Hoje usa JSON 100% local no iPhone (`LocalSessionStore`).
/// No futuro, basta criar uma implementação `CloudDatabaseStore` sem alterar nenhuma tela SwiftUI!
protocol SessionRepository {
    func loadProfiles() -> [PlayerProfile]
    func getOrCreateProfile(named name: String) -> PlayerProfile
    func recordSession(_ session: TrainingSession)
    func leaderboard(for level: DifficultyLevel) -> [(player: String, session: TrainingSession)]
}

final class LocalSessionStore: ObservableObject, SessionRepository {
    @Published private(set) var profiles: [PlayerProfile] = []
    private let fileURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.fileURL = docs.appendingPathComponent("top_training_local.json")
        self.profiles = loadProfiles()
        if profiles.isEmpty {
            _ = getOrCreateProfile(named: "Lukas")
        }
    }

    func loadProfiles() -> [PlayerProfile] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PlayerProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    @discardableResult
    func getOrCreateProfile(named name: String) -> PlayerProfile {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = clean.isEmpty ? "Jogador" : clean
        if let existing = profiles.first(where: { $0.name.caseInsensitiveCompare(finalName) == .orderedSame }) {
            return existing
        }
        let created = PlayerProfile(name: finalName, createdAt: Date(), sessions: [])
        profiles.append(created)
        save()
        return created
    }

    func recordSession(_ session: TrainingSession) {
        if let idx = profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(session.playerName) == .orderedSame }) {
            profiles[idx].sessions.insert(session, at: 0)
        } else {
            let p = PlayerProfile(name: session.playerName, createdAt: Date(), sessions: [session])
            profiles.append(p)
        }
        save()
    }

    func leaderboard(for level: DifficultyLevel) -> [(player: String, session: TrainingSession)] {
        var rows: [(String, TrainingSession)] = []
        for profile in profiles {
            let levelSessions = profile.sessions.filter { $0.level == level }
            if let best = levelSessions.max(by: { ($0.score, $0.accuracy) < ($1.score, $1.accuracy) }) {
                rows.append((profile.name, best))
            }
        }
        return rows.sorted { ($0.1.score, $0.1.accuracy) > ($1.1.score, $1.1.accuracy) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
