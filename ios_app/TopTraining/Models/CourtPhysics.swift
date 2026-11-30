import Foundation
import CoreGraphics

enum DifficultyLevel: String, CaseIterable, Identifiable {
    case basico = "basico"
    case medio = "medio"
    case avancado = "avancado"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .basico: return "Básico"
        case .medio: return "Médio"
        case .avancado: return "Avançado"
        }
    }
}

struct CourtZone: Identifiable {
    let id: Int
    let name: String
    let x1: Double
    let x2: Double
    let y1: Double
    let y2: Double
}

struct BounceEvent: Identifiable, Codable {
    let id: UUID
    let shotNumber: Int
    let frame: Int
    let timeSec: Double
    let pixelU: Double
    let pixelV: Double
    let xM: Double
    let yM: Double
    let zoneId: Int
    let zoneName: String
    let isHit: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case shotNumber = "shot_number"
        case frame
        case timeSec = "time_sec"
        case pixelU = "pixel_u"
        case pixelV = "pixel_v"
        case xM = "x_m"
        case yM = "y_m"
        case zoneId = "zone_id"
        case zoneName = "zone_name"
        case isHit = "is_hit"
    }
}

final class HomographySolver {
    static let widthM: Double = 8.23
    static let lengthM: Double = 11.885
    static let serviceLineY: Double = 5.485

    private(set) var hMat: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    private(set) var hInv: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    private(set) var isCalibrated: Bool = false

    func calibrate(pixelPoints: [CGPoint]) {
        guard pixelPoints.count == 4 else { return }
        let worldPoints: [CGPoint] = [
            CGPoint(x: 0.0, y: 0.0),
            CGPoint(x: Self.widthM, y: 0.0),
            CGPoint(x: Self.widthM, y: Self.lengthM),
            CGPoint(x: 0.0, y: Self.lengthM)
        ]

        if let forward = computeHomography(src: pixelPoints, dst: worldPoints),
           let inverse = computeHomography(src: worldPoints, dst: pixelPoints) {
            hMat = forward
            hInv = inverse
            isCalibrated = true
        }
    }

    func pixelToMeters(u: Double, v: Double) -> (x: Double, y: Double, inside: Bool) {
        let denom = hMat[6] * u + hMat[7] * v + hMat[8]
        guard abs(denom) > 1e-9 else { return (0, 0, false) }
        let xm = (hMat[0] * u + hMat[1] * v + hMat[2]) / denom
        let ym = (hMat[3] * u + hMat[4] * v + hMat[5]) / denom
        let inside = (xm >= 0.0 && xm <= Self.widthM && ym >= 0.0 && ym <= Self.lengthM)
        return (xm, ym, inside)
    }

    private func computeHomography(src: [CGPoint], dst: [CGPoint]) -> [Double]? {
        var a = Array(repeating: Array(repeating: 0.0, count: 9), count: 8)
        for i in 0..<4 {
            let u = Double(src[i].x), v = Double(src[i].y)
            let x = Double(dst[i].x), y = Double(dst[i].y)
            a[2 * i] = [u, v, 1, 0, 0, 0, -u * x, -v * x, x]
            a[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y]
        }

        for col in 0..<8 {
            var pivot = col
            for row in (col + 1)..<8 {
                if abs(a[row][col]) > abs(a[pivot][col]) { pivot = row }
            }
            guard abs(a[pivot][col]) > 1e-10 else { return nil }
            a.swapAt(col, pivot)

            let div = a[col][col]
            for c in col..<9 { a[col][c] /= div }

            for row in 0..<8 where row != col {
                let factor = a[row][col]
                for c in col..<9 {
                    a[row][c] -= factor * a[col][c]
                }
            }
        }
        return [a[0][8], a[1][8], a[2][8], a[3][8], a[4][8], a[5][8], a[6][8], a[7][8], 1.0]
    }
}

final class CourtGameEngine {
    static func zones(for level: DifficultyLevel) -> [CourtZone] {
        let w = HomographySolver.widthM
        let l = HomographySolver.lengthM
        let s = HomographySolver.serviceLineY
        let halfW = w / 2.0
        let colW = w / 3.0

        switch level {
        case .basico:
            return [
                CourtZone(id: 0, name: "Esquerda", x1: 0, x2: halfW, y1: 0, y2: l),
                CourtZone(id: 1, name: "Direita", x1: halfW, x2: w, y1: 0, y2: l)
            ]
        case .medio:
            return [
                CourtZone(id: 0, name: "Esquerda", x1: 0, x2: colW, y1: 0, y2: l),
                CourtZone(id: 1, name: "Centro", x1: colW, x2: colW * 2, y1: 0, y2: l),
                CourtZone(id: 2, name: "Direita", x1: colW * 2, x2: w, y1: 0, y2: l)
            ]
        case .avancado:
            return [
                CourtZone(id: 0, name: "Fundo Esq.", x1: 0, x2: colW, y1: 0, y2: s),
                CourtZone(id: 1, name: "Fundo Centro", x1: colW, x2: colW * 2, y1: 0, y2: s),
                CourtZone(id: 2, name: "Fundo Dir.", x1: colW * 2, x2: w, y1: 0, y2: s),
                CourtZone(id: 3, name: "Curta Esq.", x1: 0, x2: colW, y1: s, y2: l),
                CourtZone(id: 4, name: "Curta Centro", x1: colW, x2: colW * 2, y1: s, y2: l),
                CourtZone(id: 5, name: "Curta Dir.", x1: colW * 2, x2: w, y1: s, y2: l)
            ]
        }
    }

    static func findZone(x: Double, y: Double, level: DifficultyLevel) -> CourtZone? {
        zones(for: level).first { z in
            x >= z.x1 && x <= z.x2 && y >= z.y1 && y <= z.y2
        }
    }
}
