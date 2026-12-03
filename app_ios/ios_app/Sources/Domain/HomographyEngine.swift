import Foundation
import CoreGraphics
import simd

/// Motor de Homografia 2D 100% nativo em Swift (sem depender de OpenCV C++).
/// Converte coordenadas normalizadas da imagem (0..1) <-> coordenadas métricas da meia-quadra ITF:
///   - Largura (Simples): 8.23 m (eixo X)
///   - Profundidade (Meia-quadra): 11.885 m (eixo Y: 0 na linha de base, 11.885 na rede)
///   - Linha de saque: y = 5.485 m a partir da linha de base
final class HomographyEngine {
    static let courtWidthMeters: Double = 8.23
    static let courtLengthMeters: Double = 11.885
    static let serviceLineYMeters: Double = 5.485

    /// 4 cantos em coordenadas normalizadas da imagem (0..1):
    /// [0] Fundo Esquerdo (0, 0)
    /// [1] Fundo Direito  (8.23, 0)
    /// [2] Rede Direita   (8.23, 11.885)
    /// [3] Rede Esquerda  (0, 11.885)
    private(set) var normalizedCorners: [CGPoint] = [
        CGPoint(x: 0.19, y: 0.80),
        CGPoint(x: 0.81, y: 0.80),
        CGPoint(x: 0.74, y: 0.48),
        CGPoint(x: 0.26, y: 0.48)
    ]

    private var H: simd_double3x3?
    private(set) var isCalibrated: Bool = false

    init() {
        _ = calibrate(normalizedPoints: normalizedCorners)
    }

    @discardableResult
    func calibrate(normalizedPoints: [CGPoint]) -> Bool {
        guard normalizedPoints.count == 4 else { return false }
        self.normalizedCorners = normalizedPoints

        let dst: [CGPoint] = [
            CGPoint(x: 0.0, y: 0.0),
            CGPoint(x: Self.courtWidthMeters, y: 0.0),
            CGPoint(x: Self.courtWidthMeters, y: Self.courtLengthMeters),
            CGPoint(x: 0.0, y: Self.courtLengthMeters)
        ]

        guard let matrix = Self.solveHomography4Points(src: normalizedPoints, dst: dst) else {
            self.isCalibrated = false
            return false
        }
        self.H = matrix
        self.isCalibrated = true
        return true
    }

    /// Verifica estritamente se o ponto (em 0..1) está dentro do quadrilátero calibrado
    /// e retorna a posição convertida em metros (x_m, y_m).
    func normalizedPixelToMeters(_ pt: CGPoint) -> (x: Double, y: Double, inside: Bool) {
        guard let H = self.H else { return (0, 0, false) }

        let inPoly = Self.pointInPolygon(pt, polygon: normalizedCorners, tolerance: 0.008)
        let v = simd_double3(Double(pt.x), Double(pt.y), 1.0)
        let res = H * v
        guard abs(res.z) > 1e-9 else { return (0, 0, false) }

        let xm = res.x / res.z
        let ym = res.y / res.z

        let tol = 0.08
        let inBounds = (-tol...Self.courtWidthMeters + tol).contains(xm)
            && (-tol...Self.courtLengthMeters + tol).contains(ym)

        let inside = inPoly && inBounds
        let clampedX = min(max(xm, 0.0), Self.courtWidthMeters)
        let clampedY = min(max(ym, 0.0), Self.courtLengthMeters)
        return (clampedX, clampedY, inside)
    }

    // MARK: - Ray-Casting Point-in-Polygon com tolerância de linha
    static func pointInPolygon(_ p: CGPoint, polygon: [CGPoint], tolerance: Double = 0.008) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            // Tolerância de proximidade às bordas do polígono
            if distancePointToSegment(p, a: pj, b: pi) <= tolerance {
                return true
            }
            let intersect = ((pi.y > p.y) != (pj.y > p.y))
                && (p.x < (pj.x - pi.x) * (p.y - pi.y) / ((pj.y - pi.y) + 1e-12) + pi.x)
            if intersect { inside.toggle() }
            j = i
        }
        return inside
    }

    private static func distancePointToSegment(_ p: CGPoint, a: CGPoint, b: CGPoint) -> Double {
        let vx = Double(b.x - a.x), vy = Double(b.y - a.y)
        let wx = Double(p.x - a.x), wy = Double(p.y - a.y)
        let len2 = vx * vx + vy * vy
        guard len2 > 1e-12 else { return hypot(wx, wy) }
        let t = min(max((wx * vx + wy * vy) / len2, 0.0), 1.0)
        return hypot(Double(p.x) - (Double(a.x) + t * vx), Double(p.y) - (Double(a.y) + t * vy))
    }

    // MARK: - Solver DLT (Sistema Linear 8×8 por Eliminação Gaussiana c/ Pivoteamento)
    private static func solveHomography4Points(src: [CGPoint], dst: [CGPoint]) -> simd_double3x3? {
        var A = Array(repeating: Array(repeating: 0.0, count: 9), count: 8)
        for i in 0..<4 {
            let u = Double(src[i].x), v = Double(src[i].y)
            let x = Double(dst[i].x), y = Double(dst[i].y)
            A[2 * i]     = [u, v, 1, 0, 0, 0, -u * x, -v * x, x]
            A[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y]
        }

        // Eliminação Gaussiana com pivoteamento parcial
        for col in 0..<8 {
            var pivot = col
            for row in (col + 1)..<8 {
                if abs(A[row][col]) > abs(A[pivot][col]) { pivot = row }
            }
            guard abs(A[pivot][col]) > 1e-12 else { return nil }
            if pivot != col { A.swapAt(col, pivot) }

            let div = A[col][col]
            for c in col..<9 { A[col][c] /= div }

            for row in 0..<8 where row != col {
                let factor = A[row][col]
                for c in col..<9 { A[row][c] -= factor * A[col][c] }
            }
        }

        let h = (0..<8).map { A[$0][8] }
        // simd_double3x3 é inicializada por colunas
        return simd_double3x3(
            simd_double3(h[0], h[3], h[6]),
            simd_double3(h[1], h[4], h[7]),
            simd_double3(h[2], h[5], 1.0)
        )
    }
}
