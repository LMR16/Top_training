import Foundation
import CoreML
import CoreVideo
import CoreImage
import CoreGraphics

/// Wrapper CoreML para `CourtKeypoints.mlpackage` (14 pontos-chave da quadra).
/// Executa 1 única vez no início do treino (ou quando o `MotionGuard` detectar movimento no tripé)
/// e retorna os 4 cantos da meia-quadra de simples em coordenadas normalizadas (0..1).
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

        // Índices padrão do TennisCourtDetector (14 keypoints):
        // 4: Fundo Esquerdo (Simples) | 6: Fundo Direito (Simples)
        // 5: Rede/Topo Esquerdo       | 7: Rede/Topo Direito (ajustável conforme lado filmado)
        let keypointIndices = [4, 6, 7, 5]
        var detected: [CGPoint] = []
        let planeSize = width * height
        let ptr = heatmaps.dataPointer.bindMemory(to: Float.self, capacity: 15 * planeSize)

        for kIdx in keypointIndices {
            let offset = kIdx * planeSize
            var bestV: Float = 0
            var bestI = 0
            for i in 0..<planeSize {
                let v = ptr[offset + i]
                if v > bestV { bestV = v; bestI = i }
            }
            guard bestV >= 0.35 else { return nil }
            let px = Double(bestI % width) / Double(width)
            let py = Double(bestI / width) / Double(height)
            detected.append(CGPoint(x: px, y: py))
        }

        return detected.count == 4 ? detected : nil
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
