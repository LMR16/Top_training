import Foundation
import CoreML
import CoreVideo
import CoreGraphics

/// Wrapper CoreML para `WASB_BallTracker.mlpackage` (Apple Neural Engine FP16).
/// Recebe o tensor de 3 frames consecutivos (1, 9, 288, 512) e retorna o centroide normalizado (0..1) da bola.
final class BallTrackerCoreML {
    private var model: MLModel?
    private let ringBuffer = FrameRingBuffer(width: 512, height: 288)
    let confidenceThreshold: Float = 0.45

    var isModelLoaded: Bool { model != nil }

    init() {
        loadBundledModel()
    }

    private func loadBundledModel() {
        let config = MLModelConfiguration()
        config.computeUnits = .all // CPU + GPU + Apple Neural Engine

        if let url = Bundle.main.url(forResource: "WASB_BallTracker", withExtension: "mlmodelc")
            ?? Bundle.main.url(forResource: "WASB_BallTracker", withExtension: "mlpackage") {
            if let compiled = try? MLModel.compileModel(at: url) {
                self.model = try? MLModel(contentsOf: compiled, configuration: config)
            } else {
                self.model = try? MLModel(contentsOf: url, configuration: config)
            }
        }
    }

    func reset() {
        ringBuffer.reset()
    }

    func detectBall(in pixelBuffer: CVPixelBuffer, frameIndex: Int, timestampSec: Double) -> BallObservation? {
        guard let model = self.model,
              let inputTensor = ringBuffer.pushAndBuildTensor(pixelBuffer: pixelBuffer),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["frames_3xRGB": MLFeatureValue(multiArray: inputTensor)]),
              let output = try? model.prediction(from: provider),
              let heatmap = output.featureValue(for: "ball_heatmap")?.multiArrayValue else {
            return nil
        }

        // Busca o pico de confiança no mapa de calor (1, 1, 288, 512)
        let h = ringBuffer.height
        let w = ringBuffer.width
        let ptr = heatmap.dataPointer.bindMemory(to: Float.self, capacity: h * w)

        var maxVal: Float = 0
        var maxIdx: Int = 0
        let total = h * w
        for i in 0..<total {
            let v = ptr[i]
            if v > maxVal {
                maxVal = v
                maxIdx = i
            }
        }

        guard maxVal >= confidenceThreshold else { return nil }

        let peakY = maxIdx / w
        let peakX = maxIdx % w

        // Refinamento subpixel por centro de massa em janela 5×5 ao redor do pico
        var sumW: Double = 0, sumX: Double = 0, sumY: Double = 0
        for dy in -2...2 {
            let yy = peakY + dy
            guard yy >= 0 && yy < h else { continue }
            for dx in -2...2 {
                let xx = peakX + dx
                guard xx >= 0 && xx < w else { continue }
                let val = Double(ptr[yy * w + xx])
                sumW += val
                sumX += val * Double(xx)
                sumY += val * Double(yy)
            }
        }

        let refinedX = (sumW > 0 ? sumX / sumW : Double(peakX)) / Double(w)
        let refinedY = (sumW > 0 ? sumY / sumW : Double(peakY)) / Double(h)

        return BallObservation(
            frameIndex: frameIndex,
            timestampSec: timestampSec,
            point: CGPoint(x: refinedX, y: refinedY),
            confidence: maxVal
        )
    }
}
