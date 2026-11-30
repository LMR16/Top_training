import Foundation
import Combine

/// Motor de Regras, Zonas-Foco, Pontuação e Mapa de Calor — Portado de `app/core/game_engine.py`.
final class GameEngine: ObservableObject {
    static let hitPoints = 10
    static let missPenalty = 5
    static let firstBounceCooldownSec: Double = 0.95

    @Published private(set) var score: Int = 0
    @Published private(set) var hits: Int = 0
    @Published private(set) var misses: Int = 0
    @Published private(set) var events: [BounceEvent] = []
    @Published private(set) var zoneStats: [ZoneStat] = []

    private var lastValidTimeSec: Double = -999.0
    private(set) var activeLevel: DifficultyLevel = .basico
    private(set) var targetZoneId: Int = 0

    var totalShots: Int { hits + misses }
    var accuracy: Double {
        totalShots > 0 ? (Double(hits) / Double(totalShots)) * 100.0 : 0.0
    }

    var mostHitsSummary: String {
        guard let best = zoneStats.max(by: { $0.hits < $1.hits }), best.hits > 0 else { return "--" }
        return "\(best.name) (\(best.hits))"
    }

    var mostMissesSummary: String {
        guard let worst = zoneStats.max(by: { $0.misses < $1.misses }), worst.misses > 0 else { return "--" }
        return "\(worst.name) (\(worst.misses))"
    }

    static func zones(for level: DifficultyLevel) -> [CourtZone] {
        let W = HomographyEngine.courtWidthMeters
        let L = HomographyEngine.courtLengthMeters
        let S = HomographyEngine.serviceLineYMeters

        switch level {
        case .basico:
            return [
                CourtZone(id: 0, name: "Esquerda", x1: 0, y1: 0, x2: W / 2, y2: L),
                CourtZone(id: 1, name: "Direita",  x1: W / 2, y1: 0, x2: W, y2: L)
            ]
        case .medio:
            let w3 = W / 3.0
            return [
                CourtZone(id: 0, name: "Coluna Esquerda", x1: 0, y1: 0, x2: w3, y2: L),
                CourtZone(id: 1, name: "Coluna Central",  x1: w3, y1: 0, x2: 2 * w3, y2: L),
                CourtZone(id: 2, name: "Coluna Direita",  x1: 2 * w3, y1: 0, x2: W, y2: L)
            ]
        case .avancado:
            let w3 = W / 3.0
            return [
                CourtZone(id: 0, name: "Funda Esquerda", x1: 0, y1: 0, x2: w3, y2: S),
                CourtZone(id: 1, name: "Funda Centro",   x1: w3, y1: 0, x2: 2 * w3, y2: S),
                CourtZone(id: 2, name: "Funda Direita",  x1: 2 * w3, y1: 0, x2: W, y2: S),
                CourtZone(id: 3, name: "Curta Esquerda", x1: 0, y1: S, x2: w3, y2: L),
                CourtZone(id: 4, name: "Curta Centro",   x1: w3, y1: S, x2: 2 * w3, y2: L),
                CourtZone(id: 5, name: "Curta Direita",  x1: 2 * w3, y1: S, x2: W, y2: L)
            ]
        }
    }

    func startSession(level: DifficultyLevel, targetZone: Int) {
        self.activeLevel = level
        self.targetZoneId = targetZone
        self.score = 0
        self.hits = 0
        self.misses = 0
        self.events = []
        self.lastValidTimeSec = -999.0
        self.zoneStats = Self.zones(for: level).map { ZoneStat(id: $0.id, name: $0.name) }
    }

    /// Avalia um quique detectado. Retorna o `BounceEvent` se estiver dentro da meia-quadra calibrada e fora do cooldown.
    @discardableResult
    func evaluateBounce(_ obs: BallObservation, homography: HomographyEngine) -> BounceEvent? {
        let mapped = homography.normalizedPixelToMeters(obs.point)
        guard mapped.inside else { return nil }
        guard (obs.timestampSec - lastValidTimeSec) >= Self.firstBounceCooldownSec else { return nil }

        lastValidTimeSec = obs.timestampSec

        let zones = Self.zones(for: activeLevel)
        let matchedZone = zones.first(where: {
            mapped.x >= $0.x1 && mapped.x <= $0.x2 && mapped.y >= $0.y1 && mapped.y <= $0.y2
        }) ?? zones[0]

        let isHit = (matchedZone.id == targetZoneId)
        if isHit {
            hits += 1
            score += Self.hitPoints
        } else {
            misses += 1
            score = max(0, score - Self.missPenalty)
        }

        if let idx = zoneStats.firstIndex(where: { $0.id == matchedZone.id }) {
            if isHit { zoneStats[idx].hits += 1 } else { zoneStats[idx].misses += 1 }
        }

        let event = BounceEvent(
            id: UUID(),
            shotNumber: events.count + 1,
            frameIndex: obs.frameIndex,
            timeSec: obs.timestampSec,
            pixelU: Double(obs.point.x),
            pixelV: Double(obs.point.y),
            xMeters: mapped.x,
            yMeters: mapped.y,
            zoneId: matchedZone.id,
            zoneName: matchedZone.name,
            targetZone: targetZoneId,
            isHit: isHit,
            scoreAfter: score
        )
        events.append(event)
        return event
    }

    func buildSessionSummary(playerName: String, sourceMode: TrainingSourceMode) -> TrainingSession {
        TrainingSession(
            id: UUID(),
            date: Date(),
            playerName: playerName,
            level: activeLevel,
            targetZone: targetZoneId,
            sourceMode: sourceMode,
            score: score,
            hits: hits,
            misses: misses,
            accuracy: accuracy,
            events: events,
            zoneStats: zoneStats
        )
    }
}
