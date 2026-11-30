import Foundation
import Combine

final class SyncService: ObservableObject {
    @Published var serverUrl: String {
        didSet { UserDefaults.standard.set(serverUrl, forKey: "tt_server_url") }
    }
    @Published var syncStatus: String = "Offline (Local)"

    init() {
        self.serverUrl = UserDefaults.standard.string(forKey: "tt_server_url") ?? "http://192.168.1.15:8000"
    }

    func syncSession(
        player: String,
        level: DifficultyLevel,
        targetZone: Int,
        score: Int,
        hits: Int,
        misses: Int,
        accuracy: Double,
        events: [BounceEvent]
    ) async {
        let cleanBase = serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/api/sync/session") else {
            await MainActor.run { self.syncStatus = "URL inválida" }
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "player": player,
            "level": level.rawValue,
            "target_zone": targetZone,
            "score": score,
            "hits": hits,
            "misses": misses,
            "total_shots": hits + misses,
            "accuracy": accuracy,
            "events": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(events))) ?? []
        ]

        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (_, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                await MainActor.run { self.syncStatus = "Sincronizado com PC" }
            } else {
                await MainActor.run { self.syncStatus = "Salvo no iPhone (PC offline)" }
            }
        } catch {
            await MainActor.run { self.syncStatus = "Salvo no iPhone (PC offline)" }
        }
    }
}
