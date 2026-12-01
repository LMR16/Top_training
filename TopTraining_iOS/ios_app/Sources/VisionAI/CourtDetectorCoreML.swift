import Foundation
import CoreML
import CoreVideo
import CoreImage
import CoreGraphics
import simd

/// Wrapper CoreML para `CourtKeypoints.mlpackage` (TennisCourtDetector — 14 pontos-chave oficiais).
/// Mapa oficial de índices dos 14 keypoints:
///   0,1: Duplas Fundo Distante  | 2,3: Duplas Fundo Próximo
///   4,6: Simples Fundo Distante | 5,7: Simples Fundo Próximo
///   8,9: Saque Distante         | 10,11: Saque Próximo | 12,13: T Central
///
/// Usa os 4 pontos da meia-quadra próxima [5, 7, 11, 10] -> (0,0), (8.23,0), (8.23,5.485), (0,5.485)
/// para calcular a homografia e projetar os 2 cantos exatos da linha da rede (y = 11.885 m).
final class CourtDetectorCoreML {
    private let width = 640
    private let height = 360
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Carrega sob demanda, executa em 1 frame e libera da memória (economiza RAM no iPhone SE 2).
    func detectHalfCourtCorners(in pixelBuffer: CVPixelBuffer) -> [CGPoint]? {
        let config = MLModelConfiguration()
        config.computeUnits = .all

        guard let url = Bundle.main.url(forResource: "CourtKeypoints", withExtension: "mlmodelc")
            ?? Bundle.main.url(forResource: "CourtKeypoints", withExtension: "mlpackage") else {
            return nil
        }

        let model: MLModel
        if let compiled = try? MLModel.compileModel(at: url), let m = try? MLModel(contentsOf: compiled, configuration: config) {
            model = m
        } else if let m = try? MLModel(contentsOf: url, configuration: config) {
            model = m
        } else {
            return nil
        }

        guard let tensor = buildInputTensor(pixelBuffer: pixelBuffer),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["court_frame": MLFeatureValue(multiArray: tensor)]),
              let out = try? model.prediction(from: provider),
              let heatmaps = out.featureValue(for: "keypoints_heatmap")?.multiArrayValue else {
            return nil
        }

        let planeSize = width * height
        let ptr = heatmaps.dataPointer.bindMemory(to: Float.self, capacity: 15 * planeSize)

        func detectKeypoint(_ kIdx: Int) -> CGPoint? {
            let offset = kIdx * planeSize
            var bestV: Float = 0
            var bestI = 0
            for i in 0..<planeSize {
                let v = ptr[offset + i]
                if v > bestV { bestV = v; bestI = i }
            }
            guard bestV >= 0.35 else { return nil }
            return CGPoint(
                x: Double(bestI % width) / Double(width),
                y: Double(bestI / width) / Double(height)
            )
        }

        // Tenta meia-quadra próxima: 5 (Fundo Esq), 7 (Fundo Dir), 11 (Saque Dir), 10 (Saque Esq)
        guard let pBaseL = detectKeypoint(5),
              let pBaseR = detectKeypoint(7),
              let pSrvR = detectKeypoint(11),
              let pSrvL = detectKeypoint(10) else {
            return nil
        }

        // Calcula os cantos exatos da rede (y = 11.885 m) extrapolando pela homografia dos 4 pontos de simples+saque
        let W = HomographyEngine.courtWidthMeters
        let S = HomographyEngine.serviceLineYMeters
        let L = HomographyEngine.courtLengthMeters

        guard let H_m2px = solveMetricToPixel(
            metric: [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: W, y: S), CGPoint(x: 0, y: S)],
            pixel: [pBaseL, pBaseR, pSrvR, pSrvL]
        ) else {
            return nil
        }

        let netR = project(CGPoint(x: W, y: L), with: H_m2px)
        let netL = project(CGPoint(x: 0, y: L), with: H_m2px)
        return [pBaseL, pBaseR, netR, netL]
    }

    private func project(_ pt: CGPoint, with H: simd_double3x3) -> CGPoint {
        let r = H * simd_double3(Double(pt.x), Double(pt.y), 1.0)
        guard abs(r.z) > 1e-9 else { return .zero }
        return CGPoint(x: r.x / r.z, y: r.y / r.z)
    }

    private func solveMetricToPixel(metric: [CGPoint], pixel: [CGPoint]) -> simd_double3x3? {
        var A = Array(repeating: Array(repeating: 0.0, count: 9), count: 8)
        for i in 0..<4 {
            let u = Double(metric[i].x), v = Double(metric[i].y)
            let x = Double(pixel[i].x), y = Double(pixel[i].y)
            A[2 * i]     = [u, v, 1, 0, 0, 0, -u * x, -v * x, x]
            A[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y]
        }
        for col in 0..<8 {
            var pivot = col
            for row in (col + 1)..<8 where abs(A[row][col]) > abs(A[pivot][col]) { pivot = row }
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
        return simd_double3x3(
            simd_double3(h[0], h[3], h[6]),
            simd_double3(h[1], h[4], h[7]),
            simd_double3(h[2], h[5], 1.0)
        )
    }

    private func buildInputTensor(pixelBuffer: CVPixelBuffer) -> MLMultiArray? {
        let ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        let scaled = ciImg.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / ciImg.extent.width,
            y: CGFloat(height) / ciImg.extent.height
        ))
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        ciContext.render(
            scaled,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        guard let tensor = try? MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32) else {
            return nil
        }
        let planeSize = width * height
        let dst = tensor.dataPointer.bindMemory(to: Float.self, capacity: 3 * planeSize)
        let inv: Float = 1.0 / 255.0
        for i in 0..<planeSize {
            let b = i * 4
            dst[i] = Float(rgba[b]) * inv
            dst[planeSize + i] = Float(rgba[b + 1]) * inv
            dst[2 * planeSize + i] = Float(rgba[b + 2]) * inv
        }
        return tensor
    }
}
