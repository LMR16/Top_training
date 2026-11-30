import Foundation
import CoreGraphics

enum DifficultyLevel: String, Codable, CaseIterable, Identifiable {
    case basico = "basico"
    case medio = "medio"
    case avancado = "avancado"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .basico: return "Básico"
        case .medio: return "Médio"
        case .avancado: return "Avançado"
        }
    }

    var subtitle: String {
        switch self {
        case .basico: return "2 Zonas"
        case .medio: return "3 Colunas"
        case .avancado: return "Grade 3×2"
        }
    }
}

enum TrainingSourceMode: String, Codable, CaseIterable {
    case liveCamera = "camera"
    case galleryVideo = "video"

    var title: String {
        switch self {
        case .liveCamera: return "Câmera Ao Vivo"
        case .galleryVideo: return "Vídeo da Galeria"
        }
    }
}

struct CourtZone: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double
}

struct ZoneStat: Identifiable, Codable {
    let id: Int
    let name: String
    var hits: Int = 0
    var misses: Int = 0
    var total: Int { hits + misses }
}

struct BounceEvent: Identifiable, Codable {
    let id: UUID
    let shotNumber: Int
    let frameIndex: Int
    let timeSec: Double
    let pixelU: Double
    let pixelV: Double
    let xMeters: Double
    let yMeters: Double
    let zoneId: Int
    let zoneName: String
    let targetZone: Int
    let isHit: Bool
    let scoreAfter: Int
}

struct TrainingSession: Identifiable, Codable {
    let id: UUID
    let date: Date
    let playerName: String
    let level: DifficultyLevel
    let targetZone: Int
    let sourceMode: TrainingSourceMode
    let score: Int
    let hits: Int
    let misses: Int
    let accuracy: Double
    let events: [BounceEvent]
    let zoneStats: [ZoneStat]
}

struct PlayerProfile: Identifiable, Codable {
    var id: String { name.lowercased() }
    var name: String
    var createdAt: Date
    var sessions: [TrainingSession]

    var bestScore: Int {
        sessions.map(\.score).max() ?? 0
    }
}

struct BallObservation {
    let frameIndex: Int
    let timestampSec: Double
    let point: CGPoint // Coordenadas normalizadas (0..1) ou em pixels do frame
    let confidence: Float
}
